const d = @import("decode.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");
const x = @import("assem.zig");
const state = @import("state.zig");
const s_ = @import("stubs.zig");

const HOST_REGS = a.HOST_REGS;
const HOST_CCREG: i64 = a.HOST_CCREG;
const HOST_TEMPREG = x.HOST_TEMPREG;
const ECX = x.ECX;
const CCREG: i32 = d.CCREG;
const FTEMP: i32 = a.FTEMP;
const TLREG: i32 = a.TLREG;
const INVCP: i32 = a.INVCP;
const MMREG: i32 = 38;
const ROREG: i32 = 39;
const AGEN1: i32 = 46;

const find = s_.find;
const here = s_.here;

const Access = struct {
    s: i64,
    c: bool,
    memtarget: bool,
    offset: i32,
    constant: u32,
};

fn register_list(i_regs: *const a.RegStat) u32 {
    var list: u32 = 0;
    for (0..HOST_REGS) |hr| {
        if (i_regs.regmap[hr] >= 0) {
            list = list | (@as(u32, 1) << @as(u5, @intCast(hr)));
        }
    }
    return list;
}

fn bit_of(hr: i64) u32 {
    const shift: u5 = @truncate(@as(u64, @bitCast(hr)));
    return @as(u32, 1) << shift;
}

fn counter_saved(i_regs: *const a.RegStat, list: u32) u32 {
    if (i_regs.regmap[@intCast(HOST_CCREG)] == CCREG) {
        return list & ~bit_of(HOST_CCREG);
    }
    return list;
}

fn signed(value: u32) i32 {
    return @bitCast(value);
}

fn access(i: usize, rs: i64, flags: u32) Access {
    var result: Access = .{ .s = rs, .c = false, .memtarget = false, .offset = d.imm[i], .constant = 0 };
    if (rs < 0) {
        return result;
    }
    const shift: u5 = @truncate(@as(u64, @bitCast(rs)));
    result.c = ((flags >> shift) & 1) != 0;
    result.constant = @as(u32, @truncate(r.constmap[i][@intCast(rs)])) +% @as(u32, @bitCast(d.imm[i]));
    result.memtarget = result.c and signed(result.constant) < signed(0x80800000);
    if (result.c and a.using_tlb and signed(result.constant) >= signed(0xC0000000)) {
        result.memtarget = true;
    }
    return result;
}

fn agen_register(i: usize, i_regs: *const a.RegStat) i64 {
    const agr = AGEN1 + @as(i32, @intCast(i & 1));
    const temp = find(i_regs, agr);
    if (temp < 0) {
        return find(i_regs, -1);
    }
    return temp;
}

fn ram_offset(i_regs: *const a.RegStat) i64 {
    const map = find(i_regs, ROREG);
    if (map < 0) {
        x.emit_loadreg(ROREG, HOST_TEMPREG);
        return HOST_TEMPREG;
    }
    return map;
}

fn tlb_read(addr: i64, map: i64, cache: i64, constant_address: bool, value: u32) i64 {
    if (constant_address) {
        if (signed(value) >= signed(0xC0000000)) {
            x.emit_movmem64(s_.hot_address(&state.hot.memory_map[value >> 12]), map);
        } else if (signed(value) < signed(0x80800000)) {
            x.emit_loadreg(ROREG, HOST_TEMPREG);
            return HOST_TEMPREG;
        } else {
            return -1;
        }
    } else {
        var table = cache;
        if (table < 0) {
            table = HOST_TEMPREG;
            x.emit_loadreg(MMREG, table);
        }
        x.emit_shrimm(addr, 12, map);
        x.emit_readdword_dualindexedx8(table, map, map);
    }
    return map;
}

fn tlb_read_branch(map: i64, constant_address: bool, value: u32, jaddr: *i64) void {
    if (!constant_address or signed(value) >= signed(0xC0000000)) {
        x.emit_test64(map, map);
        jaddr.* = here();
        x.emit_js(0);
        x.emit_shlimm64(map, 2, map);
    }
}

fn tlb_write(addr: i64, map: i64, cache: i64, constant_address: bool, value: u32) i64 {
    if (constant_address) {
        if (value < 0x80800000 or value >= 0xC0000000) {
            x.emit_movmem64(s_.hot_address(&state.hot.memory_map[value >> 12]), map);
        } else {
            return -1;
        }
    } else {
        var table = cache;
        if (table < 0) {
            table = HOST_TEMPREG;
            x.emit_loadreg(MMREG, table);
        }
        x.emit_shrimm(addr, 12, map);
        x.emit_readdword_dualindexedx8(table, map, map);
    }
    x.emit_shlimm64(map, 2, map);
    return map;
}

fn tlb_write_branch(constant_address: bool, value: u32, jaddr: *i64) void {
    if (!constant_address or value < 0x80800000 or value >= 0xC0000000) {
        jaddr.* = here();
        x.emit_jc(0);
    }
}

fn bounds_check(addr: i64, jaddr: *i64) void {
    x.emit_cmpimm(addr, 0x800000);
    jaddr.* = here();
    x.emit_jno(0);
}

fn invalidate_check(i_regs: *const a.RegStat, addr: i64, list: u32) void {
    const ir = find(i_regs, INVCP);
    x.emit_cmpmem_indexedsr12_reg(ir, addr, 1);
    const jaddr = here();
    x.emit_jne(0);
    s_.add(.{ .kind = s_.INVCODE_STUB, .addr = jaddr, .retaddr = here(), .i = 0, .host = addr, .regs = i_regs, .adjust = 0, .reglist = list | bit_of(HOST_CCREG) });
}

fn slow_path(kind: u8, jaddr: i64, i: usize, addr: i64, i_regs: *const a.RegStat, list: u32) void {
    s_.add(.{ .kind = kind, .addr = jaddr, .retaddr = here(), .i = i, .host = addr, .regs = i_regs, .adjust = a.ccadj[i], .reglist = list });
}

fn address_low(value: u32, swap: u32) i64 {
    return @as(i64, signed((value ^ swap) -% value));
}

fn narrow_load(at: Access, swap: u32, addr: i64, temp: i64) i64 {
    if (!at.c) {
        x.emit_xorimm(addr, swap, temp);
        return 0;
    }
    return address_low(at.constant, swap);
}

pub fn load_assemble(i: usize, i_regs: *const a.RegStat) void {
    const op = d.opcode[i];
    const th = find(i_regs, @as(i32, d.rt1[i]) | 64);
    var tl = find(i_regs, d.rt1[i]);
    var map: i64 = -1;
    var jaddr: i64 = 0;
    var list = counter_saved(i_regs, register_list(i_regs));
    const at = access(i, find(i_regs, d.rs1[i]), i_regs.wasconst);
    const temp = agen_register(i, i_regs);
    if (tl < 0) {
        tl = temp;
    }
    const addr = if (at.offset != 0 or at.s < 0 or at.c) temp else at.s;
    const dummy = d.rt1[i] == 0 or tl != find(i_regs, d.rt1[i]);
    var kind: u8 = 0;
    if (op == 0x20) {
        kind = s_.LOADB_STUB;
    } else if (op == 0x21) {
        kind = s_.LOADH_STUB;
    } else if (op == 0x23) {
        kind = s_.LOADW_STUB;
    } else if (op == 0x24) {
        kind = s_.LOADBU_STUB;
    } else if (op == 0x25) {
        kind = s_.LOADHU_STUB;
    } else if (op == 0x27) {
        kind = s_.LOADWU_STUB;
    } else if (op == 0x37) {
        kind = s_.LOADD_STUB;
    }
    if (!a.using_tlb) {
        if (!at.c) {
            bounds_check(addr, &jaddr);
        }
        if ((!at.c or at.memtarget) and !dummy) {
            map = ram_offset(i_regs);
        }
    } else {
        map = find(i_regs, TLREG);
        const cache = find(i_regs, MMREG);
        list = list & ~bit_of(map);
        map = tlb_read(addr, map, cache, at.c, at.constant);
        tlb_read_branch(map, at.c, at.constant, &jaddr);
    }
    if ((!at.c or at.memtarget) and !dummy) {
        if (op == 0x20) {
            const low = narrow_load(at, 3, addr, temp);
            x.emit_movsbl_indexed_tlb(low, temp, map, tl);
        } else if (op == 0x21) {
            const low = narrow_load(at, 2, addr, temp);
            x.emit_movswl_indexed_tlb(low, temp, map, tl);
        } else if (op == 0x23) {
            x.emit_readword_indexed_tlb(0, addr, map, tl);
        } else if (op == 0x24) {
            const low = narrow_load(at, 3, addr, temp);
            x.emit_movzbl_indexed_tlb(low, temp, map, tl);
        } else if (op == 0x25) {
            const low = narrow_load(at, 2, addr, temp);
            x.emit_movzwl_indexed_tlb(low, temp, map, tl);
        } else if (op == 0x27) {
            x.emit_readword_indexed_tlb(0, addr, map, tl);
            x.emit_zeroreg(th);
        } else if (op == 0x37) {
            x.emit_readdword_indexed_tlb(0, addr, map, th, tl);
        }
    }
    if (jaddr != 0) {
        slow_path(kind, jaddr, i, addr, i_regs, list);
    } else if (at.c and !at.memtarget) {
        s_.inline_readstub(kind, i, at.constant, addr, i_regs, d.rt1[i], a.ccadj[i], list);
    }
}

fn narrow_store(at: Access, swap: u32, addr: i64, temp: i64) i64 {
    return narrow_load(at, swap, addr, temp);
}

pub fn store_assemble(i: usize, i_regs: *const a.RegStat) void {
    const op = d.opcode[i];
    const th = find(i_regs, @as(i32, d.rs2[i]) | 64);
    const tl = find(i_regs, d.rs2[i]);
    var map: i64 = -1;
    var jaddr: i64 = 0;
    const temp = agen_register(i, i_regs);
    const at = access(i, find(i_regs, d.rs1[i]), i_regs.wasconst);
    var list = counter_saved(i_regs, register_list(i_regs));
    const addr = if (at.offset != 0 or at.s < 0 or at.c) temp else at.s;
    var kind: u8 = 0;
    if (op == 0x28) {
        kind = s_.STOREB_STUB;
    } else if (op == 0x29) {
        kind = s_.STOREH_STUB;
    } else if (op == 0x2B) {
        kind = s_.STOREW_STUB;
    } else if (op == 0x3F) {
        kind = s_.STORED_STUB;
    }
    if (!a.using_tlb) {
        if (!at.c) {
            bounds_check(addr, &jaddr);
            if (at.s == addr) {
                x.emit_mov(at.s, temp);
            }
        }
        if (!at.c or at.memtarget) {
            map = ram_offset(i_regs);
        }
    } else {
        map = find(i_regs, TLREG);
        const cache = find(i_regs, MMREG);
        list = list & ~bit_of(map);
        map = tlb_write(addr, map, cache, at.c, at.constant);
        tlb_write_branch(at.c, at.constant, &jaddr);
    }
    if (!at.c or at.memtarget) {
        if (op == 0x28) {
            const low = narrow_store(at, 3, addr, temp);
            x.emit_writebyte_indexed_tlb(tl, low, temp, map);
        } else if (op == 0x29) {
            const low = narrow_store(at, 2, addr, temp);
            x.emit_writehword_indexed_tlb(tl, low, temp, map);
        } else if (op == 0x2B) {
            x.emit_writeword_indexed_tlb(tl, 0, addr, map);
        } else if (op == 0x3F) {
            const high = if (d.rs2[i] != 0) th else tl;
            x.emit_writedword_indexed_tlb(high, tl, 0, addr, map);
        }
        if (!a.using_tlb) {
            invalidate_check(i_regs, temp, list);
        }
    }
    if (jaddr != 0) {
        slow_path(kind, jaddr, i, addr, i_regs, list);
    } else if (at.c and !at.memtarget) {
        s_.inline_writestub(kind, i, at.constant, addr, i_regs, d.rs2[i], a.ccadj[i], list);
    }
}

const Partial = struct {
    op: u8,
    tl: i64,
    th: i64,
    temp2: i64,
    addr: i64,
    map: i64,
    used: bool,
};

fn rotate(p: *const Partial, hr: i64, amount: u32) void {
    if (p.used) {
        x.emit_rorimm(hr, amount, hr);
    }
}

fn unaligned_case_0(p: *const Partial) void {
    if (p.op == 0x2A) {
        x.emit_writeword_indexed_tlb(p.tl, 0, p.addr, p.map);
    } else if (p.op == 0x2E) {
        x.emit_writebyte_indexed_tlb(p.tl, 3, p.addr, p.map);
    } else if (p.op == 0x2C) {
        x.emit_writeword_indexed_tlb(p.th, 0, p.addr, p.map);
        if (p.used) {
            x.emit_mov(p.tl, p.temp2);
        }
    } else if (p.op == 0x2D) {
        x.emit_writebyte_indexed_tlb(p.tl, 3, p.addr, p.map);
        if (p.used) {
            x.emit_shldimm(p.th, p.tl, 24, p.temp2);
        }
    }
}

fn unaligned_case_1(p: *const Partial) void {
    if (p.op == 0x2A) {
        rotate(p, p.tl, 8);
        x.emit_writehword_indexed_tlb(p.tl, -1, p.addr, p.map);
        rotate(p, p.tl, 16);
        x.emit_writebyte_indexed_tlb(p.tl, 1, p.addr, p.map);
        rotate(p, p.tl, 8);
    } else if (p.op == 0x2E) {
        x.emit_writehword_indexed_tlb(p.tl, 1, p.addr, p.map);
    } else if (p.op == 0x2C) {
        if (p.used) {
            x.emit_shrdimm(p.tl, p.th, 8, p.temp2);
        }
        rotate(p, p.th, 8);
        x.emit_writehword_indexed_tlb(p.th, -1, p.addr, p.map);
        rotate(p, p.th, 16);
        x.emit_writebyte_indexed_tlb(p.th, 1, p.addr, p.map);
        rotate(p, p.th, 8);
    } else if (p.op == 0x2D) {
        if (p.used) {
            x.emit_shldimm(p.th, p.tl, 16, p.temp2);
        }
        x.emit_writehword_indexed_tlb(p.tl, 1, p.addr, p.map);
    }
}

fn unaligned_case_2(p: *const Partial) void {
    if (p.op == 0x2A) {
        rotate(p, p.tl, 16);
        x.emit_writehword_indexed_tlb(p.tl, -2, p.addr, p.map);
        rotate(p, p.tl, 16);
    } else if (p.op == 0x2E) {
        x.emit_writebyte_indexed_tlb(p.tl, -1, p.addr, p.map);
        rotate(p, p.tl, 8);
        x.emit_writehword_indexed_tlb(p.tl, 0, p.addr, p.map);
        rotate(p, p.tl, 24);
    } else if (p.op == 0x2C) {
        if (p.used) {
            x.emit_shrdimm(p.tl, p.th, 16, p.temp2);
        }
        rotate(p, p.th, 16);
        x.emit_writehword_indexed_tlb(p.th, -2, p.addr, p.map);
        rotate(p, p.th, 16);
    } else if (p.op == 0x2D) {
        if (p.used) {
            x.emit_shldimm(p.th, p.tl, 8, p.temp2);
        }
        x.emit_writebyte_indexed_tlb(p.tl, -1, p.addr, p.map);
        rotate(p, p.tl, 8);
        x.emit_writehword_indexed_tlb(p.tl, 0, p.addr, p.map);
        rotate(p, p.tl, 24);
    }
}

fn unaligned_case_3(p: *const Partial) void {
    if (p.op == 0x2A) {
        rotate(p, p.tl, 24);
        x.emit_writebyte_indexed_tlb(p.tl, -3, p.addr, p.map);
        rotate(p, p.tl, 8);
    } else if (p.op == 0x2E) {
        x.emit_writeword_indexed_tlb(p.tl, -3, p.addr, p.map);
    } else if (p.op == 0x2C) {
        if (p.used) {
            x.emit_shrdimm(p.tl, p.th, 24, p.temp2);
        }
        rotate(p, p.th, 24);
        x.emit_writebyte_indexed_tlb(p.th, -3, p.addr, p.map);
        rotate(p, p.th, 8);
    } else if (p.op == 0x2D) {
        if (p.used) {
            x.emit_mov(p.th, p.temp2);
        }
        x.emit_writeword_indexed_tlb(p.tl, -3, p.addr, p.map);
    }
}

fn partial_bytes(p: *const Partial, at: Access, real_addr: i64) i64 {
    var case1: i64 = 0;
    var case2: i64 = 0;
    var case3: i64 = 0;
    var done0: i64 = 0;
    var done1: i64 = 0;
    var done2: i64 = 0;
    const low = at.constant & 3;
    if (!at.c) {
        x.emit_testimm(real_addr, 2);
        case2 = here();
        x.emit_jne(0);
        x.emit_testimm(real_addr, 1);
        case1 = here();
        x.emit_jne(0);
    }
    if (!at.c or low == 0) {
        unaligned_case_0(p);
    }
    if (!at.c) {
        done0 = here();
        x.emit_jmp(0);
        x.set_jump_target(case1, here());
    }
    if (!at.c or low == 1) {
        unaligned_case_1(p);
    }
    if (!at.c) {
        done1 = here();
        x.emit_jmp(0);
        x.set_jump_target(case2, here());
        x.emit_testimm(real_addr, 1);
        case3 = here();
        x.emit_jne(0);
    }
    if (!at.c or low == 2) {
        unaligned_case_2(p);
    }
    if (!at.c) {
        done2 = here();
        x.emit_jmp(0);
        x.set_jump_target(case3, here());
    }
    if (!at.c or low == 3) {
        unaligned_case_3(p);
    }
    if (!at.c) {
        x.set_jump_target(done0, here());
        x.set_jump_target(done1, here());
        x.set_jump_target(done2, here());
    }
    return done0;
}

fn partial_second_word(p: *const Partial, at: Access, real_addr: i64, temp: i64, pending: i64) void {
    const temp3 = if (p.addr == at.s) temp else p.addr;
    var done = pending;
    const second = (at.constant & 4) != 0;
    if (p.op == 0x2C) {
        if (!at.c) {
            x.emit_testimm(real_addr, 4);
            done = here();
            x.emit_jne(0);
        }
        if (!at.c or !second) {
            x.emit_andimm(p.addr, -4, temp3);
            x.emit_writeword_indexed_tlb(p.temp2, 4, temp3, p.map);
        }
    } else if (p.op == 0x2D) {
        if (!at.c) {
            x.emit_testimm(real_addr, 4);
            done = here();
            x.emit_jeq(0);
        }
        if (!at.c or second) {
            x.emit_andimm(p.addr, -4, temp3);
            x.emit_writeword_indexed_tlb(p.temp2, -4, temp3, p.map);
        }
    }
    if (!at.c) {
        x.set_jump_target(done, here());
    }
}

pub fn storelr_assemble(i: usize, i_regs: *const a.RegStat) void {
    const op = d.opcode[i];
    var th = find(i_regs, @as(i32, d.rs2[i]) | 64);
    const tl = find(i_regs, d.rs2[i]);
    var map: i64 = -1;
    var temp2: i64 = 0;
    var jaddr: i64 = 0;
    const temp = agen_register(i, i_regs);
    const at = access(i, find(i_regs, d.rs1[i]), i_regs.isconst);
    var list = register_list(i_regs);
    const addr = if (at.offset != 0 or at.s < 0 or at.c) temp else at.s;
    if (op == 0x2C or op == 0x2D) {
        temp2 = find(i_regs, FTEMP);
        if (d.rs2[i] == 0) {
            temp2 = tl;
            th = tl;
        }
    }
    var kind: u8 = 0;
    if (op == 0x2A) {
        kind = s_.STOREWL_STUB;
    } else if (op == 0x2E) {
        kind = s_.STOREWR_STUB;
    } else if (op == 0x2C) {
        kind = s_.STOREDL_STUB;
    } else if (op == 0x2D) {
        kind = s_.STOREDR_STUB;
    }
    if (!a.using_tlb) {
        if (!at.c) {
            bounds_check(addr, &jaddr);
            if (at.s == addr) {
                x.emit_mov(at.s, temp);
            }
        }
        if (!at.c or at.memtarget) {
            map = ram_offset(i_regs);
        }
    } else {
        map = find(i_regs, TLREG);
        const cache = find(i_regs, MMREG);
        list = list & ~bit_of(map);
        map = tlb_write(addr, map, cache, at.c, at.constant);
        tlb_write_branch(at.c, at.constant, &jaddr);
    }
    if (!at.c or at.memtarget) {
        const p: Partial = .{ .op = op, .tl = tl, .th = th, .temp2 = temp2, .addr = addr, .map = map, .used = d.rs2[i] != 0 };
        const done = partial_bytes(&p, at, addr);
        partial_second_word(&p, at, addr, temp, done);
        if (!a.using_tlb) {
            invalidate_check(i_regs, temp, list);
        }
    }
    if (jaddr != 0) {
        slow_path(kind, jaddr, i, addr, i_regs, list);
    } else if (at.c and !at.memtarget) {
        s_.inline_writestub(kind, i, at.constant, addr, i_regs, d.rs2[i], a.ccadj[i], list);
    }
}

fn float_register_pointer(i: usize, double: bool) i64 {
    const n = (a.source[i] >> 16) & 0x1f;
    if (double) {
        return s_.hot_address(@ptrCast(&state.hot.cp1_regs_double[n]));
    }
    return s_.hot_address(@ptrCast(&state.hot.cp1_regs_simple[n]));
}

pub fn c1ls_assemble(i: usize, i_regs: *const a.RegStat) void {
    const op = d.opcode[i];
    const th = find(i_regs, FTEMP | 64);
    const tl = find(i_regs, FTEMP);
    var map: i64 = -1;
    var jaddr2: i64 = 0;
    const temp = agen_register(i, i_regs);
    const at = access(i, find(i_regs, d.rs1[i]), i_regs.wasconst);
    var list = counter_saved(i_regs, register_list(i_regs));
    const loading = op == 0x31 or op == 0x35;
    const storing = op == 0x39 or op == 0x3D;
    if (loading) {
        list = list | bit_of(temp);
    }
    const ar = if (storing) temp else tl;
    const addr = if (at.offset != 0 or at.s < 0 or at.c) ar else at.s;
    var kind: u8 = 0;
    if (op == 0x31) {
        kind = s_.LOADW_STUB;
    } else if (op == 0x35) {
        kind = s_.LOADD_STUB;
    } else if (op == 0x39) {
        kind = s_.STOREW_STUB;
    } else if (op == 0x3D) {
        kind = s_.STORED_STUB;
    }
    s_.cop1_check(i, i_regs);
    if (op == 0x39) {
        x.emit_readptr(float_register_pointer(i, false), tl);
        x.emit_readword_indexed(0, tl, tl);
    } else if (op == 0x3D) {
        x.emit_readptr(float_register_pointer(i, true), tl);
        x.emit_readword_indexed(4, tl, th);
        x.emit_readword_indexed(0, tl, tl);
    }
    if (!a.using_tlb) {
        if (!at.c) {
            bounds_check(addr, &jaddr2);
            if (storing and at.s == addr) {
                x.emit_mov(at.s, temp);
            }
        }
        if (!at.c or at.memtarget) {
            map = ram_offset(i_regs);
        }
    } else {
        map = find(i_regs, TLREG);
        const cache = find(i_regs, MMREG);
        list = list & ~bit_of(map);
        if (loading) {
            map = tlb_read(addr, map, cache, at.c, at.constant);
            tlb_read_branch(map, at.c, at.constant, &jaddr2);
        } else if (storing) {
            map = tlb_write(addr, map, cache, at.c, at.constant);
            tlb_write_branch(at.c, at.constant, &jaddr2);
        }
    }
    if (!at.c or at.memtarget) {
        if (op == 0x31) {
            x.emit_readword_indexed_tlb(0, addr, map, tl);
        } else if (op == 0x35) {
            x.emit_readdword_indexed_tlb(0, addr, map, th, tl);
        } else if (op == 0x39) {
            x.emit_writeword_indexed_tlb(tl, 0, addr, map);
        } else if (op == 0x3D) {
            x.emit_writedword_indexed_tlb(th, tl, 0, addr, map);
        }
        if (!a.using_tlb and storing) {
            invalidate_check(i_regs, temp, list);
        }
    }
    if (jaddr2 != 0) {
        slow_path(kind, jaddr2, i, addr, i_regs, list);
    } else if (at.c and !at.memtarget) {
        if (storing) {
            s_.inline_writestub(kind, i, at.constant, addr, i_regs, FTEMP, a.ccadj[i], list);
        } else {
            s_.inline_readstub(kind, i, at.constant, addr, i_regs, FTEMP, a.ccadj[i], list);
        }
    }
    if (op == 0x31) {
        x.emit_readptr(float_register_pointer(i, false), temp);
        x.emit_writeword_indexed(tl, 0, temp);
    } else if (op == 0x35) {
        x.emit_readptr(float_register_pointer(i, true), temp);
        x.emit_writeword_indexed(th, 4, temp);
        x.emit_writeword_indexed(tl, 0, temp);
    }
}

const Merge = struct {
    op: u8,
    tl: i64,
    th: i64,
    temp: i64,
    temp2: i64,
    temp2h: i64,
    addr: i64,
    map: i64,
};

fn merge_word_register(m: *const Merge) void {
    const temp = m.temp;
    x.emit_lea8(m.addr, temp);
    x.emit_andimm(m.addr, -4, m.temp2);
    x.emit_readword_indexed_tlb(0, m.temp2, m.map, m.temp2);
    x.emit_andimm(temp, 24, temp);
    if (m.op == 0x26) {
        x.emit_xorimm(temp, 24, temp);
    }
    if (temp != ECX) {
        x.emit_xchg64(ECX, temp);
    }
    x.emit_movimm(-1, HOST_TEMPREG);
    const value = if (m.temp2 == ECX) temp else m.temp2;
    if (m.op == 0x26) {
        x.emit_shrcl(HOST_TEMPREG);
        x.emit_shrcl(value);
    } else {
        x.emit_shlcl(HOST_TEMPREG);
        x.emit_shlcl(value);
    }
    x.emit_mov(HOST_TEMPREG, ECX);
    x.emit_not(ECX, ECX);
    if (temp != ECX) {
        x.emit_xchg64(temp, ECX);
    }
    x.emit_and(temp, m.tl, m.tl);
    x.emit_or(m.temp2, m.tl, m.tl);
}

fn merge_word_constant(m: *const Merge, value: u32) void {
    var shift: u5 = @intCast((value & 3) * 8);
    var mask: u32 = 0xFFFFFFFF;
    if (m.op == 0x26) {
        shift = shift ^ 24;
        mask = mask >> shift;
    } else {
        mask = mask << shift;
    }
    if ((value & 3) != 0) {
        x.emit_andimm(m.addr, -4, m.temp2);
    }
    if (shift != 0) {
        x.emit_readword_indexed_tlb(0, m.temp2, m.map, m.temp2);
        if (m.op == 0x26) {
            x.emit_shrimm(m.temp2, shift, m.temp2);
        } else {
            x.emit_shlimm(m.temp2, shift, m.temp2);
        }
        x.emit_andimm(m.tl, signed(~mask), m.tl);
        x.emit_or(m.temp2, m.tl, m.tl);
    } else {
        x.emit_readword_indexed_tlb(0, m.temp2, m.map, m.tl);
    }
}

fn merge_double_constant(m: *const Merge, value: u32) void {
    var shift: u6 = @intCast((value & 7) * 8);
    var mask: u64 = 0xFFFFFFFFFFFFFFFF;
    if (m.op == 0x1B) {
        shift = shift ^ 56;
        mask = mask >> shift;
    } else {
        mask = mask << shift;
    }
    if ((value & 7) != 0) {
        x.emit_andimm(m.addr, -8, m.temp2);
    }
    if (shift != 0) {
        x.emit_readdword_indexed_tlb(0, m.temp2, m.map, m.temp2h, m.temp2);
        if (m.op == 0x1B) {
            x.emit_shrdimm(m.temp2h, m.temp2, shift, m.temp2h);
            x.emit_shrimm(m.temp2, shift, m.temp2);
        } else {
            x.emit_shldimm(m.temp2h, m.temp2, shift, m.temp2h);
            x.emit_shlimm(m.temp2, shift, m.temp2);
        }
        const inverse = ~mask;
        x.emit_andimm(m.tl, signed(@truncate(inverse)), m.tl);
        x.emit_andimm(m.th, signed(@truncate(inverse >> 32)), m.th);
        x.emit_or(m.temp2, m.tl, m.tl);
        x.emit_or(m.temp2h, m.th, m.th);
    } else {
        x.emit_readdword_indexed_tlb(0, m.temp2, m.map, m.th, m.tl);
    }
}

pub fn loadlr_assemble(i: usize, i_regs: *const a.RegStat) void {
    const op = d.opcode[i];
    var map: i64 = -1;
    var jaddr: i64 = 0;
    const th = find(i_regs, @as(i32, d.rt1[i]) | 64);
    const tl = find(i_regs, d.rt1[i]);
    const temp = find(i_regs, -1);
    const temp2 = find(i_regs, FTEMP);
    const temp2h = find(i_regs, FTEMP | 64);
    var list = register_list(i_regs) | bit_of(temp);
    const at = access(i, find(i_regs, d.rs1[i]), i_regs.wasconst);
    const addr = if (at.offset != 0 or at.s < 0 or at.c) temp2 else at.s;
    const dummy = d.rt1[i] == 0 or tl != find(i_regs, d.rt1[i]);
    var kind: u8 = 0;
    if (op == 0x22) {
        kind = s_.LOADWL_STUB;
    } else if (op == 0x26) {
        kind = s_.LOADWR_STUB;
    } else if (op == 0x1A) {
        kind = s_.LOADDL_STUB;
    } else if (op == 0x1B) {
        kind = s_.LOADDR_STUB;
    }
    const double = op == 0x1A or op == 0x1B;
    if (!a.using_tlb) {
        if (!at.c and !double) {
            bounds_check(addr, &jaddr);
        }
        if (((!at.c and !double) or at.memtarget) and !dummy) {
            map = ram_offset(i_regs);
        }
    } else {
        map = find(i_regs, TLREG);
        const cache = find(i_regs, MMREG);
        list = list & ~bit_of(map);
        if ((!at.c and !double) or at.memtarget) {
            map = tlb_read(addr, map, cache, at.c, at.constant);
            tlb_read_branch(map, at.c, at.constant, &jaddr);
        }
    }
    if ((!at.c or at.memtarget) and !dummy) {
        const m: Merge = .{ .op = op, .tl = tl, .th = th, .temp = temp, .temp2 = temp2, .temp2h = temp2h, .addr = addr, .map = map };
        if (op == 0x22 or op == 0x26) {
            if (!at.c) {
                merge_word_register(&m);
            } else {
                merge_word_constant(&m, at.constant);
            }
        }
        if (double) {
            if (!at.c) {
                s_.inline_readstub(kind, i, 0, addr, i_regs, d.rt1[i], a.ccadj[i], list);
            } else {
                merge_double_constant(&m, at.constant);
            }
        }
    }
    if (jaddr != 0) {
        slow_path(kind, jaddr, i, addr, i_regs, list);
    } else if (at.c and !at.memtarget) {
        s_.inline_readstub(kind, i, at.constant, addr, i_regs, d.rt1[i], a.ccadj[i], list);
    }
}
