const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");
const narrow = @import("narrow.zig");
const x = @import("assem.zig");
const state = @import("state.zig");

const HOST_REGS = a.HOST_REGS;
const HOST_CCREG = a.HOST_CCREG;
const EXCLUDED = a.EXCLUDED;
const CCREG: i32 = d.CCREG;
const CSREG: i32 = d.CSREG;
const TEMPREG = a.TEMPREG;
const INVCP = a.INVCP;
const AGEN1: i32 = 46;

const Map = [HOST_REGS]i8;

fn bit_at(mask: u64, position: i32) bool {
    const shift: u6 = @truncate(@as(u32, @bitCast(position)));
    return ((mask >> shift) & 1) != 0;
}

fn bit_at32(mask: u64, position: i32) bool {
    const low: u32 = @truncate(mask);
    const shift: u5 = @truncate(@as(u32, @bitCast(position)));
    return ((low >> shift) & 1) != 0;
}

fn host(register: usize) i64 {
    return @intCast(register);
}

fn guest(register: i32) i64 {
    return register;
}

fn store(register: i32, hr: usize) void {
    x.emit_storereg(guest(register), host(hr));
}

fn load(register: i32, hr: usize) void {
    x.emit_loadreg(guest(register), host(hr));
}

fn zero(hr: usize) void {
    x.emit_zeroreg(host(hr));
}

fn sign(from: usize, to: i64) void {
    x.emit_sarimm(host(from), 31, to);
}

fn store_sign(register: i32, hr: usize) void {
    sign(hr, x.HOST_TEMPREG);
    x.emit_storereg(guest(register | 64), x.HOST_TEMPREG);
}

fn target_index(address: u32) usize {
    return (address -% a.start) >> 2;
}

fn in_block(address: u32) bool {
    return address >= a.start and address < a.start +% @as(u32, @intCast(d.slen)) *% 4 -% 4;
}

pub fn internal_branch(is32: u64, address: u32) bool {
    if ((address & 1) != 0 or !in_block(address)) {
        return false;
    }
    return (narrow.requires_32bit[target_index(address)] & ~is32) == 0;
}

pub fn get_final_value(hr: usize, first: usize) ?i32 {
    var i = first;
    const reg: i32 = a.regs[i].regmap[hr];
    for (0..d.MAXBLOCK) |_| {
        if (i + 1 >= d.slen) {
            break;
        }
        if (a.regs[i + 1].regmap[hr] != reg or !bit_at(a.regs[i + 1].isconst, @intCast(hr)) or d.bt[i + 1] != 0) {
            break;
        }
        i = i + 1;
    }
    const value: i32 = @bitCast(@as(u32, @truncate(r.constmap[i][hr])));
    if (i + 1 < d.slen) {
        const kind = d.itype[i];
        if (kind == d.UJUMP or kind == d.RJUMP or kind == d.CJUMP or kind == d.SJUMP) {
            return value;
        }
    }
    if (i + 1 == d.slen) {
        return value;
    }
    const unneeded = if (reg < 64) liveness.unneeded_reg[i + 1] else liveness.unneeded_reg_upper[i + 1];
    if (bit_at(unneeded, reg)) {
        return null;
    }
    return value;
}

fn entry_mismatch(t: usize, hr: usize, held: i32, is32: u64, dirty: u64) bool {
    const wanted: i32 = a.regs[t].regmap_entry[hr];
    const is_dirty = bit_at(dirty, @intCast(hr));
    if (held != wanted) {
        if (wanted >= 0 and (wanted | 64) < TEMPREG + 64) {
            return true;
        }
        if (is_dirty) {
            if (held < TEMPREG) {
                return !bit_at(liveness.unneeded_reg[t], held);
            }
            if (held >= 64 and held < TEMPREG + 64) {
                return !bit_at(liveness.unneeded_reg_upper[t], held & 63);
            }
        }
        return false;
    }
    if (held < 0) {
        return false;
    }
    if (!bit_at(a.regs[t].dirty, @intCast(hr)) and is_dirty and !bit_at(liveness.unneeded_reg[t], held)) {
        return true;
    }
    return bit_at((a.regs[t].was32 ^ is32) & ~liveness.unneeded_reg_upper[t], held & 63);
}

pub fn match_bt(regmap: *const Map, is32: u64, dirty: u64, address: u32) bool {
    if (!in_block(address)) {
        for (0..HOST_REGS) |hr| {
            if (hr != EXCLUDED and regmap[hr] >= 0 and (hr != HOST_CCREG or regmap[hr] != CCREG) and bit_at(dirty, @intCast(hr))) {
                return false;
            }
        }
        return true;
    }
    const t = target_index(address);
    if (a.regs[t].regmap_entry[HOST_CCREG] != CCREG) {
        return false;
    }
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and entry_mismatch(t, hr, regmap[hr], is32, dirty)) {
            return false;
        }
    }
    if ((narrow.requires_32bit[t] & ~is32) != 0) {
        return false;
    }
    return r.is_ds[t] == 0;
}

fn guest_register(held: i32) bool {
    return (held & 63) > 0 and (held & 63) < CSREG;
}

fn writeback_unmapped(pre: *const Map, entry: *const Map, dirty: u64, is32: u64, u: u64, uu: u64, hr: usize) void {
    const held: i32 = pre[hr];
    if (held < 0 or !bit_at(dirty, @intCast(hr)) or a.get_reg(entry, held) != null) {
        return;
    }
    if (held < 64) {
        if (!bit_at(u, held)) {
            store(held, hr);
            if (bit_at(is32, held) and !bit_at(uu, held)) {
                sign(hr, host(hr));
                store(held | 64, hr);
            }
        }
    } else if (!bit_at(uu, held & 63) and !bit_at(is32, held & 63)) {
        store(held, hr);
    }
}

pub fn wb_invalidate(pre: *const Map, entry: *const Map, dirty: u64, is32: u64, u: u64, uu: u64) void {
    for (0..HOST_REGS) |hr| {
        if (hr != EXCLUDED and pre[hr] != entry[hr]) {
            writeback_unmapped(pre, entry, dirty, is32, u, uu, hr);
        }
    }
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED or pre[hr] == entry[hr]) {
            continue;
        }
        const held: i32 = pre[hr];
        if (held >= 0 and (held & 63) < TEMPREG) {
            if (a.get_reg(entry, held)) |nr| {
                if (held >= INVCP) {
                    x.emit_mov64(host(hr), host(nr));
                } else {
                    x.emit_mov(host(hr), host(nr));
                }
            }
        }
    }
}

fn write_one_dirty(held: i32, is32: u64, hr: usize) void {
    if (held < 64) {
        store(held, hr);
        if (bit_at(is32, held)) {
            store_sign(held, hr);
        }
    } else if (!bit_at(is32, held & 63)) {
        store(held, hr);
    }
}

pub fn wb_dirtys(regmap: *const Map, is32: u64, dirty: u64) void {
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr != EXCLUDED and guest_register(held) and bit_at(dirty, @intCast(hr))) {
            write_one_dirty(held, is32, hr);
        }
    }
}

fn kept_at_target(t: usize, hr: usize, held: i32, is32: u64) bool {
    if (held != a.regs[t].regmap_entry[hr] or !bit_at(a.regs[t].dirty, @intCast(hr))) {
        return false;
    }
    return !bit_at(is32 & ~a.regs[t].was32 & ~liveness.unneeded_reg_upper[t], held & 63);
}

pub fn wb_needed_dirtys(regmap: *const Map, is32: u64, dirty: u64, address: u32) void {
    const t = target_index(address);
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr != EXCLUDED and guest_register(held) and kept_at_target(t, hr, held, is32) and bit_at(dirty, @intCast(hr))) {
            write_one_dirty(held, is32, hr);
        }
    }
}

pub fn wb_sx(pre: *const Map, dirty: u64, is32_pre: u64, is32: u64, uu: u64) void {
    if (is32_pre == is32) {
        return;
    }
    for (0..HOST_REGS) |hr| {
        const held: i32 = pre[hr];
        if (hr != EXCLUDED and held >= 0 and bit_at(dirty, @intCast(hr))) {
            if (bit_at(is32_pre & ~is32 & ~uu, held)) {
                store_sign(held, hr);
            }
        }
    }
}

pub fn wb_valid(pre: *const Map, dirty_pre: u64, dirty: u64, is32_pre: u64, u: u64, uu: u64) void {
    for (0..HOST_REGS) |hr| {
        const held: i32 = pre[hr];
        if (hr == EXCLUDED or !bit_at(~u, held & 63) or !guest_register(held)) {
            continue;
        }
        if (bit_at(dirty_pre & ~dirty, @intCast(hr))) {
            store(held, hr);
            if (held < 64 and bit_at(is32_pre & ~uu, held)) {
                store_sign(held, hr);
            }
        }
    }
}

pub fn wb_register(register: i32, regmap: *const Map, dirty: u64, is32: u64) void {
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr == EXCLUDED or (held & 63) != register or !bit_at(dirty, @intCast(hr))) {
            continue;
        }
        if (held < 64) {
            store(register, hr);
            if (bit_at(is32, held)) {
                sign(hr, host(hr));
                store(register | 64, hr);
            }
        } else {
            store(register | 64, hr);
        }
    }
}

fn store_for_target(t: usize, held: i32, is32: u64, hr: usize) void {
    if (held < 64) {
        if (!bit_at(liveness.unneeded_reg[t], held)) {
            store(held, hr);
            if (bit_at(is32, held) and !bit_at(liveness.unneeded_reg_upper[t], held)) {
                store_sign(held, hr);
            }
        }
    } else if (!bit_at(is32, held & 63) and !bit_at(liveness.unneeded_reg_upper[t], held & 63)) {
        store(held, hr);
    }
}

pub fn store_regs_bt(regmap: *const Map, is32: u64, dirty: u64, address: u32) void {
    if (!internal_branch(is32, address)) {
        wb_dirtys(regmap, is32, dirty);
        return;
    }
    const t = target_index(address);
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr != EXCLUDED and guest_register(held) and !kept_at_target(t, hr, held, is32) and bit_at(dirty, @intCast(hr))) {
            store_for_target(t, held, is32, hr);
        }
    }
}

fn load_upper(map: *const Map, held: i32, narrowed: bool, hr: usize) void {
    if (narrowed) {
        if (a.get_reg(map, held - 64)) |lr| {
            sign(lr, host(hr));
            return;
        }
    }
    load(held, hr);
}

pub fn load_regs_bt(regmap: *const Map, is32: u64, address: u32) void {
    if (!internal_branch(is32, address)) {
        return;
    }
    const t = target_index(address);
    const entry = &a.regs[t].regmap_entry;
    if (entry[HOST_CCREG] != CCREG) {
        store(CCREG, HOST_CCREG);
    }
    for (0..HOST_REGS) |hr| {
        const wanted: i32 = entry[hr];
        if (hr == EXCLUDED or wanted < 0 or wanted >= TEMPREG or regmap[hr] == wanted) {
            continue;
        }
        if (wanted == 0) {
            zero(hr);
        } else if (wanted != CCREG) {
            load(wanted, hr);
        }
    }
    for (0..HOST_REGS) |hr| {
        const wanted: i32 = entry[hr];
        if (hr == EXCLUDED or wanted < 64 or wanted >= TEMPREG + 64) {
            continue;
        }
        const narrowed = bit_at(is32, wanted & 63);
        if (regmap[hr] != wanted or narrowed) {
            load_upper(entry, wanted, narrowed, hr);
        }
    }
}

pub fn load_regs(entry: *const Map, regmap: *const Map, is32: u64, rs1: i32, rs2: i32) void {
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr == EXCLUDED or held < 0 or entry[hr] == regmap[hr] or (held != rs1 and held != rs2)) {
            continue;
        }
        if (held == 0) {
            zero(hr);
        } else {
            load(held, hr);
        }
    }
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr == EXCLUDED or held < 0 or entry[hr] == regmap[hr]) {
            continue;
        }
        if (held - 64 == rs1 or held - 64 == rs2) {
            load_upper(regmap, held, bit_at32(is32, held & 63), hr);
        }
    }
}

fn move_constant(value: i32, hr: usize) void {
    if (value == 0) {
        zero(hr);
    } else {
        x.emit_movimm(value, host(hr));
    }
}

fn constant_pending(pre: *const Map, regmap: *const Map, i: usize, hr: usize) bool {
    return i == 0 or !bit_at(a.regs[i - 1].isconst, @intCast(hr)) or pre[hr] != regmap[hr] or d.bt[i] != 0;
}

pub fn load_consts(pre: *const Map, regmap: *const Map, is32: u64, i: usize) void {
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr == EXCLUDED or held < 0 or !constant_pending(pre, regmap, i, hr)) {
            continue;
        }
        if (bit_at(a.regs[i].isconst, @intCast(hr)) and held < 64 and held > 0) {
            if (get_final_value(hr, i)) |value| {
                move_constant(value, hr);
            }
        }
    }
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr == EXCLUDED or held < 0 or !constant_pending(pre, regmap, i, hr)) {
            continue;
        }
        if (bit_at(a.regs[i].isconst, @intCast(hr)) and held > 64) {
            if (bit_at32(is32, held & 63)) {
                sign(a.get_reg(regmap, held - 64).?, host(hr));
            } else if (get_final_value(hr, i)) |value| {
                move_constant(value, hr);
            }
        }
    }
}

fn known(i: usize, hr: usize) i32 {
    return @bitCast(@as(u32, @truncate(r.constmap[i][hr])));
}

pub fn load_all_consts(regmap: *const Map, is32: u64, dirty: u64, isconst: u32, i: usize) void {
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr == EXCLUDED or held < 0 or !bit_at(dirty, @intCast(hr))) {
            continue;
        }
        if (bit_at(isconst, @intCast(hr)) and held < 64 and held > 0) {
            move_constant(known(i, hr), hr);
        }
    }
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr == EXCLUDED or held < 0 or !bit_at(dirty, @intCast(hr))) {
            continue;
        }
        if (bit_at(isconst, @intCast(hr)) and held > 64) {
            if (bit_at32(is32, held & 63)) {
                sign(a.get_reg(regmap, held - 64).?, host(hr));
            } else {
                move_constant(known(i, hr), hr);
            }
        }
    }
}

fn plain_guest(held: i32) bool {
    return held > 0 and (held & 63) < TEMPREG and held != CCREG;
}

pub fn load_all_regs(regmap: *const Map) void {
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED) {
            continue;
        }
        const held: i32 = regmap[hr];
        if (held == 0) {
            zero(hr);
        } else if (plain_guest(held)) {
            load(held, hr);
        }
    }
}

pub fn load_needed_regs(regmap: *const Map, next: *const Map) void {
    for (0..HOST_REGS) |hr| {
        const held: i32 = regmap[hr];
        if (hr == EXCLUDED or a.get_reg(next, held) == null) {
            continue;
        }
        if (held == 0) {
            zero(hr);
        } else if (plain_guest(held)) {
            load(held, hr);
        }
    }
}

pub fn load_regs_entry(t: usize) void {
    const divider = state.count_per_op;
    const cycle_host: i64 = HOST_CCREG;
    if (r.is_ds[t] != 0) {
        x.emit_addimm(cycle_host, @as(i32, @bitCast(divider)), cycle_host);
    } else if (a.ccadj[t] != 0) {
        const amount = @as(u32, @bitCast(-%a.ccadj[t])) *% divider;
        x.emit_addimm(cycle_host, @as(i32, @bitCast(amount)), cycle_host);
    }
    const entry = &a.regs[t].regmap_entry;
    if (entry[HOST_CCREG] != CCREG) {
        store(CCREG, HOST_CCREG);
    }
    for (0..HOST_REGS) |hr| {
        const wanted: i32 = entry[hr];
        if (wanted >= 0 and wanted < TEMPREG) {
            if (wanted == 0) {
                zero(hr);
            } else if (wanted != CCREG) {
                load(wanted, hr);
            }
        }
    }
    for (0..HOST_REGS) |hr| {
        const wanted: i32 = entry[hr];
        if (wanted >= 64 and wanted < TEMPREG + 64) {
            load_upper(entry, wanted, bit_at(a.regs[t].was32, wanted & 63), hr);
        }
    }
}

pub fn loop_preload(pre: *const Map, entry: *const Map) void {
    for (0..HOST_REGS) |hr| {
        if (hr == EXCLUDED or pre[hr] == entry[hr]) {
            continue;
        }
        const wanted: i32 = entry[hr];
        if (wanted < 0 or a.get_reg(pre, wanted) != null) {
            continue;
        }
        if (wanted == 0) {
            zero(hr);
        } else if (wanted < TEMPREG or wanted - 64 < TEMPREG) {
            load(wanted, hr);
        }
    }
}

fn is_memory(kind: u8) bool {
    return kind == d.LOAD or kind == d.LOADLR or kind == d.STORE or kind == d.STORELR or kind == d.C1LS;
}

fn generator(i: usize) i32 {
    return AGEN1 + @as(i32, @intCast(i & 1));
}

fn address_register(i: usize, regmap: *const Map) ?usize {
    const kind = d.itype[i];
    const op = d.opcode[i];
    if (kind == d.LOADLR or (kind == d.C1LS and (op == 0x31 or op == 0x35))) {
        return a.get_reg(regmap, a.FTEMP);
    }
    const found = a.get_reg(regmap, generator(i));
    if (found != null) {
        return found;
    }
    return a.get_reg(regmap, -1);
}

fn constant_base(wasconst: u32, rs: ?usize) bool {
    if (rs) |hr| {
        return bit_at(wasconst, @intCast(hr));
    }
    return false;
}

fn scheduled(entry: ?*const Map, hr: usize, register: i32) bool {
    if (entry) |map| {
        return map[hr] == register;
    }
    return false;
}

fn constant_address(i: usize, hr: usize) i32 {
    const sum = r.constmap[i][hr] +% @as(u64, @bitCast(@as(i64, d.imm[i])));
    return @bitCast(@as(u32, @truncate(sum)));
}

fn current_address(i: usize, i_regs: *const a.RegStat, entry: ?*const Map) void {
    const found = address_register(i, &i_regs.regmap);
    const rs = a.get_reg(&i_regs.regmap, d.rs1[i]);
    if (found == null) {
        return;
    }
    const ra = found.?;
    const offset = d.imm[i];
    const constant = constant_base(i_regs.wasconst, rs);
    if (d.rs1[i] == 0) {
        if (!scheduled(entry, ra, generator(i))) {
            x.emit_movimm(offset, host(ra));
        }
    } else if (rs == null) {
        if (!scheduled(entry, ra, d.rs1[i])) {
            load(d.rs1[i], ra);
        }
    } else if (constant) {
        if (!scheduled(entry, ra, generator(i))) {
            x.emit_movimm(constant_address(i, rs.?), host(ra));
        }
    }
    if (offset != 0 and !constant and d.rs1[i] != 0) {
        if (rs) |base| {
            x.emit_addimm(host(base), offset, host(ra));
        } else {
            x.emit_addimm(host(ra), offset, host(ra));
        }
    }
}

fn next_address(i: usize, i_regs: *const a.RegStat) void {
    const found = a.get_reg(&i_regs.regmap, generator(i + 1));
    if (found == null) {
        return;
    }
    const ra = found.?;
    const rs = a.get_reg(&a.regs[i + 1].regmap, d.rs1[i + 1]);
    if (constant_base(a.regs[i + 1].wasconst, rs)) {
        x.emit_movimm(constant_address(i + 1, rs.?), host(ra));
    } else if (d.rs1[i + 1] == 0) {
        x.emit_movimm(d.imm[i + 1], host(ra));
    }
}

pub fn address_generation(i: usize, i_regs: *const a.RegStat, entry: ?*const Map) void {
    if (i >= d.MAXBLOCK) {
        return;
    }
    if (is_memory(d.itype[i])) {
        current_address(i, i_regs, entry);
    }
    if (i + 1 < d.MAXBLOCK and is_memory(d.itype[i + 1])) {
        next_address(i, i_regs);
    }
}
