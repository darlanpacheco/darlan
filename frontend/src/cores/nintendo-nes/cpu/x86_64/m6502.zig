const machine = @import("../../machine.zig");

pub const IRQ_EXTERNAL: u32 = 1;
pub const IRQ_FRAME: u32 = 2;
pub const IRQ_DMC: u32 = 4;

const C: u8 = 1;
const Z: u8 = 2;
const I: u8 = 4;
const D: u8 = 8;
const B: u8 = 16;
const U: u8 = 32;
const V: u8 = 64;
const N: u8 = 128;

pub var pc: u16 = 0;
pub var a: u8 = 0;
pub var x: u8 = 0;
pub var y: u8 = 0;
pub var s: u8 = 0;
pub var p: u8 = 0;
pub var data_bus: u8 = 0;
pub var count: i64 = 0;
pub var cycles: i64 = 0;
pub var stall: u32 = 0;
pub var irq_lines: u32 = 0;
var polled_i: u8 = I;
var reset_pending = false;
var nmi_pending = false;
var nmi_delayed = false;
var jammed = false;
var extra: u32 = 0;

const table = [256]u8{
    7, 6, 2, 8, 3, 3, 5, 5, 3, 2, 2, 2, 4, 4, 6, 6,
    2, 5, 2, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
    6, 6, 2, 8, 3, 3, 5, 5, 4, 2, 2, 2, 4, 4, 6, 6,
    2, 5, 2, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
    6, 6, 2, 8, 3, 3, 5, 5, 3, 2, 2, 2, 3, 4, 6, 6,
    2, 5, 2, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
    6, 6, 2, 8, 3, 3, 5, 5, 4, 2, 2, 2, 5, 4, 6, 6,
    2, 5, 2, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
    2, 6, 2, 6, 3, 3, 3, 3, 2, 2, 2, 2, 4, 4, 4, 4,
    2, 6, 2, 6, 4, 4, 4, 4, 2, 5, 2, 5, 5, 5, 5, 5,
    2, 6, 2, 6, 3, 3, 3, 3, 2, 2, 2, 2, 4, 4, 4, 4,
    2, 5, 2, 5, 4, 4, 4, 4, 2, 4, 2, 4, 4, 4, 4, 4,
    2, 6, 2, 8, 3, 3, 5, 5, 2, 2, 2, 2, 4, 4, 6, 6,
    2, 5, 2, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
    2, 6, 2, 8, 3, 3, 5, 5, 2, 2, 2, 2, 4, 4, 6, 6,
    2, 5, 2, 8, 4, 4, 6, 6, 2, 4, 2, 7, 4, 4, 7, 7,
};

pub fn power() void {
    a = 0;
    x = 0;
    y = 0;
    s = 0;
    p = 0;
    pc = 0;
    data_bus = 0;
    count = 0;
    cycles = 0;
    stall = 0;
    irq_lines = 0;
    nmi_pending = false;
    nmi_delayed = false;
    jammed = false;
    reset_pending = true;
}

pub fn request_nmi() void {
    nmi_pending = true;
}

pub fn request_nmi_delayed() void {
    nmi_delayed = true;
}

pub fn irq_begin(line: u32) void {
    irq_lines = irq_lines | line;
}

pub fn irq_end(line: u32) void {
    irq_lines = irq_lines & ~line;
}

pub fn read(addr: u16) u8 {
    data_bus = machine.read(addr);
    return data_bus;
}

pub fn write(addr: u16, value: u8) void {
    data_bus = value;
    machine.write(addr, value);
}

fn fetch() u8 {
    const value = read(pc);
    pc = pc +% 1;
    return value;
}

fn fetch_word() u16 {
    const low: u16 = fetch();
    const high: u16 = fetch();
    return low | (high << 8);
}

fn push(value: u8) void {
    write(0x100 | @as(u16, s), value);
    s = s -% 1;
}

fn pop() u8 {
    s = s +% 1;
    return read(0x100 | @as(u16, s));
}

fn read_word(addr: u16) u16 {
    const low: u16 = read(addr);
    const high: u16 = read(addr +% 1);
    return low | (high << 8);
}

fn zero_word(addr: u8) u16 {
    const low: u16 = read(addr);
    const high: u16 = read(addr +% 1);
    return low | (high << 8);
}

fn zp() u16 {
    return fetch();
}

fn zpx() u16 {
    return fetch() +% x;
}

fn zpy() u16 {
    return fetch() +% y;
}

fn absolute() u16 {
    return fetch_word();
}

fn indexed(base: u16, index: u8, reading: bool) u16 {
    const target = base +% index;
    if ((target ^ base) & 0x100 != 0) {
        _ = read(target ^ 0x100);
        if (reading) {
            extra = extra + 1;
        }
    }
    return target;
}

fn absx_r() u16 {
    return indexed(fetch_word(), x, true);
}

fn absy_r() u16 {
    return indexed(fetch_word(), y, true);
}

fn absx_w() u16 {
    return indexed(fetch_word(), x, false);
}

fn absy_w() u16 {
    return indexed(fetch_word(), y, false);
}

fn indx() u16 {
    return zero_word(fetch() +% x);
}

fn indy_r() u16 {
    return indexed(zero_word(fetch()), y, true);
}

fn indy_w() u16 {
    return indexed(zero_word(fetch()), y, false);
}

fn set_zn(value: u8) void {
    p = (p & ~(Z | N)) | (value & N) | (if (value == 0) Z else 0);
}

fn set_flag(flag: u8, on: bool) void {
    p = if (on) p | flag else p & ~flag;
}

fn lda(value: u8) void {
    a = value;
    set_zn(a);
}

fn ldx(value: u8) void {
    x = value;
    set_zn(x);
}

fn ldy(value: u8) void {
    y = value;
    set_zn(y);
}

fn lax(value: u8) void {
    a = value;
    x = value;
    set_zn(a);
}

fn adc(value: u8) void {
    const sum: u32 = @as(u32, a) + value + (p & C);
    const result: u8 = @truncate(sum);
    set_flag(V, ((~(a ^ value)) & (a ^ result) & 0x80) != 0);
    set_flag(C, sum > 0xff);
    a = result;
    set_zn(a);
}

fn sbc(value: u8) void {
    adc(~value);
}

fn compare(register: u8, value: u8) void {
    set_flag(C, register >= value);
    set_zn(register -% value);
}

fn bit_test(value: u8) void {
    p = (p & ~(Z | V | N)) | (value & (V | N)) | (if (a & value == 0) Z else 0);
}

fn asl(value: u8) u8 {
    set_flag(C, value & 0x80 != 0);
    const result = value << 1;
    set_zn(result);
    return result;
}

fn lsr(value: u8) u8 {
    set_flag(C, value & 1 != 0);
    const result = value >> 1;
    set_zn(result);
    return result;
}

fn rol(value: u8) u8 {
    const result = (value << 1) | (p & C);
    set_flag(C, value & 0x80 != 0);
    set_zn(result);
    return result;
}

fn ror(value: u8) u8 {
    const result = (value >> 1) | ((p & C) << 7);
    set_flag(C, value & 1 != 0);
    set_zn(result);
    return result;
}

const Rmw = enum { asl, lsr, rol, ror, inc, dec, slo, rla, sre, rra, dcp, isb };

fn modify(addr: u16, operation: Rmw) void {
    const value = read(addr);
    write(addr, value);
    const result: u8 = switch (operation) {
        .asl, .slo => asl(value),
        .lsr, .sre => lsr(value),
        .rol, .rla => rol(value),
        .ror, .rra => ror(value),
        .inc, .isb => value +% 1,
        .dec, .dcp => value -% 1,
    };
    write(addr, result);
    switch (operation) {
        .inc, .dec => set_zn(result),
        .slo => lda(a | result),
        .rla => lda(a & result),
        .sre => lda(a ^ result),
        .rra => adc(result),
        .dcp => compare(a, result),
        .isb => sbc(result),
        else => {},
    }
}

fn branch(taken: bool) void {
    const offset: i8 = @bitCast(fetch());
    if (!taken) {
        return;
    }
    const target = pc +% @as(u16, @bitCast(@as(i16, offset)));
    extra = extra + 1;
    if ((target ^ pc) & 0x100 != 0) {
        extra = extra + 1;
    }
    pc = target;
}

fn interrupt(vector: u16, software: bool) void {
    push(@truncate(pc >> 8));
    push(@truncate(pc));
    push((p & ~B) | U | (if (software) B else 0));
    p = p | I;
    pc = read_word(vector);
}

fn store_high(base: u16, index: u8, register: u8) void {
    const target = base +% index;
    const value = register & @as(u8, @truncate((base >> 8) +% 1));
    write(target, value);
}

fn charge(amount: u32) void {
    count = count - (@as(i64, amount) * 48);
    cycles = cycles + amount;
    machine.clock(amount);
}

fn service() bool {
    if (reset_pending) {
        reset_pending = false;
        jammed = false;
        s = s -% 3;
        p = p | I;
        pc = read_word(0xfffc);
        polled_i = I;
        return false;
    }
    if (nmi_delayed) {
        nmi_delayed = false;
        nmi_pending = true;
        return false;
    }
    if (nmi_pending) {
        nmi_pending = false;
        interrupt(0xfffa, false);
        polled_i = I;
        return true;
    }
    if (irq_lines != 0 and polled_i == 0) {
        interrupt(0xfffe, false);
        polled_i = I;
        return true;
    }
    return false;
}

pub fn run(amount: i64) void {
    count = count + amount;
    for (0..200000) |_| {
        if (count <= 0) {
            break;
        }
        step();
    }
}

fn step() void {
    if (stall > 0) {
        const taken = stall;
        stall = 0;
        charge(taken);
        return;
    }
    if (service()) {
        charge(7);
        return;
    }
    if (jammed) {
        charge(2);
        return;
    }
    polled_i = p & I;
    const opcode = fetch();
    extra = 0;
    charge(table[opcode]);
    execute(opcode);
    if (extra > 0) {
        charge(extra);
    }
}

fn execute(opcode: u8) void {
    switch (opcode) {
        0x00 => {
            pc = pc +% 1;
            interrupt(0xfffe, true);
        },
        0x01 => lda(a | read(indx())),
        0x03 => modify(indx(), .slo),
        0x04, 0x44, 0x64 => _ = read(zp()),
        0x05 => lda(a | read(zp())),
        0x06 => modify(zp(), .asl),
        0x07 => modify(zp(), .slo),
        0x08 => push(p | U | B),
        0x09 => lda(a | fetch()),
        0x0a => a = asl(a),
        0x0b, 0x2b => {
            lda(a & fetch());
            set_flag(C, a & 0x80 != 0);
        },
        0x0c => _ = read(absolute()),
        0x0d => lda(a | read(absolute())),
        0x0e => modify(absolute(), .asl),
        0x0f => modify(absolute(), .slo),
        0x10 => branch(p & N == 0),
        0x11 => lda(a | read(indy_r())),
        0x13 => modify(indy_w(), .slo),
        0x14, 0x34, 0x54, 0x74, 0xd4, 0xf4 => _ = read(zpx()),
        0x15 => lda(a | read(zpx())),
        0x16 => modify(zpx(), .asl),
        0x17 => modify(zpx(), .slo),
        0x18 => set_flag(C, false),
        0x19 => lda(a | read(absy_r())),
        0x1b => modify(absy_w(), .slo),
        0x1c, 0x3c, 0x5c, 0x7c, 0xdc, 0xfc => _ = read(absx_r()),
        0x1d => lda(a | read(absx_r())),
        0x1e => modify(absx_w(), .asl),
        0x1f => modify(absx_w(), .slo),
        0x20 => {
            const low: u16 = fetch();
            push(@truncate(pc >> 8));
            push(@truncate(pc));
            const high: u16 = read(pc);
            pc = low | (high << 8);
        },
        0x21 => lda(a & read(indx())),
        0x23 => modify(indx(), .rla),
        0x24 => bit_test(read(zp())),
        0x25 => lda(a & read(zp())),
        0x26 => modify(zp(), .rol),
        0x27 => modify(zp(), .rla),
        0x28 => p = pop(),
        0x29 => lda(a & fetch()),
        0x2a => a = rol(a),
        0x2c => bit_test(read(absolute())),
        0x2d => lda(a & read(absolute())),
        0x2e => modify(absolute(), .rol),
        0x2f => modify(absolute(), .rla),
        0x30 => branch(p & N != 0),
        0x31 => lda(a & read(indy_r())),
        0x33 => modify(indy_w(), .rla),
        0x35 => lda(a & read(zpx())),
        0x36 => modify(zpx(), .rol),
        0x37 => modify(zpx(), .rla),
        0x38 => set_flag(C, true),
        0x39 => lda(a & read(absy_r())),
        0x3b => modify(absy_w(), .rla),
        0x3d => lda(a & read(absx_r())),
        0x3e => modify(absx_w(), .rol),
        0x3f => modify(absx_w(), .rla),
        0x40 => {
            p = pop();
            polled_i = p & I;
            const low: u16 = pop();
            const high: u16 = pop();
            pc = low | (high << 8);
        },
        0x41 => lda(a ^ read(indx())),
        0x43 => modify(indx(), .sre),
        0x45 => lda(a ^ read(zp())),
        0x46 => modify(zp(), .lsr),
        0x47 => modify(zp(), .sre),
        0x48 => push(a),
        0x49 => lda(a ^ fetch()),
        0x4a => a = lsr(a),
        0x4b => a = lsr(a & fetch()),
        0x4c => pc = absolute(),
        0x4d => lda(a ^ read(absolute())),
        0x4e => modify(absolute(), .lsr),
        0x4f => modify(absolute(), .sre),
        0x50 => branch(p & V == 0),
        0x51 => lda(a ^ read(indy_r())),
        0x53 => modify(indy_w(), .sre),
        0x55 => lda(a ^ read(zpx())),
        0x56 => modify(zpx(), .lsr),
        0x57 => modify(zpx(), .sre),
        0x58 => set_flag(I, false),
        0x59 => lda(a ^ read(absy_r())),
        0x5b => modify(absy_w(), .sre),
        0x5d => lda(a ^ read(absx_r())),
        0x5e => modify(absx_w(), .lsr),
        0x5f => modify(absx_w(), .sre),
        0x60 => {
            const low: u16 = pop();
            const high: u16 = pop();
            pc = (low | (high << 8)) +% 1;
        },
        0x61 => adc(read(indx())),
        0x63 => modify(indx(), .rra),
        0x65 => adc(read(zp())),
        0x66 => modify(zp(), .ror),
        0x67 => modify(zp(), .rra),
        0x68 => lda(pop()),
        0x69 => adc(fetch()),
        0x6a => a = ror(a),
        0x6b => {
            const value = a & fetch();
            a = (value >> 1) | ((p & C) << 7);
            set_zn(a);
            set_flag(C, a & 0x40 != 0);
            set_flag(V, ((a >> 6) ^ (a >> 5)) & 1 != 0);
        },
        0x6c => {
            const pointer = absolute();
            const low: u16 = read(pointer);
            const high: u16 = read((pointer & 0xff00) | ((pointer +% 1) & 0xff));
            pc = low | (high << 8);
        },
        0x6d => adc(read(absolute())),
        0x6e => modify(absolute(), .ror),
        0x6f => modify(absolute(), .rra),
        0x70 => branch(p & V != 0),
        0x71 => adc(read(indy_r())),
        0x73 => modify(indy_w(), .rra),
        0x75 => adc(read(zpx())),
        0x76 => modify(zpx(), .ror),
        0x77 => modify(zpx(), .rra),
        0x78 => set_flag(I, true),
        0x79 => adc(read(absy_r())),
        0x7b => modify(absy_w(), .rra),
        0x7d => adc(read(absx_r())),
        0x7e => modify(absx_w(), .ror),
        0x7f => modify(absx_w(), .rra),
        0x80, 0x82, 0x89, 0xc2, 0xe2 => _ = fetch(),
        0x81 => write(indx(), a),
        0x83 => write(indx(), a & x),
        0x84 => write(zp(), y),
        0x85 => write(zp(), a),
        0x86 => write(zp(), x),
        0x87 => write(zp(), a & x),
        0x88 => ldy(y -% 1),
        0x8a => lda(x),
        0x8b => lda((a | 0xee) & x & fetch()),
        0x8c => write(absolute(), y),
        0x8d => write(absolute(), a),
        0x8e => write(absolute(), x),
        0x8f => write(absolute(), a & x),
        0x90 => branch(p & C == 0),
        0x91 => write(indy_w(), a),
        0x93 => store_high(zero_word(fetch()), y, a & x),
        0x94 => write(zpx(), y),
        0x95 => write(zpx(), a),
        0x96 => write(zpy(), x),
        0x97 => write(zpy(), a & x),
        0x98 => lda(y),
        0x99 => write(absy_w(), a),
        0x9a => s = x,
        0x9b => {
            s = a & x;
            store_high(fetch_word(), y, s);
        },
        0x9c => store_high(fetch_word(), x, y),
        0x9d => write(absx_w(), a),
        0x9e => store_high(fetch_word(), y, x),
        0x9f => store_high(fetch_word(), y, a & x),
        0xa0 => ldy(fetch()),
        0xa1 => lda(read(indx())),
        0xa2 => ldx(fetch()),
        0xa3 => lax(read(indx())),
        0xa4 => ldy(read(zp())),
        0xa5 => lda(read(zp())),
        0xa6 => ldx(read(zp())),
        0xa7 => lax(read(zp())),
        0xa8 => ldy(a),
        0xa9 => lda(fetch()),
        0xaa => ldx(a),
        0xab => lax((a | 0xee) & fetch()),
        0xac => ldy(read(absolute())),
        0xad => lda(read(absolute())),
        0xae => ldx(read(absolute())),
        0xaf => lax(read(absolute())),
        0xb0 => branch(p & C != 0),
        0xb1 => lda(read(indy_r())),
        0xb3 => lax(read(indy_r())),
        0xb4 => ldy(read(zpx())),
        0xb5 => lda(read(zpx())),
        0xb6 => ldx(read(zpy())),
        0xb7 => lax(read(zpy())),
        0xb8 => set_flag(V, false),
        0xb9 => lda(read(absy_r())),
        0xba => ldx(s),
        0xbb => {
            s = s & read(absy_r());
            a = s;
            ldx(s);
        },
        0xbc => ldy(read(absx_r())),
        0xbd => lda(read(absx_r())),
        0xbe => ldx(read(absy_r())),
        0xbf => lax(read(absy_r())),
        0xc0 => compare(y, fetch()),
        0xc1 => compare(a, read(indx())),
        0xc3 => modify(indx(), .dcp),
        0xc4 => compare(y, read(zp())),
        0xc5 => compare(a, read(zp())),
        0xc6 => modify(zp(), .dec),
        0xc7 => modify(zp(), .dcp),
        0xc8 => ldy(y +% 1),
        0xc9 => compare(a, fetch()),
        0xca => ldx(x -% 1),
        0xcb => {
            const value = a & x;
            const operand = fetch();
            set_flag(C, value >= operand);
            ldx(value -% operand);
        },
        0xcc => compare(y, read(absolute())),
        0xcd => compare(a, read(absolute())),
        0xce => modify(absolute(), .dec),
        0xcf => modify(absolute(), .dcp),
        0xd0 => branch(p & Z == 0),
        0xd1 => compare(a, read(indy_r())),
        0xd3 => modify(indy_w(), .dcp),
        0xd5 => compare(a, read(zpx())),
        0xd6 => modify(zpx(), .dec),
        0xd7 => modify(zpx(), .dcp),
        0xd8 => set_flag(D, false),
        0xd9 => compare(a, read(absy_r())),
        0xdb => modify(absy_w(), .dcp),
        0xdd => compare(a, read(absx_r())),
        0xde => modify(absx_w(), .dec),
        0xdf => modify(absx_w(), .dcp),
        0xe0 => compare(x, fetch()),
        0xe1 => sbc(read(indx())),
        0xe3 => modify(indx(), .isb),
        0xe4 => compare(x, read(zp())),
        0xe5 => sbc(read(zp())),
        0xe6 => modify(zp(), .inc),
        0xe7 => modify(zp(), .isb),
        0xe8 => ldx(x +% 1),
        0xe9, 0xeb => sbc(fetch()),
        0xec => compare(x, read(absolute())),
        0xed => sbc(read(absolute())),
        0xee => modify(absolute(), .inc),
        0xef => modify(absolute(), .isb),
        0xf0 => branch(p & Z != 0),
        0xf1 => sbc(read(indy_r())),
        0xf3 => modify(indy_w(), .isb),
        0xf5 => sbc(read(zpx())),
        0xf6 => modify(zpx(), .inc),
        0xf7 => modify(zpx(), .isb),
        0xf8 => set_flag(D, true),
        0xf9 => sbc(read(absy_r())),
        0xfb => modify(absy_w(), .isb),
        0xfd => sbc(read(absx_r())),
        0xfe => modify(absx_w(), .inc),
        0xff => modify(absx_w(), .isb),
        0x02, 0x12, 0x22, 0x32, 0x42, 0x52, 0x62, 0x72, 0x92, 0xb2, 0xd2, 0xf2 => jammed = true,
        0x1a, 0x3a, 0x5a, 0x7a, 0xda, 0xea, 0xfa => {},
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &pc,
        &a,
        &x,
        &y,
        &s,
        &p,
        &data_bus,
        &count,
        &cycles,
        &stall,
        &irq_lines,
        &polled_i,
        &reset_pending,
        &nmi_pending,
        &nmi_delayed,
        &jammed,
        &extra,
    });
}
