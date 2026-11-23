const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const mi = @import("mi.zig");
const rdram = @import("rdram.zig");
const rdp = @import("rdp.zig");
const tables = @import("rsp_tables.zig");

pub const MEMORY_SIZE: usize = 0x2000;

pub const SP_MEM_ADDR_REG: usize = 0;
pub const SP_DRAM_ADDR_REG: usize = 1;
pub const SP_RD_LEN_REG: usize = 2;
pub const SP_WR_LEN_REG: usize = 3;
pub const SP_STATUS_REG: usize = 4;
pub const SP_DMA_FULL_REG: usize = 5;
pub const SP_DMA_BUSY_REG: usize = 6;
pub const SP_SEMAPHORE_REG: usize = 7;
pub const SP_REGS_COUNT: usize = 8;

pub const STATUS_HALT: u32 = 0x0001;
pub const STATUS_BROKE: u32 = 0x0002;
pub const STATUS_DMA_BUSY: u32 = 0x0004;
pub const STATUS_DMA_FULL: u32 = 0x0008;
pub const STATUS_SSTEP: u32 = 0x0020;
pub const STATUS_INTR_BREAK: u32 = 0x0040;
pub const STATUS_TASKDONE: u32 = 0x0200;

const Vec = [8]i16;
const DmaDirection = enum { read, write };

const Dma = struct {
    direction: DmaDirection = .read,
    length: u32 = 0,
    memory_address: u32 = 0,
    dram_address: u32 = 0,
};

pub var mem: [MEMORY_SIZE]u8 = @splat(0);
pub var regs: [SP_REGS_COUNT]u32 = @splat(0);

var program_counter_reg: u32 = 0;
var dma_fifo: [2]Dma = @splat(.{});
var task_locked: bool = false;

var sr: [32]u32 = @splat(0);
var pc: u32 = 0;
var stage: u32 = 0;
var temp_pc: u32 = 0;
var status_timeout: u32 = 32767;
var status_reads: [32]u32 = @splat(0);

var vr: [32]Vec = @splat(@splat(0));
var acc: [8]i64 = @splat(0);
var flag_carry: [8]bool = @splat(false);
var flag_not_equal: [8]bool = @splat(false);
var flag_clip: [8]bool = @splat(false);
var flag_compare: [8]bool = @splat(false);
var flag_extension: [8]bool = @splat(false);
var div_in: i32 = 0;
var div_out: i32 = 0;
var div_double: bool = false;

pub fn word(offset: usize) u32 {
    return (@as(u32, mem[offset]) << 24) | (@as(u32, mem[offset + 1]) << 16) | (@as(u32, mem[offset + 2]) << 8) | mem[offset + 3];
}

pub fn set_word(offset: usize, value: u32) void {
    mem[offset] = @truncate(value >> 24);
    mem[offset + 1] = @truncate(value >> 16);
    mem[offset + 2] = @truncate(value >> 8);
    mem[offset + 3] = @truncate(value);
}

pub fn poweron() void {
    @memset(&mem, 0);
    regs = @splat(0);
    program_counter_reg = 0;
    dma_fifo = @splat(.{});
    task_locked = false;
    regs[SP_STATUS_REG] = 1;
    regs[SP_RD_LEN_REG] = 0xFF8;
    regs[SP_WR_LEN_REG] = 0xFF8;
    sr = @splat(0);
    vr = @splat(@splat(0));
    acc = @splat(0);
    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    flag_clip = @splat(false);
    flag_compare = @splat(false);
    flag_extension = @splat(false);
    div_in = 0;
    div_out = 0;
    div_double = false;
    stage = 0;
    status_timeout = 32767;
}

pub fn read_mem(address: u32) u32 {
    return word(address & 0x1FFC);
}

pub fn write_mem(address: u32, value: u32, mask: u32) void {
    const offset = address & 0x1FFC;
    var current = word(offset);
    memory.masked_write(&current, value, mask);
    set_word(offset, current);
}

fn dm(address: u32) u8 {
    return mem[address & 0xFFF];
}

fn set_dm(address: u32, value: u8) void {
    mem[address & 0xFFF] = value;
}

fn dm_word16(address: u32) i16 {
    const high: u16 = dm(address);
    const low: u16 = dm(address +% 1);
    return @bitCast((high << 8) | low);
}

fn set_dm_word16(address: u32, value: i16) void {
    const bits: u16 = @bitCast(value);
    set_dm(address, @truncate(bits >> 8));
    set_dm(address +% 1, @truncate(bits));
}

fn vector_byte(reg: usize, index: u32) u8 {
    const lane = (index & 15) >> 1;
    const bits: u16 = @bitCast(vr[reg][lane]);

    if ((index & 1) == 0) {
        return @truncate(bits >> 8);
    }

    return @truncate(bits);
}

fn set_vector_byte(reg: usize, index: u32, value: u8) void {
    const lane = (index & 15) >> 1;
    const bits: u16 = @bitCast(vr[reg][lane]);
    var result: u16 = 0;

    if ((index & 1) == 0) {
        result = (bits & 0x00FF) | (@as(u16, value) << 8);
    } else {
        result = (bits & 0xFF00) | value;
    }

    vr[reg][lane] = @bitCast(result);
}

fn clamp16(value: i64) i16 {
    if (value > 32767) {
        return 32767;
    }

    if (value < -32768) {
        return -32768;
    }

    return @intCast(value);
}

fn wrap48(value: i64) i64 {
    const truncated: i48 = @truncate(value);
    return truncated;
}

fn low16(value: i64) i16 {
    return @truncate(value);
}

fn set_acc_low(lane: usize, value: i16) void {
    const bits: u16 = @bitCast(value);
    acc[lane] = (acc[lane] & ~@as(i64, 0xFFFF)) | bits;
}

fn flags_clear_carry_and_not_equal() void {
    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
}

fn vco_get() u16 {
    var value: u16 = 0;

    for (0..8) |i| {
        if (flag_carry[i]) {
            value = value | (@as(u16, 1) << @intCast(i));
        }

        if (flag_not_equal[i]) {
            value = value | (@as(u16, 1) << @intCast(i + 8));
        }
    }

    return value;
}

fn vcc_get() u16 {
    var value: u16 = 0;

    for (0..8) |i| {
        if (flag_compare[i]) {
            value = value | (@as(u16, 1) << @intCast(i));
        }

        if (flag_clip[i]) {
            value = value | (@as(u16, 1) << @intCast(i + 8));
        }
    }

    return value;
}

fn vce_get() u16 {
    var value: u16 = 0;

    for (0..8) |i| {
        if (flag_extension[i]) {
            value = value | (@as(u16, 1) << @intCast(i));
        }
    }

    return value;
}

fn vco_set(value: u16) void {
    for (0..8) |i| {
        flag_carry[i] = ((value >> @intCast(i)) & 1) != 0;
        flag_not_equal[i] = ((value >> @intCast(i + 8)) & 1) != 0;
    }
}

fn vcc_set(value: u16) void {
    for (0..8) |i| {
        flag_compare[i] = ((value >> @intCast(i)) & 1) != 0;
        flag_clip[i] = ((value >> @intCast(i + 8)) & 1) != 0;
    }
}

fn vce_set(value: u16) void {
    for (0..8) |i| {
        flag_extension[i] = ((value >> @intCast(i)) & 1) != 0;
    }
}

fn unsigned_clamp_result(lane: usize) i16 {
    const shifted = acc[lane] >> 16;
    const clamped = clamp16(shifted);
    const middle: i16 = @truncate(shifted);

    if (clamped < 0) {
        return 0;
    }

    if (clamped > middle) {
        return -1;
    }

    return clamped;
}

fn low_clamp_result(lane: usize) i16 {
    const shifted = acc[lane] >> 16;
    const clamped = clamp16(shifted);
    const middle: i16 = @truncate(shifted);

    if (clamped != middle) {
        return clamped ^ -32768;
    }

    return low16(acc[lane]);
}

fn unsigned16(value: i16) i64 {
    const bits: u16 = @bitCast(value);
    return bits;
}

fn vmulf(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(@as(i64, vs[i]) * @as(i64, vt[i]) * 2 + 0x8000);
        result[i] = clamp16(acc[i] >> 16);
    }

    return result;
}

fn vmulu(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(@as(i64, vs[i]) * @as(i64, vt[i]) * 2 + 0x8000);
        result[i] = unsigned_clamp_result(i);
    }

    return result;
}

fn vmudl(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = (unsigned16(vs[i]) * unsigned16(vt[i])) >> 16;
        result[i] = low16(acc[i]);
    }

    return result;
}

fn vmudm(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(@as(i64, vs[i]) * unsigned16(vt[i]));
        result[i] = low16(acc[i] >> 16);
    }

    return result;
}

fn vmudn(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(unsigned16(vs[i]) * @as(i64, vt[i]));
        result[i] = low16(acc[i]);
    }

    return result;
}

fn vmudh(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48((@as(i64, vs[i]) * @as(i64, vt[i])) << 16);
        result[i] = clamp16(acc[i] >> 16);
    }

    return result;
}

fn vmacf(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(acc[i] + @as(i64, vs[i]) * @as(i64, vt[i]) * 2);
        result[i] = clamp16(acc[i] >> 16);
    }

    return result;
}

fn vmacu(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(acc[i] + @as(i64, vs[i]) * @as(i64, vt[i]) * 2);
        result[i] = unsigned_clamp_result(i);
    }

    return result;
}

fn vmadl(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(acc[i] + ((unsigned16(vs[i]) * unsigned16(vt[i])) >> 16));
        result[i] = low_clamp_result(i);
    }

    return result;
}

fn vmadm(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(acc[i] + @as(i64, vs[i]) * unsigned16(vt[i]));
        result[i] = clamp16(acc[i] >> 16);
    }

    return result;
}

fn vmadn(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(acc[i] + unsigned16(vs[i]) * @as(i64, vt[i]));
        result[i] = low_clamp_result(i);
    }

    return result;
}

fn vmadh(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        acc[i] = wrap48(acc[i] + ((@as(i64, vs[i]) * @as(i64, vt[i])) << 16));
        result[i] = clamp16(acc[i] >> 16);
    }

    return result;
}

fn vadd(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const carry: i64 = @intFromBool(flag_carry[i]);
        const sum = @as(i64, vs[i]) + @as(i64, vt[i]) + carry;
        set_acc_low(i, low16(sum));
        result[i] = clamp16(sum);
    }

    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    return result;
}

fn vsub(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const carry: i64 = @intFromBool(flag_carry[i]);
        const difference = @as(i64, vs[i]) - @as(i64, vt[i]) - carry;
        set_acc_low(i, low16(difference));
        result[i] = clamp16(difference);
    }

    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    return result;
}

fn vabs(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        if (vs[i] < 0) {
            result[i] = clamp16(-@as(i64, vt[i]));
        } else if (vs[i] == 0) {
            result[i] = 0;
        } else {
            result[i] = vt[i];
        }

        set_acc_low(i, result[i]);
    }

    return result;
}

fn vaddc(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const sum = unsigned16(vs[i]) + unsigned16(vt[i]);
        set_acc_low(i, low16(sum));
        result[i] = low16(sum);
        flag_not_equal[i] = false;
        flag_carry[i] = sum > 0xFFFF;
    }

    return result;
}

fn vsubc(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const difference = unsigned16(vs[i]) - unsigned16(vt[i]);
        set_acc_low(i, low16(difference));
        result[i] = low16(difference);
        flag_not_equal[i] = vs[i] != vt[i];
        flag_carry[i] = difference < 0;
    }

    return result;
}

fn vsaw(inst: u32) Vec {
    const element = ((inst >> 21) & 0xF) ^ 8;
    var result: Vec = @splat(0);

    if (element <= 2) {
        const shift: u6 = @intCast((2 - element) * 16);

        for (0..8) |i| {
            result[i] = low16(acc[i] >> shift);
        }
    }

    return result;
}

fn merge(select: bool, pass: i16, fail: i16) i16 {
    if (select) {
        return pass;
    }

    return fail;
}

fn vlt(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const equal_carry = vs[i] == vt[i] and flag_not_equal[i] and flag_carry[i];
        flag_compare[i] = vs[i] < vt[i] or equal_carry;
        result[i] = merge(flag_compare[i], vs[i], vt[i]);
        set_acc_low(i, result[i]);
    }

    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    flag_clip = @splat(false);
    return result;
}

fn veq(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        flag_compare[i] = vs[i] == vt[i] and !flag_not_equal[i];
        result[i] = vt[i];
        set_acc_low(i, result[i]);
    }

    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    flag_clip = @splat(false);
    return result;
}

fn vne(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        flag_compare[i] = vs[i] != vt[i] or flag_not_equal[i];
        result[i] = vs[i];
        set_acc_low(i, result[i]);
    }

    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    flag_clip = @splat(false);
    return result;
}

fn vge(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const equal_ok = vs[i] == vt[i] and !(flag_not_equal[i] and flag_carry[i]);
        flag_compare[i] = vs[i] > vt[i] or equal_ok;
        result[i] = merge(flag_compare[i], vs[i], vt[i]);
        set_acc_low(i, result[i]);
    }

    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    flag_clip = @splat(false);
    return result;
}

fn vcl(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const vb: u16 = @bitCast(vs[i]);
        const vt_bits: u16 = @bitCast(vt[i]);
        const negative = flag_carry[i];
        const equal = !flag_not_equal[i];
        var vc: u16 = vt_bits;

        if (negative) {
            vc = (vt_bits ^ 0xFFFF) +% 1;
        }

        const difference: u16 = vb -% vc;
        const zero_low = difference == 0;
        const no_carry = (@as(u32, vb) + @as(u32, vt_bits)) < 65536;
        const generated = (zero_low or no_carry) and flag_extension[i];
        const length = ((zero_low and no_carry) and !flag_extension[i]) or generated;
        const greater_equal = vb >= vc;

        var new_le = flag_compare[i];
        var new_ge = flag_clip[i];

        if (equal and negative) {
            new_le = length;
        }

        if (equal and !negative) {
            new_ge = greater_equal;
        }

        var selected = new_ge;

        if (negative) {
            selected = new_le;
        }

        if (selected) {
            result[i] = @bitCast(vc);
        } else {
            result[i] = vs[i];
        }

        set_acc_low(i, result[i]);
        flag_clip[i] = new_ge;
        flag_compare[i] = new_le;
    }

    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    flag_extension = @splat(false);
    return result;
}

fn vch(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const s: i16 = vs[i];
        const t: i16 = vt[i];
        const sign = (s ^ t) < 0;
        const sign_mask: i16 = if (sign) -1 else 0;
        const corner = t == -32768;
        var vc: i16 = t ^ sign_mask;

        flag_extension[i] = s == vc and sign;

        if (sign and !corner) {
            vc = vc +% 1;
        }

        var equal = s == vc and !corner;

        if (flag_extension[i]) {
            equal = true;
        }

        const ge_value = (sign_mask | s) >= t;
        const difference: i16 = vc -% s;
        const le_sign = difference >= 0;
        const le_other = t < 0;
        const new_le = if (sign) le_sign else le_other;
        const compare = if (sign) new_le else ge_value;

        if (compare) {
            result[i] = vc;
        } else {
            result[i] = s;
        }

        set_acc_low(i, result[i]);
        flag_clip[i] = ge_value;
        flag_compare[i] = new_le;
        flag_not_equal[i] = !equal;
        flag_carry[i] = sign;
    }

    return result;
}

fn vcr(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        const s: i16 = vs[i];
        const t: i16 = vt[i];
        const sign = (s ^ t) < 0;
        const sign_mask: i16 = if (sign) -1 else 0;
        const le_limit: i16 = ~(s & sign_mask);
        const ge_limit: i16 = s | sign_mask;
        const new_le = t <= le_limit;
        const new_ge = ge_limit >= t;
        const vc: i16 = t ^ sign_mask;
        var selected = new_ge;

        if (sign) {
            selected = new_le;
        }

        if (selected) {
            result[i] = vc;
        } else {
            result[i] = s;
        }

        set_acc_low(i, result[i]);
        flag_clip[i] = new_ge;
        flag_compare[i] = new_le;
    }

    flag_carry = @splat(false);
    flag_not_equal = @splat(false);
    flag_extension = @splat(false);
    return result;
}

fn vmrg(vs: Vec, vt: Vec) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        result[i] = merge(flag_compare[i], vs[i], vt[i]);
        set_acc_low(i, result[i]);
    }

    return result;
}

fn vlogic(vs: Vec, vt: Vec, kind: u32) Vec {
    var result: Vec = undefined;

    for (0..8) |i| {
        var value: i16 = 0;

        switch (kind) {
            0 => value = vs[i] & vt[i],
            1 => value = ~(vs[i] & vt[i]),
            2 => value = vs[i] | vt[i],
            3 => value = ~(vs[i] | vt[i]),
            4 => value = vs[i] ^ vt[i],
            else => value = ~(vs[i] ^ vt[i]),
        }

        result[i] = value;
        set_acc_low(i, value);
    }

    return result;
}

fn divide(input: i32, use_sqrt: bool, double: bool) void {
    var data: i32 = input;
    const overflow: i32 = @truncate((@as(i64, data) + 32768) >> 63);

    data = data ^ overflow;

    const fetch: i32 = data >> 31;

    data = data ^ fetch;
    data = data -% fetch;

    if (!double) {
        if (data < 0) {
            data = -%data;
        }
    }

    if (double and data < 0) {
        if (data >= -32768) {
            data = -%data;
        } else {
            data = ~data;
        }
    }

    var address: i32 = data;
    var shift: u32 = 0;

    if (data == 0) {
        if (!double) {
            shift = 16;
        }

        address = address << @as(u5, @truncate(shift));
    } else {
        for (0..32) |_| {
            if (address < 0) {
                break;
            }

            address = address << 1;
            shift = shift + 1;
        }
    }

    var index: u32 = @as(u32, @bitCast(address >> 22)) & 0x1FF;

    if (use_sqrt) {
        index = index & 0x1FE;
        index = index | 0x200 | (shift & 1);
    }

    shift = shift ^ 31;

    if (use_sqrt) {
        shift = shift >> 1;
    }

    const rom: u32 = tables.reciprocal[index];
    const value: u32 = (0x40000000 | (rom << 14)) >> @as(u5, @truncate(shift));

    div_out = @bitCast(value);

    if (div_in == 0) {
        div_out = 0x7FFFFFFF;
    } else if (div_in == -32768) {
        div_out = -0x10000;
    } else if (div_in < 0) {
        div_out = ~div_out;
    }
}

fn vector_divide(inst: u32, vt: Vec, kind: u32) void {
    const result_reg = (inst >> 6) & 0x1F;
    const destination_lane = (inst >> 11) & 7;
    const target = (inst >> 16) & 0x1F;
    const element = (inst >> 21) & 7;
    const input: i16 = vr[target][element];
    const use_sqrt = kind >= 4;

    switch (kind & 3) {
        0 => {
            div_in = input;
            divide(div_in, use_sqrt, false);
            vr[result_reg][destination_lane] = @truncate(div_out);
            div_double = false;
        },
        1 => {
            if (!div_double) {
                div_in = input;
            } else {
                const bits: u16 = @bitCast(input);
                div_in = div_in | @as(i32, bits);
            }

            divide(div_in, use_sqrt, div_double);
            vr[result_reg][destination_lane] = @truncate(div_out);
            div_double = false;
        },
        else => {
            div_in = @as(i32, input) << 16;
            vr[result_reg][destination_lane] = @truncate(div_out >> 16);
            div_double = true;
        },
    }

    for (0..8) |i| {
        set_acc_low(i, vt[i]);
    }
}

fn vector_move(inst: u32, vt: Vec) void {
    const result_reg = (inst >> 6) & 0x1F;
    const destination_lane = (inst >> 11) & 7;
    const element = (inst >> 21) & 7;

    for (0..8) |i| {
        set_acc_low(i, vt[i]);
    }

    vr[result_reg][destination_lane] = low16(acc[element]);
}

fn shuffle(source: Vec, op: u32) Vec {
    const e = op & 0xF;
    var result: Vec = undefined;

    for (0..8) |i| {
        if (e < 2) {
            result[i] = source[i];
        } else if (e < 4) {
            result[i] = source[(i & 0xE) + (e & 1)];
        } else if (e < 8) {
            result[i] = source[(i & 0xC) + (e & 3)];
        } else {
            result[i] = source[e & 7];
        }
    }

    return result;
}

fn vector_operation(inst: u32) void {
    const op = (inst >> 21) & 0x1F;
    const vs_reg = (inst >> 11) & 0x1F;
    const vt_reg = (inst >> 16) & 0x1F;
    const vd_reg = (inst >> 6) & 0x1F;
    const func = inst & 0x3F;
    const vs = vr[vs_reg];
    const vt = shuffle(vr[vt_reg], op);

    switch (func) {
        0 => vr[vd_reg] = vmulf(vs, vt),
        1 => vr[vd_reg] = vmulu(vs, vt),
        4 => vr[vd_reg] = vmudl(vs, vt),
        5 => vr[vd_reg] = vmudm(vs, vt),
        6 => vr[vd_reg] = vmudn(vs, vt),
        7 => vr[vd_reg] = vmudh(vs, vt),
        8 => vr[vd_reg] = vmacf(vs, vt),
        9 => vr[vd_reg] = vmacu(vs, vt),
        12 => vr[vd_reg] = vmadl(vs, vt),
        13 => vr[vd_reg] = vmadm(vs, vt),
        14 => vr[vd_reg] = vmadn(vs, vt),
        15 => vr[vd_reg] = vmadh(vs, vt),
        16 => vr[vd_reg] = vadd(vs, vt),
        17 => vr[vd_reg] = vsub(vs, vt),
        19 => vr[vd_reg] = vabs(vs, vt),
        20 => vr[vd_reg] = vaddc(vs, vt),
        21 => vr[vd_reg] = vsubc(vs, vt),
        29 => vr[vd_reg] = vsaw(inst),
        32 => vr[vd_reg] = vlt(vs, vt),
        33 => vr[vd_reg] = veq(vs, vt),
        34 => vr[vd_reg] = vne(vs, vt),
        35 => vr[vd_reg] = vge(vs, vt),
        36 => vr[vd_reg] = vcl(vs, vt),
        37 => vr[vd_reg] = vch(vs, vt),
        38 => vr[vd_reg] = vcr(vs, vt),
        39 => vr[vd_reg] = vmrg(vs, vt),
        40, 41, 42, 43, 44, 45 => vr[vd_reg] = vlogic(vs, vt, func - 40),
        48, 49, 50, 52, 53, 54 => vector_divide(inst, vt, func - 48),
        51 => vector_move(inst, vt),
        55 => {},
        else => vr[vd_reg] = @splat(0),
    }
}

fn vector_load(inst: u32) void {
    const base = (inst >> 21) & 0x1F;
    const vt: usize = (inst >> 16) & 0x1F;
    const op = (inst >> 11) & 0x1F;
    const e = (inst >> 7) & 0xF;
    const offset: i32 = @as(i32, @as(i7, @bitCast(@as(u7, @truncate(inst)))));

    switch (op) {
        0 => {
            const address = sr[base] +% @as(u32, @bitCast(offset));
            set_vector_byte(vt, e, dm(address));
        },
        1 => {
            const address = sr[base] +% @as(u32, @bitCast(offset * 2));

            for (0..2) |i| {
                set_vector_byte(vt, e + @as(u32, @intCast(i)), dm(address +% @as(u32, @intCast(i))));
            }
        },
        2 => {
            const address = sr[base] +% @as(u32, @bitCast(offset * 4));

            for (0..4) |i| {
                set_vector_byte(vt, e + @as(u32, @intCast(i)), dm(address +% @as(u32, @intCast(i))));
            }
        },
        3 => {
            const address = sr[base] +% @as(u32, @bitCast(offset * 8));

            for (0..8) |i| {
                set_vector_byte(vt, e + @as(u32, @intCast(i)), dm(address +% @as(u32, @intCast(i))));
            }
        },
        4 => {
            const address = (sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF;
            const count = 16 - (address & 15);

            for (0..count) |i| {
                if (e + i >= 16) {
                    break;
                }

                set_vector_byte(vt, e + @as(u32, @intCast(i)), dm(address +% @as(u32, @intCast(i))));
            }
        },
        5 => {
            const address = (sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF;
            const remain = address & 15;
            const start = 16 - remain;

            for (0..remain) |i| {
                set_vector_byte(vt, start + @as(u32, @intCast(i)), dm((address & ~@as(u32, 15)) +% @as(u32, @intCast(i))));
            }
        },
        6, 7 => {
            const address = sr[base] +% @as(u32, @bitCast(offset * 8));
            const shift: u4 = if (op == 6) 8 else 7;

            for (0..8) |i| {
                const index = (16 - e + @as(u32, @intCast(i))) & 15;
                const byte: u16 = dm(address +% index);
                vr[vt][i] = @bitCast(byte << shift);
            }
        },
        8 => {
            const address = (sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF;

            if (e == 0 and (address & 0xE) == 0) {
                for (0..8) |i| {
                    const byte: u16 = dm(address +% @as(u32, @intCast(i * 2)));
                    vr[vt][i] = @bitCast(byte << 7);
                }
            }
        },
        11 => {
            const address = (sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF;

            if ((e & 1) == 0 and (vt & 7) == 0 and (address & 15) == 0) {
                for (0..8) |i| {
                    const lane = (i -% (e / 2)) & 7;
                    vr[vt + i][lane] = dm_word16(address +% @as(u32, @intCast(i * 2)));
                }
            }
        },
        else => {},
    }
}

fn vector_store(inst: u32) void {
    const base = (inst >> 21) & 0x1F;
    const vt: usize = (inst >> 16) & 0x1F;
    const op = (inst >> 11) & 0x1F;
    const e = (inst >> 7) & 0xF;
    const offset: i32 = @as(i32, @as(i7, @bitCast(@as(u7, @truncate(inst)))));

    switch (op) {
        0 => {
            const address = sr[base] +% @as(u32, @bitCast(offset));
            set_dm(address, vector_byte(vt, e));
        },
        1 => {
            const address = sr[base] +% @as(u32, @bitCast(offset * 2));

            for (0..2) |i| {
                set_dm(address +% @as(u32, @intCast(i)), vector_byte(vt, e + @as(u32, @intCast(i))));
            }
        },
        2 => {
            const address = sr[base] +% @as(u32, @bitCast(offset * 4));

            for (0..4) |i| {
                set_dm(address +% @as(u32, @intCast(i)), vector_byte(vt, e + @as(u32, @intCast(i))));
            }
        },
        3 => {
            const address = sr[base] +% @as(u32, @bitCast(offset * 8));

            for (0..8) |i| {
                set_dm(address +% @as(u32, @intCast(i)), vector_byte(vt, e + @as(u32, @intCast(i))));
            }
        },
        4 => {
            const address = (sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF;
            const count = 16 - (address & 15);

            for (0..count) |i| {
                set_dm(address +% @as(u32, @intCast(i)), vector_byte(vt, e + @as(u32, @intCast(i))));
            }
        },
        5 => {
            const address = (sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF;
            const remain = address & 15;
            const start = 16 - remain;

            for (0..remain) |i| {
                set_dm((address & ~@as(u32, 15)) +% @as(u32, @intCast(i)), vector_byte(vt, start + @as(u32, @intCast(i))));
            }
        },
        6, 7 => {
            const address = sr[base] +% @as(u32, @bitCast(offset * 8));

            for (0..8) |i| {
                const index = e + @as(u32, @intCast(i));
                const lane = index & 7;
                var shift: u4 = 7;

                if ((op == 6) == ((index & 15) < 8)) {
                    shift = 8;
                }

                const bits: u16 = @bitCast(vr[vt][lane]);
                set_dm(address +% @as(u32, @intCast(i)), @truncate(bits >> shift));
            }
        },
        8 => {
            const address = (sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF;

            if (e == 0 and (address & 0xE) == 0) {
                for (0..8) |i| {
                    const bits: u16 = @bitCast(vr[vt][i]);
                    set_dm(address +% @as(u32, @intCast(i * 2)), @truncate(bits >> 7));
                }
            }
        },
        9 => {
            const address = ((sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF) & 0xFF3;

            if (e == 0 or e == 8) {
                const first: usize = if (e == 0) 0 else 4;

                for (0..4) |i| {
                    const bits: u16 = @bitCast(vr[vt][first + i]);
                    set_dm(address +% @as(u32, @intCast(i * 4)), @truncate(bits >> 7));
                }
            }
        },
        11 => {
            const address = (sr[base] +% @as(u32, @bitCast(offset * 16))) & 0xFFF;

            if ((e & 1) == 0 and (vt & 7) == 0 and (address & 15) == 0) {
                for (0..8) |i| {
                    const source = vt + ((e / 2 + i) % 8);
                    set_dm_word16(address +% @as(u32, @intCast(i * 2)), vr[source][i]);
                }
            }
        },
        else => {},
    }
}

fn rsp_dma(from_dram: bool) void {
    const length_register = if (from_dram) regs[SP_RD_LEN_REG] else regs[SP_WR_LEN_REG];
    var length = length_register & 0xFFF;
    var count = (length_register >> 12) & 0xFF;
    var skip = (length_register >> 20) & 0xFFF;

    length = length | 7;
    length = length + 1;
    count = count + 1;
    skip = skip + length;

    for (0..count) |row| {
        var i: u32 = 0;

        for (0..0x1000) |_| {
            if (i >= length) {
                break;
            }

            const mem_offset = (@as(u32, @intCast(row)) * length + regs[SP_MEM_ADDR_REG] + i) & 0x1FFF;
            const dram_offset = (@as(u32, @intCast(row)) * skip + regs[SP_DRAM_ADDR_REG] + i) & 0xFFFFFF;

            for (0..8) |k| {
                const mem_index = (mem_offset + @as(u32, @intCast(k))) & 0x1FFF;
                const dram_index = dram_offset + @as(u32, @intCast(k));

                if (from_dram) {
                    var value: u8 = 0;

                    if (dram_index < rdram.DRAM_SIZE) {
                        value = rdram.read_byte(dram_index);
                    }

                    mem[mem_index] = value;
                } else if (dram_index < rdram.DRAM_SIZE) {
                    rdram.write_byte(dram_index, mem[mem_index]);
                }
            }

            i = i + 8;
        }
    }

    regs[SP_DMA_BUSY_REG] = 0;
    regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~STATUS_DMA_BUSY;
}

fn cp0_read(register: u32, rt: u32) void {
    const index = register & 15;

    if (index < 8) {
        sr[rt] = regs[index];

        if (index == SP_SEMAPHORE_REG) {
            if (regs[SP_SEMAPHORE_REG] != 0) {
                regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | STATUS_HALT;
            }

            regs[SP_SEMAPHORE_REG] = 1;
        }

        if (index == SP_STATUS_REG) {
            status_reads[rt] = status_reads[rt] + 1;

            if (status_reads[rt] >= status_timeout) {
                regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | STATUS_HALT;
            }
        }
    } else {
        sr[rt] = rdp.dpc[index - 8];
    }

    sr[0] = 0;
}

fn write_status_bit(clear_mask: u32, set_mask: u32, bit: u5, value: u32) void {
    if ((value & clear_mask) != 0) {
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~(@as(u32, 1) << bit);
    }

    if ((value & set_mask) != 0) {
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | (@as(u32, 1) << bit);
    }
}

fn cp0_write_status(value: u32) void {
    write_status_bit(0x1, 0x2, 0, value);
    write_status_bit(0x4, 0, 1, value);

    mi.regs[mi.INTR_REG] = mi.regs[mi.INTR_REG] & ~((value & 0x8) >> 3);
    mi.regs[mi.INTR_REG] = mi.regs[mi.INTR_REG] | ((value & 0x10) >> 4);
    regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | ((value & 0x10) >> 4);

    write_status_bit(0x20, 0, 5, value);
    write_status_bit(0x80, 0x100, 6, value);
    write_status_bit(0x200, 0x400, 7, value);
    write_status_bit(0x800, 0x1000, 8, value);
    write_status_bit(0x2000, 0x4000, 9, value);
    write_status_bit(0x8000, 0x10000, 10, value);
    write_status_bit(0x20000, 0x40000, 11, value);
    write_status_bit(0x80000, 0x100000, 12, value);
    write_status_bit(0x200000, 0x400000, 13, value);
    write_status_bit(0x800000, 0x1000000, 14, value);
}

fn cp0_write_command_status(value: u32) void {
    const status = &rdp.dpc[rdp.DPC_STATUS_REG];

    if ((value & 0x1) != 0) {
        status.* = status.* & ~@as(u32, 1);
    }

    if ((value & 0x2) != 0) {
        status.* = status.* | 1;
    }

    if ((value & 0x4) != 0) {
        status.* = status.* & ~@as(u32, 2);
    }

    if ((value & 0x8) != 0) {
        status.* = status.* | 2;
    }

    if ((value & 0x10) != 0) {
        status.* = status.* & ~@as(u32, 4);
    }

    if ((value & 0x20) != 0) {
        status.* = status.* | 4;
    }

    if ((value & 0x40) == 0) {
        rdp.dpc[rdp.DPC_TMEM_REG] = rdp.dpc[rdp.DPC_TMEM_REG];
    } else {
        rdp.dpc[rdp.DPC_TMEM_REG] = 0;
    }

    if ((value & 0x200) != 0) {
        rdp.dpc[rdp.DPC_CLOCK_REG] = 0;
    }
}

fn cp0_write(register: u32, rt: u32) void {
    const value = sr[rt];

    switch (register & 15) {
        0 => regs[SP_MEM_ADDR_REG] = value & 0xFFFFFFF8,
        1 => regs[SP_DRAM_ADDR_REG] = value & 0xFFFFFFF8,
        2 => {
            regs[SP_RD_LEN_REG] = value | 7;
            rsp_dma(true);
        },
        3 => {
            regs[SP_WR_LEN_REG] = value | 7;
            rsp_dma(false);
        },
        4 => cp0_write_status(value),
        7 => regs[SP_SEMAPHORE_REG] = 0,
        8 => {
            const source = value & 0xFFFFFFF8;
            rdp.dpc[rdp.DPC_END_REG] = source;
            rdp.dpc[rdp.DPC_CURRENT_REG] = source;
            rdp.dpc[rdp.DPC_START_REG] = source;
        },
        9 => {
            rdp.dpc[rdp.DPC_END_REG] = value & 0xFFFFFFF8;
            rdp.process_list();
        },
        11 => cp0_write_command_status(value),
        12 => rdp.dpc[rdp.DPC_CLOCK_REG] = value,
        else => {},
    }
}

fn set_pc(address: u32) void {
    temp_pc = address & 0xFFC;
    stage = 1;
}

fn rsp_break() void {
    regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | STATUS_BROKE | STATUS_HALT;

    if ((regs[SP_STATUS_REG] & STATUS_INTR_BREAK) != 0) {
        mi.regs[mi.INTR_REG] = mi.regs[mi.INTR_REG] | 1;
    }
}

fn special(inst: u32, next_pc: u32) void {
    const rs = (inst >> 21) & 0x1F;
    const rt = (inst >> 16) & 0x1F;
    const rd = (inst >> 11) & 0x1F;
    const shift: u5 = @truncate(inst >> 6);

    switch (inst & 0x3F) {
        0 => sr[rd] = sr[rt] << shift,
        2 => sr[rd] = sr[rt] >> shift,
        3 => sr[rd] = @bitCast(@as(i32, @bitCast(sr[rt])) >> shift),
        4 => sr[rd] = sr[rt] << @as(u5, @truncate(sr[rs])),
        6 => sr[rd] = sr[rt] >> @as(u5, @truncate(sr[rs])),
        7 => sr[rd] = @bitCast(@as(i32, @bitCast(sr[rt])) >> @as(u5, @truncate(sr[rs]))),
        8 => set_pc(sr[rs]),
        9 => {
            sr[rd] = (next_pc +% 4) & 0xFFF;
            set_pc(sr[rs]);
        },
        13 => rsp_break(),
        32, 33 => sr[rd] = sr[rs] +% sr[rt],
        34, 35 => sr[rd] = sr[rs] -% sr[rt],
        36 => sr[rd] = sr[rs] & sr[rt],
        37 => sr[rd] = sr[rs] | sr[rt],
        38 => sr[rd] = sr[rs] ^ sr[rt],
        39 => sr[rd] = ~(sr[rs] | sr[rt]),
        42 => sr[rd] = @intFromBool(@as(i32, @bitCast(sr[rs])) < @as(i32, @bitCast(sr[rt]))),
        43 => sr[rd] = @intFromBool(sr[rs] < sr[rt]),
        else => {},
    }
}

fn branch_target(inst: u32, next_pc: u32) u32 {
    return (next_pc +% (inst << 2)) & 0xFFC;
}

fn regimm(inst: u32, next_pc: u32) void {
    const rs = (inst >> 21) & 0x1F;
    const rt = (inst >> 16) & 0x1F;
    const value: i32 = @bitCast(sr[rs]);

    switch (rt) {
        16 => {
            sr[31] = (next_pc +% 4) & 0xFFF;

            if (value < 0) {
                set_pc(branch_target(inst, next_pc));
            }
        },
        0 => {
            if (value < 0) {
                set_pc(branch_target(inst, next_pc));
            }
        },
        17 => {
            sr[31] = (next_pc +% 4) & 0xFFF;

            if (value >= 0) {
                set_pc(branch_target(inst, next_pc));
            }
        },
        1 => {
            if (value >= 0) {
                set_pc(branch_target(inst, next_pc));
            }
        },
        else => {},
    }
}

fn cop0(inst: u32) void {
    const rd = (inst >> 11) & 0x1F;
    const rs = (inst >> 21) & 0x1F;
    const rt = (inst >> 16) & 0x1F;

    switch (rs) {
        0 => cp0_read(rd, rt),
        4 => cp0_write(rd, rt),
        else => {},
    }
}

fn cop2(inst: u32) void {
    const op = (inst >> 21) & 0x1F;
    const rt = (inst >> 16) & 0x1F;
    const rd = (inst >> 11) & 0x1F;
    const element = (inst >> 7) & 0xF;

    switch (op) {
        0 => {
            const high: u32 = vector_byte(rd, element);
            const low: u32 = vector_byte(rd, element + 1);
            const value: i16 = @bitCast(@as(u16, @truncate((high << 8) | low)));
            sr[rt] = @bitCast(@as(i32, value));
        },
        2 => {
            var flags: u16 = 0;

            switch (rd & 3) {
                0 => flags = vco_get(),
                1 => flags = vcc_get(),
                else => flags = vce_get(),
            }

            const value: i16 = @bitCast(flags);
            sr[rt] = @bitCast(@as(i32, value));
        },
        4 => {
            set_vector_byte(rd, element, @truncate(sr[rt] >> 8));

            if (element < 15) {
                set_vector_byte(rd, element + 1, @truncate(sr[rt]));
            }
        },
        6 => {
            const flags: u16 = @truncate(sr[rt]);

            switch (rd & 3) {
                0 => vco_set(flags),
                1 => vcc_set(flags),
                else => vce_set(flags),
            }
        },
        16...31 => vector_operation(inst),
        else => {},
    }
}

fn simm(inst: u32) u32 {
    return @bitCast(@as(i32, @as(i16, @bitCast(@as(u16, @truncate(inst))))));
}

fn execute(inst: u32, next_pc: u32) void {
    const rs = (inst >> 21) & 0x1F;
    const rt = (inst >> 16) & 0x1F;
    const imm = inst & 0xFFFF;

    switch (inst >> 26) {
        0 => special(inst, next_pc),
        1 => regimm(inst, next_pc),
        2 => set_pc(inst << 2),
        3 => {
            sr[31] = (next_pc +% 4) & 0xFFF;
            set_pc(inst << 2);
        },
        4 => {
            if (sr[rs] == sr[rt]) {
                set_pc(branch_target(inst, next_pc));
            }
        },
        5 => {
            if (sr[rs] != sr[rt]) {
                set_pc(branch_target(inst, next_pc));
            }
        },
        6 => {
            if (@as(i32, @bitCast(sr[rs])) <= 0) {
                set_pc(branch_target(inst, next_pc));
            }
        },
        7 => {
            if (@as(i32, @bitCast(sr[rs])) > 0) {
                set_pc(branch_target(inst, next_pc));
            }
        },
        8, 9 => sr[rt] = sr[rs] +% simm(inst),
        10 => sr[rt] = @intFromBool(@as(i32, @bitCast(sr[rs])) < @as(i32, @bitCast(simm(inst)))),
        11 => sr[rt] = @intFromBool(sr[rs] < imm),
        12 => sr[rt] = sr[rs] & imm,
        13 => sr[rt] = sr[rs] | imm,
        14 => sr[rt] = sr[rs] ^ imm,
        15 => sr[rt] = imm << 16,
        16 => cop0(inst),
        18 => cop2(inst),
        32 => {
            const value: i8 = @bitCast(dm(sr[rs] +% simm(inst)));
            sr[rt] = @bitCast(@as(i32, value));
        },
        33 => {
            const address = sr[rs] +% simm(inst);
            sr[rt] = @bitCast(@as(i32, dm_word16(address)));
        },
        35, 39 => {
            const address = sr[rs] +% simm(inst);
            sr[rt] = (@as(u32, dm(address)) << 24) | (@as(u32, dm(address +% 1)) << 16) | (@as(u32, dm(address +% 2)) << 8) | dm(address +% 3);
        },
        36 => sr[rt] = dm(sr[rs] +% simm(inst)),
        37 => {
            const address = sr[rs] +% simm(inst);
            sr[rt] = (@as(u32, dm(address)) << 8) | dm(address +% 1);
        },
        40 => set_dm(sr[rs] +% simm(inst), @truncate(sr[rt])),
        41 => {
            const address = sr[rs] +% simm(inst);
            set_dm(address, @truncate(sr[rt] >> 8));
            set_dm(address +% 1, @truncate(sr[rt]));
        },
        43 => {
            const address = sr[rs] +% simm(inst);
            set_dm(address, @truncate(sr[rt] >> 24));
            set_dm(address +% 1, @truncate(sr[rt] >> 16));
            set_dm(address +% 2, @truncate(sr[rt] >> 8));
            set_dm(address +% 3, @truncate(sr[rt]));
        },
        50 => vector_load(inst),
        58 => vector_store(inst),
        else => {},
    }

    sr[0] = 0;
}

fn run_task() void {
    pc = program_counter_reg & 0xFFC;

    for (0..0x7FFFFFFF) |_| {
        const inst = word(0x1000 + pc);
        const next_pc = (pc +% 4) & 0xFFC;

        execute(inst, next_pc);

        if ((regs[SP_STATUS_REG] & STATUS_HALT) != 0) {
            program_counter_reg = next_pc;
            return;
        }

        if (stage == 2) {
            stage = 0;
            pc = temp_pc;
        } else {
            stage = stage * 2;
            pc = next_pc;
        }
    }
}

fn run_rsp() void {
    if ((regs[SP_STATUS_REG] & (STATUS_HALT | STATUS_BROKE)) != 0) {
        return;
    }

    status_reads = @splat(0);
    run_task();

    if ((regs[SP_STATUS_REG] & STATUS_BROKE) != 0) {
        return;
    }

    if ((mi.regs[mi.INTR_REG] & 1) != 0) {
        cpu.interrupt.check_interrupt(cpu.CP0_CAUSE_IP2, mi.pending());
    } else if (regs[SP_SEMAPHORE_REG] == 0) {
        status_timeout = 16;
    }

    regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~STATUS_HALT;
}

fn do_dma(dma: Dma) void {
    const length = (dma.length & 0xFFF | 7) + 1;
    const count = ((dma.length >> 12) & 0xFF) + 1;
    const skip = (dma.length >> 20) & 0xFFF;
    var memory_address = dma.memory_address & 0xFF8;
    var dram_address = dma.dram_address & 0xFFFFF8;
    const bank: u32 = dma.memory_address & 0x1000;

    for (0..count) |_| {
        for (0..length) |_| {
            const mem_index = bank + (memory_address & 0xFFF);
            const dram_index = dram_address & 0x7FFFFF;

            if (dma.direction == .read) {
                rdram.write_byte(dram_index, mem[mem_index]);
            } else {
                mem[mem_index] = rdram.read_byte(dram_index);
            }

            memory_address = memory_address + 1;
            dram_address = dram_address + 1;
        }

        dram_address = dram_address + skip;
    }

    regs[SP_MEM_ADDR_REG] = memory_address & 0xFFF;
    regs[SP_DRAM_ADDR_REG] = dram_address & 0xFFFFFF;
    regs[SP_RD_LEN_REG] = 0xFF8;

    cpu.cp0_update_count();
    cpu.interrupt.add_event(cpu.interrupt.RSP_DMA_EVT, (@as(u32, @intCast(count)) * length) / 8);
}

fn fifo_push(direction: DmaDirection) void {
    if (regs[SP_DMA_FULL_REG] != 0) {
        return;
    }

    var length = regs[SP_RD_LEN_REG];

    if (direction == .read) {
        length = regs[SP_WR_LEN_REG];
    }

    const dma = Dma{
        .direction = direction,
        .length = length,
        .memory_address = regs[SP_MEM_ADDR_REG],
        .dram_address = regs[SP_DRAM_ADDR_REG],
    };

    if (regs[SP_DMA_BUSY_REG] != 0) {
        dma_fifo[1] = dma;
        regs[SP_DMA_FULL_REG] = 1;
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | STATUS_DMA_FULL;
    } else {
        dma_fifo[0] = dma;
        regs[SP_DMA_BUSY_REG] = 1;
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | STATUS_DMA_BUSY;
        do_dma(dma_fifo[0]);
    }
}

fn fifo_pop() void {
    if (regs[SP_DMA_FULL_REG] != 0) {
        dma_fifo[0] = dma_fifo[1];
        regs[SP_DMA_FULL_REG] = 0;
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~STATUS_DMA_FULL;
        do_dma(dma_fifo[0]);
    } else {
        regs[SP_DMA_BUSY_REG] = 0;
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~STATUS_DMA_BUSY;
    }
}

fn do_task() void {
    var delay: u32 = 0;
    const task_type = word(0xFC0);

    run_rsp();

    if (task_type == 1) {
        if ((mi.regs[mi.INTR_REG] & mi.INTR_DP) != 0) {
            mi.regs[mi.INTR_REG] = mi.regs[mi.INTR_REG] & ~mi.INTR_DP;

            if ((rdp.dpc[rdp.DPC_STATUS_REG] & rdp.STATUS_FREEZE) == 0) {
                cpu.cp0_update_count();
                cpu.interrupt.add_event(cpu.interrupt.DP_INT, 4000);
            }
        }

        delay = 1000;
    } else if (task_type == 2) {
        delay = 4000;
    }

    task_locked = false;

    if ((regs[SP_STATUS_REG] & (STATUS_HALT | STATUS_BROKE)) == 0) {
        task_locked = true;
        mi.regs[mi.INTR_REG] = mi.regs[mi.INTR_REG] | mi.INTR_SP;
    }

    if ((mi.regs[mi.INTR_REG] & mi.INTR_SP) != 0) {
        cpu.cp0_update_count();
        cpu.interrupt.add_event(cpu.interrupt.SP_INT, delay);
        mi.regs[mi.INTR_REG] = mi.regs[mi.INTR_REG] & ~mi.INTR_SP;
    }

    regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~(STATUS_TASKDONE | STATUS_BROKE | STATUS_HALT);
}

fn update_status(value: u32) void {
    if ((value & 0x3) == 0x1) {
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~STATUS_HALT;
    }

    if ((value & 0x3) == 0x2) {
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | STATUS_HALT;
    }

    if ((value & 0x4) != 0) {
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~STATUS_BROKE;
    }

    if ((value & 0x18) == 0x8) {
        mi.clear_interrupt(mi.INTR_SP);
    }

    if ((value & 0x18) == 0x10) {
        mi.signal_interrupt(mi.INTR_SP);
    }

    const pairs = [10][3]u32{
        .{ 0x60, 0x20, STATUS_SSTEP },
        .{ 0x180, 0x80, STATUS_INTR_BREAK },
        .{ 0x600, 0x200, 0x80 },
        .{ 0x1800, 0x800, 0x100 },
        .{ 0x6000, 0x2000, 0x200 },
        .{ 0x18000, 0x8000, 0x400 },
        .{ 0x60000, 0x20000, 0x800 },
        .{ 0x180000, 0x80000, 0x1000 },
        .{ 0x600000, 0x200000, 0x2000 },
        .{ 0x1800000, 0x800000, 0x4000 },
    };

    for (pairs) |entry| {
        const field = value & entry[0];

        if (field == entry[1]) {
            regs[SP_STATUS_REG] = regs[SP_STATUS_REG] & ~entry[2];
        } else if (field == (entry[1] << 1)) {
            regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | entry[2];
        }
    }

    if (task_locked and cpu.interrupt.get_event(cpu.interrupt.SP_INT) != null) {
        return;
    }

    if ((value & 0x3) != 1 and (value & 0x4) == 0 and !task_locked) {
        return;
    }

    if ((regs[SP_STATUS_REG] & STATUS_HALT) == 0) {
        do_task();
    }
}

pub fn read_regs(address: u32) u32 {
    const reg = (address & 0x1F) >> 2;
    const value = regs[reg];

    if (reg == SP_SEMAPHORE_REG) {
        regs[SP_SEMAPHORE_REG] = 1;
    }

    return value;
}

pub fn write_regs(address: u32, value: u32, mask: u32) void {
    const reg = (address & 0x1F) >> 2;

    switch (reg) {
        SP_STATUS_REG => {
            update_status(value & mask);
            return;
        },
        SP_DMA_FULL_REG, SP_DMA_BUSY_REG => {
            return;
        },
        else => {},
    }

    memory.masked_write(&regs[reg], value, mask);

    switch (reg) {
        SP_RD_LEN_REG => fifo_push(.write),
        SP_WR_LEN_REG => fifo_push(.read),
        SP_SEMAPHORE_REG => regs[SP_SEMAPHORE_REG] = 0,
        else => {},
    }
}

pub fn read_regs2(address: u32) u32 {
    const reg = (address & 0x7) >> 2;

    if (reg == 0) {
        return program_counter_reg & 0xFFC;
    }

    return 0;
}

pub fn write_regs2(address: u32, value: u32, mask: u32) void {
    const reg = (address & 0x7) >> 2;

    if (reg == 0) {
        memory.masked_write(&program_counter_reg, value, mask & 0xFFC);
    }
}

pub fn interrupt_event() void {
    if (task_locked and (regs[SP_STATUS_REG] & (STATUS_HALT | STATUS_BROKE)) == 0) {
        do_task();
        return;
    }

    if (!task_locked) {
        regs[SP_STATUS_REG] = regs[SP_STATUS_REG] | STATUS_TASKDONE | STATUS_BROKE | STATUS_HALT;
    }

    if ((regs[SP_STATUS_REG] & STATUS_INTR_BREAK) != 0) {
        mi.raise_interrupt(mi.INTR_SP);
    }
}

pub fn end_of_dma_event() void {
    fifo_pop();
}
