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
const Lanes = @Vector(8, i16);
const Unsigned = @Vector(8, u16);
const Wide = @Vector(8, i32);
const Bools = @Vector(8, bool);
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
var acc_low: Unsigned = @splat(0);
var acc_middle: Unsigned = @splat(0);
var acc_high: Unsigned = @splat(0);
var flag_carry: u8 = 0;
var flag_not_equal: u8 = 0;
var flag_clip: u8 = 0;
var flag_compare: u8 = 0;
var flag_extension: u8 = 0;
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
    acc_low = @splat(0);
    acc_middle = @splat(0);
    acc_high = @splat(0);
    flag_carry = 0;
    flag_not_equal = 0;
    flag_clip = 0;
    flag_compare = 0;
    flag_extension = 0;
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

fn unsigned(value: Lanes) Unsigned {
    return @bitCast(value);
}

fn lower(value: Wide) Unsigned {
    const narrow: Lanes = @truncate(value);
    return @bitCast(narrow);
}

fn lane_mask(value: Bools) u8 {
    return @bitCast(value);
}

fn lanes(value: u8) Bools {
    return @bitCast(value);
}

fn choose(select: u8, pass: Lanes, fail: Lanes) Lanes {
    return @select(i16, lanes(select), pass, fail);
}

fn clamp_lanes(value: Wide) Lanes {
    const bounded = @max(@min(value, @as(Wide, @splat(32767))), @as(Wide, @splat(-32768)));
    return @intCast(bounded);
}

fn vco_get() u16 {
    return @as(u16, flag_carry) | (@as(u16, flag_not_equal) << 8);
}

fn vcc_get() u16 {
    return @as(u16, flag_compare) | (@as(u16, flag_clip) << 8);
}

fn vce_get() u16 {
    return flag_extension;
}

fn vco_set(value: u16) void {
    flag_carry = @truncate(value);
    flag_not_equal = @truncate(value >> 8);
}

fn vcc_set(value: u16) void {
    flag_compare = @truncate(value);
    flag_clip = @truncate(value >> 8);
}

fn vce_set(value: u16) void {
    flag_extension = @truncate(value);
}

fn load(low: Unsigned, middle: Unsigned, high: Unsigned) void {
    acc_low = low;
    acc_middle = middle;
    acc_high = high;
}

fn accumulate(low: Unsigned, middle: Unsigned, high: Unsigned) void {
    const first = @addWithOverflow(acc_low, low);
    const second = @addWithOverflow(acc_middle, middle);
    const third = @addWithOverflow(second[0], @as(Unsigned, first[1]));

    acc_low = first[0];
    acc_middle = third[0];
    acc_high = acc_high +% high +% @as(Unsigned, second[1] | third[1]);
}

fn accumulator_top() Wide {
    const high: Lanes = @bitCast(acc_high);
    return (@as(Wide, high) << @splat(16)) | @as(Wide, acc_middle);
}

fn signed_result() Lanes {
    return clamp_lanes(accumulator_top());
}

fn unsigned_result() Lanes {
    const clamped = signed_result();
    const middle: Lanes = @bitCast(acc_middle);
    const above = @select(i16, clamped > middle, @as(Lanes, @splat(-1)), clamped);
    return @select(i16, clamped < @as(Lanes, @splat(0)), @as(Lanes, @splat(0)), above);
}

fn clamped_low_result() Lanes {
    const clamped = signed_result();
    const middle: Lanes = @bitCast(acc_middle);
    const low: Lanes = @bitCast(acc_low);
    return @select(i16, clamped != middle, clamped ^ @as(Lanes, @splat(-32768)), low);
}

fn vmulf(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, vs) * @as(Wide, vt);
    const low = lower(product << @splat(1));
    const middle = lower(product >> @splat(15));
    const high = lower(product >> @splat(31));
    load(low, middle, high);
    accumulate(@splat(0x8000), @splat(0), @splat(0));
    return signed_result();
}

fn vmulu(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, vs) * @as(Wide, vt);
    const low = lower(product << @splat(1));
    const middle = lower(product >> @splat(15));
    const high = lower(product >> @splat(31));
    load(low, middle, high);
    accumulate(@splat(0x8000), @splat(0), @splat(0));
    return unsigned_result();
}

fn vmudl(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(@Vector(8, u32), unsigned(vs)) * @as(@Vector(8, u32), unsigned(vt));
    const low: Unsigned = @truncate(product >> @splat(16));
    const middle: Unsigned = @splat(0);
    const high: Unsigned = @splat(0);
    load(low, middle, high);
    return @bitCast(acc_low);
}

fn vmudm(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, vs) * @as(Wide, unsigned(vt));
    const low = lower(product);
    const middle = lower(product >> @splat(16));
    const high = lower(product >> @splat(31));
    load(low, middle, high);
    return @bitCast(acc_middle);
}

fn vmudn(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, unsigned(vs)) * @as(Wide, vt);
    const low = lower(product);
    const middle = lower(product >> @splat(16));
    const high = lower(product >> @splat(31));
    load(low, middle, high);
    return @bitCast(acc_low);
}

fn vmudh(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, vs) * @as(Wide, vt);
    const low: Unsigned = @splat(0);
    const middle = lower(product);
    const high = lower(product >> @splat(16));
    load(low, middle, high);
    return signed_result();
}

fn vmacf(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, vs) * @as(Wide, vt);
    const low = lower(product << @splat(1));
    const middle = lower(product >> @splat(15));
    const high = lower(product >> @splat(31));
    accumulate(low, middle, high);
    return signed_result();
}

fn vmacu(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, vs) * @as(Wide, vt);
    const low = lower(product << @splat(1));
    const middle = lower(product >> @splat(15));
    const high = lower(product >> @splat(31));
    accumulate(low, middle, high);
    return unsigned_result();
}

fn vmadl(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(@Vector(8, u32), unsigned(vs)) * @as(@Vector(8, u32), unsigned(vt));
    const low: Unsigned = @truncate(product >> @splat(16));
    const middle: Unsigned = @splat(0);
    const high: Unsigned = @splat(0);
    accumulate(low, middle, high);
    return clamped_low_result();
}

fn vmadm(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, vs) * @as(Wide, unsigned(vt));
    const low = lower(product);
    const middle = lower(product >> @splat(16));
    const high = lower(product >> @splat(31));
    accumulate(low, middle, high);
    return signed_result();
}

fn vmadn(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, unsigned(vs)) * @as(Wide, vt);
    const low = lower(product);
    const middle = lower(product >> @splat(16));
    const high = lower(product >> @splat(31));
    accumulate(low, middle, high);
    return clamped_low_result();
}

fn vmadh(vs: Lanes, vt: Lanes) Lanes {
    const product = @as(Wide, vs) * @as(Wide, vt);
    const low: Unsigned = @splat(0);
    const middle = lower(product);
    const high = lower(product >> @splat(16));
    accumulate(low, middle, high);
    return signed_result();
}

fn vadd(vs: Lanes, vt: Lanes) Lanes {
    const carry: Wide = @intFromBool(lanes(flag_carry));
    const sum = @as(Wide, vs) + @as(Wide, vt) + carry;

    acc_low = lower(sum);
    flag_carry = 0;
    flag_not_equal = 0;
    return clamp_lanes(sum);
}

fn vsub(vs: Lanes, vt: Lanes) Lanes {
    const carry: Wide = @intFromBool(lanes(flag_carry));
    const difference = @as(Wide, vs) - @as(Wide, vt) - carry;

    acc_low = lower(difference);
    flag_carry = 0;
    flag_not_equal = 0;
    return clamp_lanes(difference);
}

fn vabs(vs: Lanes, vt: Lanes) Lanes {
    const zero: Lanes = @splat(0);
    const negated = clamp_lanes(-@as(Wide, vt));
    const positive = @select(i16, vs == zero, zero, vt);
    const result = @select(i16, vs < zero, negated, positive);

    acc_low = unsigned(result);
    return result;
}

fn vaddc(vs: Lanes, vt: Lanes) Lanes {
    const sum = @addWithOverflow(unsigned(vs), unsigned(vt));

    acc_low = sum[0];
    flag_not_equal = 0;
    flag_carry = lane_mask(sum[1] != @as(@Vector(8, u1), @splat(0)));
    return @bitCast(sum[0]);
}

fn vsubc(vs: Lanes, vt: Lanes) Lanes {
    const difference = @subWithOverflow(unsigned(vs), unsigned(vt));

    acc_low = difference[0];
    flag_not_equal = lane_mask(vs != vt);
    flag_carry = lane_mask(difference[1] != @as(@Vector(8, u1), @splat(0)));
    return @bitCast(difference[0]);
}

fn vsaw(inst: u32) Lanes {
    const element = ((inst >> 21) & 0xF) ^ 8;

    switch (element) {
        0 => return @bitCast(acc_high),
        1 => return @bitCast(acc_middle),
        2 => return @bitCast(acc_low),
        else => return @splat(0),
    }
}

fn finish_compare(result: Lanes) Lanes {
    acc_low = unsigned(result);
    flag_carry = 0;
    flag_not_equal = 0;
    flag_clip = 0;
    return result;
}

fn vlt(vs: Lanes, vt: Lanes) Lanes {
    const equal_carry = lane_mask(vs == vt) & flag_not_equal & flag_carry;
    flag_compare = lane_mask(vs < vt) | equal_carry;
    return finish_compare(choose(flag_compare, vs, vt));
}

fn veq(vs: Lanes, vt: Lanes) Lanes {
    flag_compare = lane_mask(vs == vt) & ~flag_not_equal;
    return finish_compare(vt);
}

fn vne(vs: Lanes, vt: Lanes) Lanes {
    flag_compare = lane_mask(vs != vt) | flag_not_equal;
    return finish_compare(vs);
}

fn vge(vs: Lanes, vt: Lanes) Lanes {
    const equal_ok = lane_mask(vs == vt) & ~(flag_not_equal & flag_carry);
    flag_compare = lane_mask(vs > vt) | equal_ok;
    return finish_compare(choose(flag_compare, vs, vt));
}

fn vcl(vs: Lanes, vt: Lanes) Lanes {
    const vb = unsigned(vs);
    const vt_bits = unsigned(vt);
    const negative = flag_carry;
    const equal = ~flag_not_equal;
    const vc = @select(u16, lanes(negative), @as(Unsigned, @splat(0)) -% vt_bits, vt_bits);
    const zero_low = lane_mask(vb == vc);
    const no_carry = ~lane_mask(@addWithOverflow(vb, vt_bits)[1] != @as(@Vector(8, u1), @splat(0)));
    const generated = (zero_low | no_carry) & flag_extension;
    const length = (zero_low & no_carry & ~flag_extension) | generated;
    const greater_equal = lane_mask(vb >= vc);
    const update_le = equal & negative;
    const update_ge = equal & ~negative;

    flag_compare = (flag_compare & ~update_le) | (length & update_le);
    flag_clip = (flag_clip & ~update_ge) | (greater_equal & update_ge);

    const selected = (flag_compare & negative) | (flag_clip & ~negative);
    const result = choose(selected, @bitCast(vc), vs);

    acc_low = unsigned(result);
    flag_carry = 0;
    flag_not_equal = 0;
    flag_extension = 0;
    return result;
}

fn vch(vs: Lanes, vt: Lanes) Lanes {
    const zero: Lanes = @splat(0);
    const sign_mask = (vs ^ vt) >> @splat(15);
    const sign = lane_mask(sign_mask != zero);
    const corner = lane_mask(vt == @as(Lanes, @splat(-32768)));
    var vc = vt ^ sign_mask;

    flag_extension = lane_mask(vs == vc) & sign;
    vc = choose(sign & ~corner, vc +% @as(Lanes, @splat(1)), vc);

    const equal = (lane_mask(vs == vc) & ~corner) | flag_extension;
    const greater_equal = lane_mask((sign_mask | vs) >= vt);
    const less_sign = lane_mask((vc -% vs) >= zero);
    const less_other = lane_mask(vt < zero);
    const less = (less_sign & sign) | (less_other & ~sign);
    const compare = (less & sign) | (greater_equal & ~sign);
    const result = choose(compare, vc, vs);

    acc_low = unsigned(result);
    flag_clip = greater_equal;
    flag_compare = less;
    flag_not_equal = ~equal;
    flag_carry = sign;
    return result;
}

fn vcr(vs: Lanes, vt: Lanes) Lanes {
    const sign_mask = (vs ^ vt) >> @splat(15);
    const sign = lane_mask(sign_mask != @as(Lanes, @splat(0)));
    const less = lane_mask(vt <= ~(vs & sign_mask));
    const greater_equal = lane_mask((vs | sign_mask) >= vt);
    const selected = (less & sign) | (greater_equal & ~sign);
    const result = choose(selected, vt ^ sign_mask, vs);

    acc_low = unsigned(result);
    flag_clip = greater_equal;
    flag_compare = less;
    flag_carry = 0;
    flag_not_equal = 0;
    flag_extension = 0;
    return result;
}

fn vmrg(vs: Lanes, vt: Lanes) Lanes {
    const result = choose(flag_compare, vs, vt);

    acc_low = unsigned(result);
    return result;
}

fn vlogic(vs: Lanes, vt: Lanes, kind: u32) Lanes {
    var result: Lanes = undefined;

    switch (kind) {
        0 => result = vs & vt,
        1 => result = ~(vs & vt),
        2 => result = vs | vt,
        3 => result = ~(vs | vt),
        4 => result = vs ^ vt,
        else => result = ~(vs ^ vt),
    }

    acc_low = unsigned(result);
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

    acc_low = unsigned(vt);
}

fn vector_move(inst: u32, vt: Vec) void {
    const result_reg = (inst >> 6) & 0x1F;
    const destination_lane = (inst >> 11) & 7;
    const element = (inst >> 21) & 7;

    acc_low = unsigned(vt);
    vr[result_reg][destination_lane] = vr_low(element);
}

fn vr_low(element: u32) i16 {
    const low: Vec = @bitCast(acc_low);
    return low[element];
}

fn shuffle(source: Lanes, op: u32) Lanes {
    switch (op & 0xF) {
        0, 1 => return source,
        2 => return @shuffle(i16, source, undefined, [8]i32{ 0, 0, 2, 2, 4, 4, 6, 6 }),
        3 => return @shuffle(i16, source, undefined, [8]i32{ 1, 1, 3, 3, 5, 5, 7, 7 }),
        4 => return @shuffle(i16, source, undefined, [8]i32{ 0, 0, 0, 0, 4, 4, 4, 4 }),
        5 => return @shuffle(i16, source, undefined, [8]i32{ 1, 1, 1, 1, 5, 5, 5, 5 }),
        6 => return @shuffle(i16, source, undefined, [8]i32{ 2, 2, 2, 2, 6, 6, 6, 6 }),
        7 => return @shuffle(i16, source, undefined, [8]i32{ 3, 3, 3, 3, 7, 7, 7, 7 }),
        8 => return @shuffle(i16, source, undefined, [8]i32{ 0, 0, 0, 0, 0, 0, 0, 0 }),
        9 => return @shuffle(i16, source, undefined, [8]i32{ 1, 1, 1, 1, 1, 1, 1, 1 }),
        10 => return @shuffle(i16, source, undefined, [8]i32{ 2, 2, 2, 2, 2, 2, 2, 2 }),
        11 => return @shuffle(i16, source, undefined, [8]i32{ 3, 3, 3, 3, 3, 3, 3, 3 }),
        12 => return @shuffle(i16, source, undefined, [8]i32{ 4, 4, 4, 4, 4, 4, 4, 4 }),
        13 => return @shuffle(i16, source, undefined, [8]i32{ 5, 5, 5, 5, 5, 5, 5, 5 }),
        14 => return @shuffle(i16, source, undefined, [8]i32{ 6, 6, 6, 6, 6, 6, 6, 6 }),
        else => return @shuffle(i16, source, undefined, [8]i32{ 7, 7, 7, 7, 7, 7, 7, 7 }),
    }
}

fn vector_operation(inst: u32) void {
    const op = (inst >> 21) & 0x1F;
    const vs_reg = (inst >> 11) & 0x1F;
    const vt_reg = (inst >> 16) & 0x1F;
    const vd_reg = (inst >> 6) & 0x1F;
    const func = inst & 0x3F;
    const vs: Lanes = vr[vs_reg];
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

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &mem, &regs, &program_counter_reg, &dma_fifo, &task_locked, &sr, &pc, &stage, &temp_pc, &status_timeout, &status_reads, &vr, &acc_low, &acc_middle, &acc_high, &flag_carry, &flag_not_equal, &flag_clip, &flag_compare, &flag_extension, &div_in, &div_out, &div_double });
}
