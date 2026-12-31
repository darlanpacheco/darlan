const std = @import("std");
const cycle_tables = @import("z80_cycles.zig");

pub const Bus = struct {
    read: *const fn (u32) u32,
    write: *const fn (u32, u32) void,
    fetch: *const fn (u32) u32,
    read_port: *const fn (u32) u32,
    write_port: *const fn (u32, u32) void,
    acknowledge: *const fn () u32,
};

const CF: u32 = 0x01;
const NF: u32 = 0x02;
const PF: u32 = 0x04;
const XF: u32 = 0x08;
const HF: u32 = 0x10;
const YF: u32 = 0x20;
const ZF: u32 = 0x40;
const SF: u32 = 0x80;

const REG_B: usize = 0;
const REG_C: usize = 1;
const REG_D: usize = 2;
const REG_E: usize = 3;
const REG_H: usize = 4;
const REG_L: usize = 5;
const REG_A: usize = 7;

pub const Cpu = struct {
    regs: [8]u8 = @splat(0),
    shadow: [8]u8 = @splat(0),
    f: u32 = 0,
    f2: u32 = 0,
    ix: u32 = 0xFFFF,
    iy: u32 = 0xFFFF,
    sp: u32 = 0,
    pc: u32 = 0,
    wz: u32 = 0,
    i: u32 = 0,
    r: u32 = 0,
    r2: u32 = 0,
    iff1: bool = false,
    iff2: bool = false,
    im: u32 = 0,
    halt: bool = false,
    after_ei: bool = false,
    after_retn: bool = false,
    nmi_pending: bool = false,
    nmi_line: bool = false,
    irq_line: bool = false,
    arguments_from_read: bool = false,
    cycles: i32 = 0,
    total: i64 = 0,
    bus: Bus,
};

pub fn init(bus: Bus) Cpu {
    return .{ .bus = bus };
}

pub fn reset(cpu: *Cpu) void {
    cpu.regs = @splat(0);
    cpu.shadow = @splat(0);
    cpu.f = 0;
    cpu.f2 = 0;
    cpu.ix = 0xFFFF;
    cpu.iy = 0xFFFF;
    cpu.sp = 0;
    cpu.pc = 0;
    cpu.wz = 0;
    cpu.i = 0;
    cpu.r = 0;
    cpu.r2 = 0;
    cpu.iff1 = false;
    cpu.iff2 = false;
    cpu.im = 0;
    cpu.halt = false;
    cpu.after_ei = false;
    cpu.after_retn = false;
    cpu.nmi_pending = false;
    cpu.nmi_line = false;
    cpu.irq_line = false;
}

pub fn set_irq(cpu: *Cpu, asserted: bool) void {
    cpu.irq_line = asserted;
}

pub fn set_nmi(cpu: *Cpu, asserted: bool) void {
    if (!cpu.nmi_line and asserted) {
        cpu.nmi_pending = true;
    }
    cpu.nmi_line = asserted;
}

fn consume(cpu: *Cpu, count: i32) void {
    cpu.cycles = cpu.cycles - count;
    cpu.total = cpu.total + @as(i64, count);
}

fn rb(cpu: *Cpu, address: u32) u32 {
    return cpu.bus.read(address & 0xFFFF) & 0xFF;
}

fn wb(cpu: *Cpu, address: u32, value: u32) void {
    cpu.bus.write(address & 0xFFFF, value & 0xFF);
}

fn rw(cpu: *Cpu, address: u32) u32 {
    return rb(cpu, address) | (rb(cpu, address + 1) << 8);
}

fn ww(cpu: *Cpu, address: u32, value: u32) void {
    wb(cpu, address, value & 0xFF);
    wb(cpu, address + 1, value >> 8);
}

fn arg8(cpu: *Cpu) u32 {
    var value: u32 = 0;
    if (cpu.arguments_from_read) {
        value = cpu.bus.read(cpu.pc & 0xFFFF) & 0xFF;
    } else {
        value = cpu.bus.fetch(cpu.pc & 0xFFFF) & 0xFF;
    }
    cpu.pc = (cpu.pc + 1) & 0xFFFF;
    return value;
}

fn opcode8(cpu: *Cpu) u32 {
    const value = cpu.bus.fetch(cpu.pc & 0xFFFF) & 0xFF;
    cpu.pc = (cpu.pc + 1) & 0xFFFF;
    return value;
}

fn arg16(cpu: *Cpu) u32 {
    const low = arg8(cpu);
    return low | (arg8(cpu) << 8);
}

fn push(cpu: *Cpu, value: u32) void {
    cpu.sp = (cpu.sp -% 2) & 0xFFFF;
    ww(cpu, cpu.sp, value);
}

fn pop(cpu: *Cpu) u32 {
    const value = rw(cpu, cpu.sp);
    cpu.sp = (cpu.sp + 2) & 0xFFFF;
    return value;
}

fn signed8(value: u32) u32 {
    return @bitCast(@as(i32, @as(i8, @truncate(@as(i32, @bitCast(value))))));
}

fn pair(cpu: *const Cpu, high: usize) u32 {
    return (@as(u32, cpu.regs[high]) << 8) | cpu.regs[high + 1];
}

fn set_pair(cpu: *Cpu, high: usize, value: u32) void {
    cpu.regs[high] = @intCast((value >> 8) & 0xFF);
    cpu.regs[high + 1] = @intCast(value & 0xFF);
}

fn af(cpu: *const Cpu) u32 {
    return (@as(u32, cpu.regs[REG_A]) << 8) | cpu.f;
}

fn set_af(cpu: *Cpu, value: u32) void {
    cpu.regs[REG_A] = @intCast((value >> 8) & 0xFF);
    cpu.f = value & 0xFF;
}

fn index_value(cpu: *const Cpu, index: u32) u32 {
    return switch (index) {
        1 => cpu.ix,
        2 => cpu.iy,
        else => pair(cpu, REG_H),
    };
}

fn set_index_value(cpu: *Cpu, index: u32, value: u32) void {
    switch (index) {
        1 => cpu.ix = value & 0xFFFF,
        2 => cpu.iy = value & 0xFFFF,
        else => set_pair(cpu, REG_H, value),
    }
}

fn get_register(cpu: *const Cpu, code: u32, index: u32) u32 {
    if (index != 0 and code == 4) {
        return (index_value(cpu, index) >> 8) & 0xFF;
    }
    if (index != 0 and code == 5) {
        return index_value(cpu, index) & 0xFF;
    }
    return cpu.regs[code];
}

fn set_register(cpu: *Cpu, code: u32, index: u32, value: u32) void {
    if (index != 0 and code == 4) {
        set_index_value(cpu, index, (index_value(cpu, index) & 0x00FF) | ((value & 0xFF) << 8));
        return;
    }
    if (index != 0 and code == 5) {
        set_index_value(cpu, index, (index_value(cpu, index) & 0xFF00) | (value & 0xFF));
        return;
    }
    cpu.regs[code] = @intCast(value & 0xFF);
}

fn get_pair(cpu: *const Cpu, code: u32, index: u32) u32 {
    return switch (code) {
        0 => pair(cpu, REG_B),
        1 => pair(cpu, REG_D),
        2 => index_value(cpu, index),
        else => cpu.sp,
    };
}

fn set_pair_code(cpu: *Cpu, code: u32, index: u32, value: u32) void {
    switch (code) {
        0 => set_pair(cpu, REG_B, value),
        1 => set_pair(cpu, REG_D, value),
        2 => set_index_value(cpu, index, value),
        else => cpu.sp = value & 0xFFFF,
    }
}

fn parity(value: u32) u32 {
    var bits: u32 = value & 0xFF;
    bits = bits ^ (bits >> 4);
    bits = bits ^ (bits >> 2);
    bits = bits ^ (bits >> 1);
    if ((bits & 1) == 0) {
        return PF;
    }
    return 0;
}

fn sz(value: u32) u32 {
    const masked = value & 0xFF;
    var flags = masked & (SF | YF | XF);
    if (masked == 0) {
        flags = flags | ZF;
    }
    return flags;
}

fn szp(value: u32) u32 {
    return sz(value) | parity(value);
}

fn condition(cpu: *const Cpu, code: u32) bool {
    return switch (code) {
        0 => (cpu.f & ZF) == 0,
        1 => (cpu.f & ZF) != 0,
        2 => (cpu.f & CF) == 0,
        3 => (cpu.f & CF) != 0,
        4 => (cpu.f & PF) == 0,
        5 => (cpu.f & PF) != 0,
        6 => (cpu.f & SF) == 0,
        else => (cpu.f & SF) != 0,
    };
}

fn alu(cpu: *Cpu, operation: u32, value: u32) void {
    const a: u32 = cpu.regs[REG_A];
    switch (operation) {
        0, 1 => {
            var carry: u32 = 0;
            if (operation == 1 and (cpu.f & CF) != 0) {
                carry = 1;
            }
            const sum = a + value + carry;
            const result = sum & 0xFF;
            var flags = sz(result);
            flags = flags | ((sum >> 8) & CF);
            flags = flags | ((a ^ value ^ result) & HF);
            flags = flags | ((((a ^ result) & (value ^ result)) & 0x80) >> 5);
            cpu.f = flags;
            cpu.regs[REG_A] = @intCast(result);
        },
        2, 3, 7 => {
            var carry: u32 = 0;
            if (operation == 3 and (cpu.f & CF) != 0) {
                carry = 1;
            }
            const difference: u32 = a -% value -% carry;
            const result = difference & 0xFF;
            var flags = sz(result) | NF;
            if (a < value + carry) {
                flags = flags | CF;
            }
            flags = flags | ((a ^ value ^ result) & HF);
            flags = flags | ((((a ^ value) & (a ^ result)) & 0x80) >> 5);
            if (operation == 7) {
                flags = (flags & ~(YF | XF)) | (value & (YF | XF));
            } else {
                cpu.regs[REG_A] = @intCast(result);
            }
            cpu.f = flags;
        },
        4 => {
            const result = a & value;
            cpu.f = szp(result) | HF;
            cpu.regs[REG_A] = @intCast(result);
        },
        5 => {
            const result = a ^ value;
            cpu.f = szp(result);
            cpu.regs[REG_A] = @intCast(result);
        },
        else => {
            const result = a | value;
            cpu.f = szp(result);
            cpu.regs[REG_A] = @intCast(result);
        },
    }
}

fn inc8(cpu: *Cpu, value: u32) u32 {
    const result = (value + 1) & 0xFF;
    var flags = (cpu.f & CF) | sz(result);
    if ((result & 0x0F) == 0) {
        flags = flags | HF;
    }
    if (result == 0x80) {
        flags = flags | PF;
    }
    cpu.f = flags;
    return result;
}

fn dec8(cpu: *Cpu, value: u32) u32 {
    const result = (value -% 1) & 0xFF;
    var flags = (cpu.f & CF) | NF | sz(result);
    if ((result & 0x0F) == 0x0F) {
        flags = flags | HF;
    }
    if (result == 0x7F) {
        flags = flags | PF;
    }
    cpu.f = flags;
    return result;
}

fn add16(cpu: *Cpu, left: u32, right: u32) u32 {
    const sum = left + right;
    cpu.wz = (left + 1) & 0xFFFF;
    cpu.f = (cpu.f & (SF | ZF | PF)) | (((left ^ sum ^ right) >> 8) & HF) | ((sum >> 16) & CF) | ((sum >> 8) & (YF | XF));
    return sum & 0xFFFF;
}

fn adc16(cpu: *Cpu, right: u32) void {
    const left = pair(cpu, REG_H);
    var carry: u32 = 0;
    if ((cpu.f & CF) != 0) {
        carry = 1;
    }
    const sum = left + right + carry;
    const result = sum & 0xFFFF;
    cpu.wz = (left + 1) & 0xFFFF;
    var flags = (((left ^ sum ^ right) >> 8) & HF) | ((sum >> 16) & CF) | ((sum >> 8) & (SF | YF | XF));
    if (result == 0) {
        flags = flags | ZF;
    }
    flags = flags | ((((right ^ left ^ 0x8000) & (right ^ sum)) & 0x8000) >> 13);
    cpu.f = flags;
    set_pair(cpu, REG_H, result);
}

fn sbc16(cpu: *Cpu, right: u32) void {
    const left = pair(cpu, REG_H);
    var carry: u32 = 0;
    if ((cpu.f & CF) != 0) {
        carry = 1;
    }
    const difference: u32 = left -% right -% carry;
    const result = difference & 0xFFFF;
    cpu.wz = (left + 1) & 0xFFFF;
    var flags = (((left ^ difference ^ right) >> 8) & HF) | NF | ((difference >> 16) & CF) | ((difference >> 8) & (SF | YF | XF));
    if (result == 0) {
        flags = flags | ZF;
    }
    flags = flags | ((((right ^ left) & (left ^ difference)) & 0x8000) >> 13);
    cpu.f = flags;
    set_pair(cpu, REG_H, result);
}

fn daa(cpu: *Cpu) void {
    const a: u32 = cpu.regs[REG_A];
    var result: u32 = a;
    if ((cpu.f & NF) != 0) {
        if ((cpu.f & HF) != 0 or (a & 0x0F) > 9) {
            result = result -% 6;
        }
        if ((cpu.f & CF) != 0 or a > 0x99) {
            result = result -% 0x60;
        }
    } else {
        if ((cpu.f & HF) != 0 or (a & 0x0F) > 9) {
            result = result + 6;
        }
        if ((cpu.f & CF) != 0 or a > 0x99) {
            result = result + 0x60;
        }
    }
    var flags = cpu.f & (CF | NF);
    if (a > 0x99) {
        flags = flags | CF;
    }
    flags = flags | ((a ^ result) & HF) | szp(result);
    cpu.f = flags;
    cpu.regs[REG_A] = @intCast(result & 0xFF);
}

fn rotate(cpu: *Cpu, kind: u32, value: u32) u32 {
    var result: u32 = 0;
    var carry: u32 = 0;
    switch (kind) {
        0 => {
            carry = (value >> 7) & 1;
            result = ((value << 1) | carry) & 0xFF;
        },
        1 => {
            carry = value & 1;
            result = ((value >> 1) | (carry << 7)) & 0xFF;
        },
        2 => {
            carry = (value >> 7) & 1;
            result = ((value << 1) | (cpu.f & CF)) & 0xFF;
        },
        3 => {
            carry = value & 1;
            result = ((value >> 1) | ((cpu.f & CF) << 7)) & 0xFF;
        },
        4 => {
            carry = (value >> 7) & 1;
            result = (value << 1) & 0xFF;
        },
        5 => {
            carry = value & 1;
            result = ((value >> 1) | (value & 0x80)) & 0xFF;
        },
        6 => {
            carry = (value >> 7) & 1;
            result = ((value << 1) | 1) & 0xFF;
        },
        else => {
            carry = value & 1;
            result = (value >> 1) & 0xFF;
        },
    }
    cpu.f = szp(result) | carry;
    return result;
}

fn bit_flags(cpu: *Cpu, bit: u32, value: u32, source: u32) void {
    const mask = @as(u32, 1) << @as(u5, @intCast(bit));
    var flags = (cpu.f & CF) | HF | (source & (YF | XF));
    if ((value & mask) == 0) {
        flags = flags | ZF | PF;
    } else if (bit == 7) {
        flags = flags | SF;
    }
    cpu.f = flags;
}

fn extra(cpu: *Cpu, opcode: u32) void {
    consume(cpu, cycle_tables.cycles_ex[opcode]);
}

fn jump_relative(cpu: *Cpu, opcode: u32, taken: bool) void {
    const offset = arg8(cpu);
    if (taken) {
        cpu.pc = (cpu.pc +% signed8(offset)) & 0xFFFF;
        cpu.wz = cpu.pc;
        extra(cpu, opcode);
    }
}

fn io_read(cpu: *Cpu, address: u32) u32 {
    return cpu.bus.read_port(address & 0xFFFF) & 0xFF;
}

fn io_write(cpu: *Cpu, address: u32, value: u32) void {
    cpu.bus.write_port(address & 0xFFFF, value & 0xFF);
}

fn operand_address(cpu: *Cpu, index: u32) u32 {
    if (index == 0) {
        return pair(cpu, REG_H);
    }
    const address = (index_value(cpu, index) +% signed8(arg8(cpu))) & 0xFFFF;
    cpu.wz = address;
    return address;
}

fn cb_operation(cpu: *Cpu, opcode: u32, address: u32, use_address: bool, write_back: bool, index: u32) void {
    const group = opcode >> 6;
    const y = (opcode >> 3) & 7;
    const z = opcode & 7;
    var value: u32 = 0;
    if (use_address) {
        value = rb(cpu, address);
    } else {
        value = cpu.regs[z];
    }
    if (group == 1) {
        if (use_address) {
            if (index != 0) {
                bit_flags(cpu, y, value, address >> 8);
            } else {
                bit_flags(cpu, y, value, cpu.wz >> 8);
            }
        } else {
            bit_flags(cpu, y, value, value);
        }
        return;
    }
    var result: u32 = value;
    if (group == 0) {
        result = rotate(cpu, y, value);
    } else if (group == 2) {
        result = value & ~(@as(u32, 1) << @as(u5, @intCast(y)));
    } else {
        result = value | (@as(u32, 1) << @as(u5, @intCast(y)));
    }
    if (use_address) {
        wb(cpu, address, result);
        if (write_back) {
            cpu.regs[z] = @intCast(result);
        }
    } else {
        cpu.regs[z] = @intCast(result);
    }
}

fn block_flags_repeat(cpu: *Cpu, opcode: u32) void {
    cpu.pc = (cpu.pc -% 2) & 0xFFFF;
    if ((opcode & 2) == 0) {
        cpu.wz = (cpu.pc + 1) & 0xFFFF;
    }
    extra(cpu, opcode);
}

fn block_operation(cpu: *Cpu, opcode: u32) void {
    const y = (opcode >> 3) & 7;
    const kind = opcode & 3;
    const decrement = (y & 1) != 0;
    const repeat = y >= 6;
    var hl = pair(cpu, REG_H);
    switch (kind) {
        0 => {
            const value = rb(cpu, hl);
            wb(cpu, pair(cpu, REG_D), value);
            var flags = cpu.f & (SF | ZF | CF);
            const sum = cpu.regs[REG_A] + value;
            if ((sum & 2) != 0) {
                flags = flags | YF;
            }
            if ((sum & 8) != 0) {
                flags = flags | XF;
            }
            if (decrement) {
                hl = (hl -% 1) & 0xFFFF;
                set_pair(cpu, REG_D, (pair(cpu, REG_D) -% 1) & 0xFFFF);
            } else {
                hl = (hl + 1) & 0xFFFF;
                set_pair(cpu, REG_D, (pair(cpu, REG_D) + 1) & 0xFFFF);
            }
            set_pair(cpu, REG_H, hl);
            const count = (pair(cpu, REG_B) -% 1) & 0xFFFF;
            set_pair(cpu, REG_B, count);
            if (count != 0) {
                flags = flags | PF;
            }
            cpu.f = flags;
            if (repeat and count != 0) {
                block_flags_repeat(cpu, opcode);
            }
        },
        1 => {
            const value = rb(cpu, hl);
            const a: u32 = cpu.regs[REG_A];
            var result: u32 = (a -% value) & 0xFF;
            if (decrement) {
                cpu.wz = (cpu.wz -% 1) & 0xFFFF;
                hl = (hl -% 1) & 0xFFFF;
            } else {
                cpu.wz = (cpu.wz + 1) & 0xFFFF;
                hl = (hl + 1) & 0xFFFF;
            }
            set_pair(cpu, REG_H, hl);
            const count = (pair(cpu, REG_B) -% 1) & 0xFFFF;
            set_pair(cpu, REG_B, count);
            var flags = (cpu.f & CF) | (sz(result) & ~(YF | XF)) | ((a ^ value ^ result) & HF) | NF;
            if ((flags & HF) != 0) {
                result = (result -% 1) & 0xFF;
            }
            if ((result & 2) != 0) {
                flags = flags | YF;
            }
            if ((result & 8) != 0) {
                flags = flags | XF;
            }
            if (count != 0) {
                flags = flags | PF;
            }
            cpu.f = flags;
            if (repeat and count != 0 and (flags & ZF) == 0) {
                block_flags_repeat(cpu, opcode);
            }
        },
        2 => {
            const port = pair(cpu, REG_B);
            const value = io_read(cpu, port);
            if (decrement) {
                cpu.wz = (port -% 1) & 0xFFFF;
            } else {
                cpu.wz = (port + 1) & 0xFFFF;
            }
            cpu.regs[REG_B] = cpu.regs[REG_B] -% 1;
            wb(cpu, hl, value);
            var adjusted: u32 = 0;
            if (decrement) {
                hl = (hl -% 1) & 0xFFFF;
                adjusted = ((@as(u32, cpu.regs[REG_C]) -% 1) & 0xFF) + value;
            } else {
                hl = (hl + 1) & 0xFFFF;
                adjusted = ((@as(u32, cpu.regs[REG_C]) + 1) & 0xFF) + value;
            }
            set_pair(cpu, REG_H, hl);
            var flags = sz(cpu.regs[REG_B]);
            if ((value & SF) != 0) {
                flags = flags | NF;
            }
            if ((adjusted & 0x100) != 0) {
                flags = flags | HF | CF;
            }
            flags = flags | (szp((adjusted & 7) ^ cpu.regs[REG_B]) & PF);
            cpu.f = flags;
            if (repeat and cpu.regs[REG_B] != 0) {
                block_flags_repeat(cpu, opcode);
            }
        },
        else => {
            const value = rb(cpu, hl);
            cpu.regs[REG_B] = cpu.regs[REG_B] -% 1;
            const port = pair(cpu, REG_B);
            if (decrement) {
                cpu.wz = (port -% 1) & 0xFFFF;
            } else {
                cpu.wz = (port + 1) & 0xFFFF;
            }
            io_write(cpu, port, value);
            if (decrement) {
                hl = (hl -% 1) & 0xFFFF;
            } else {
                hl = (hl + 1) & 0xFFFF;
            }
            set_pair(cpu, REG_H, hl);
            const adjusted = (hl & 0xFF) + value;
            var flags = sz(cpu.regs[REG_B]);
            if ((value & SF) != 0) {
                flags = flags | NF;
            }
            if ((adjusted & 0x100) != 0) {
                flags = flags | HF | CF;
            }
            flags = flags | (szp((adjusted & 7) ^ cpu.regs[REG_B]) & PF);
            cpu.f = flags;
            if (repeat and cpu.regs[REG_B] != 0) {
                block_flags_repeat(cpu, opcode);
            }
        },
    }
}

fn execute_ed(cpu: *Cpu) void {
    cpu.r = (cpu.r & 0x80) | ((cpu.r + 1) & 0x7F);
    const opcode = opcode8(cpu);
    consume(cpu, cycle_tables.cycles_ed[opcode]);
    const x = opcode >> 6;
    const y = (opcode >> 3) & 7;
    const z = opcode & 7;
    const p = y >> 1;
    if (x == 2) {
        if (z <= 3 and y >= 4) {
            block_operation(cpu, opcode);
        }
        return;
    }
    if (x != 1) {
        return;
    }
    switch (z) {
        0 => {
            const port = pair(cpu, REG_B);
            const value = io_read(cpu, port);
            cpu.f = (cpu.f & CF) | szp(value);
            if (y != 6) {
                cpu.regs[y] = @intCast(value);
            }
            cpu.wz = (pair(cpu, REG_B) + 1) & 0xFFFF;
        },
        1 => {
            const port = pair(cpu, REG_B);
            var value: u32 = 0;
            if (y != 6) {
                value = cpu.regs[y];
            }
            io_write(cpu, port, value);
            cpu.wz = (port + 1) & 0xFFFF;
        },
        2 => {
            const right = get_pair(cpu, p, 0);
            if ((y & 1) == 0) {
                sbc16(cpu, right);
            } else {
                adc16(cpu, right);
            }
        },
        3 => {
            const address = arg16(cpu);
            cpu.wz = (address + 1) & 0xFFFF;
            if ((y & 1) == 0) {
                ww(cpu, address, get_pair(cpu, p, 0));
            } else {
                set_pair_code(cpu, p, 0, rw(cpu, address));
            }
        },
        4 => {
            const value: u32 = cpu.regs[REG_A];
            cpu.regs[REG_A] = 0;
            alu(cpu, 2, value);
        },
        5 => {
            cpu.pc = pop(cpu);
            cpu.wz = cpu.pc;
            if ((y & 1) == 0) {
                cpu.after_retn = true;
            } else {
                cpu.iff1 = cpu.iff2;
            }
        },
        6 => {
            const modes = [8]u32{ 0, 0, 1, 2, 0, 0, 1, 2 };
            cpu.im = modes[y];
        },
        else => {
            switch (y) {
                0 => cpu.i = cpu.regs[REG_A],
                1 => {
                    cpu.r = cpu.regs[REG_A];
                    cpu.r2 = cpu.regs[REG_A] & 0x80;
                },
                2, 3 => {
                    var value: u32 = cpu.i;
                    if (y == 3) {
                        value = (cpu.r & 0x7F) | cpu.r2;
                    }
                    cpu.regs[REG_A] = @intCast(value);
                    var flags = (cpu.f & CF) | sz(value);
                    if (cpu.iff2) {
                        flags = flags | PF;
                    }
                    cpu.f = flags;
                },
                4 => {
                    const hl = pair(cpu, REG_H);
                    const value = rb(cpu, hl);
                    cpu.wz = (hl + 1) & 0xFFFF;
                    wb(cpu, hl, (value >> 4) | ((@as(u32, cpu.regs[REG_A]) << 4) & 0xF0));
                    cpu.regs[REG_A] = @intCast((cpu.regs[REG_A] & 0xF0) | (value & 0x0F));
                    cpu.f = (cpu.f & CF) | szp(cpu.regs[REG_A]);
                },
                5 => {
                    const hl = pair(cpu, REG_H);
                    const value = rb(cpu, hl);
                    cpu.wz = (hl + 1) & 0xFFFF;
                    wb(cpu, hl, ((value << 4) | (cpu.regs[REG_A] & 0x0F)) & 0xFF);
                    cpu.regs[REG_A] = @intCast((cpu.regs[REG_A] & 0xF0) | (value >> 4));
                    cpu.f = (cpu.f & CF) | szp(cpu.regs[REG_A]);
                },
                else => {},
            }
        },
    }
}

fn execute_cb(cpu: *Cpu) void {
    cpu.r = (cpu.r & 0x80) | ((cpu.r + 1) & 0x7F);
    const opcode = opcode8(cpu);
    consume(cpu, cycle_tables.cycles_cb[opcode]);
    if ((opcode & 7) == 6) {
        cb_operation(cpu, opcode, pair(cpu, REG_H), true, false, 0);
    } else {
        cb_operation(cpu, opcode, 0, false, false, 0);
    }
}

fn execute_indexed_cb(cpu: *Cpu, index: u32) void {
    const address = (index_value(cpu, index) +% signed8(arg8(cpu))) & 0xFFFF;
    cpu.wz = address;
    const opcode = arg8(cpu);
    consume(cpu, cycle_tables.cycles_xycb[opcode]);
    cb_operation(cpu, opcode, address, true, (opcode & 7) != 6 and (opcode >> 6) != 1, index);
}

fn execute(cpu: *Cpu, index: u32) void {
    var opcode: u32 = 0;
    opcode = opcode8(cpu);
    if (index == 0) {
        consume(cpu, cycle_tables.cycles_op[opcode]);
    } else {
        consume(cpu, cycle_tables.cycles_xy[opcode]);
    }
    const x = opcode >> 6;
    const y = (opcode >> 3) & 7;
    const z = opcode & 7;
    const p = y >> 1;
    const q = y & 1;
    switch (x) {
        0 => switch (z) {
            0 => switch (y) {
                0 => {},
                1 => {
                    const swap_a = cpu.regs[REG_A];
                    cpu.regs[REG_A] = cpu.shadow[REG_A];
                    cpu.shadow[REG_A] = swap_a;
                    const swap_f = cpu.f;
                    cpu.f = cpu.f2;
                    cpu.f2 = swap_f;
                },
                2 => {
                    cpu.regs[REG_B] = cpu.regs[REG_B] -% 1;
                    jump_relative(cpu, opcode, cpu.regs[REG_B] != 0);
                },
                3 => jump_relative(cpu, opcode, true),
                else => jump_relative(cpu, opcode, condition(cpu, y - 4)),
            },
            1 => {
                if (q == 0) {
                    set_pair_code(cpu, p, index, arg16(cpu));
                } else {
                    const result = add16(cpu, index_value(cpu, index), get_pair(cpu, p, index));
                    set_index_value(cpu, index, result);
                }
            },
            2 => switch (y) {
                0 => {
                    const address = pair(cpu, REG_B);
                    wb(cpu, address, cpu.regs[REG_A]);
                    cpu.wz = ((address + 1) & 0xFF) | (@as(u32, cpu.regs[REG_A]) << 8);
                },
                1 => {
                    const address = pair(cpu, REG_B);
                    cpu.regs[REG_A] = @intCast(rb(cpu, address));
                    cpu.wz = (address + 1) & 0xFFFF;
                },
                2 => {
                    const address = pair(cpu, REG_D);
                    wb(cpu, address, cpu.regs[REG_A]);
                    cpu.wz = ((address + 1) & 0xFF) | (@as(u32, cpu.regs[REG_A]) << 8);
                },
                3 => {
                    const address = pair(cpu, REG_D);
                    cpu.regs[REG_A] = @intCast(rb(cpu, address));
                    cpu.wz = (address + 1) & 0xFFFF;
                },
                4 => {
                    const address = arg16(cpu);
                    ww(cpu, address, index_value(cpu, index));
                    cpu.wz = (address + 1) & 0xFFFF;
                },
                5 => {
                    const address = arg16(cpu);
                    set_index_value(cpu, index, rw(cpu, address));
                    cpu.wz = (address + 1) & 0xFFFF;
                },
                6 => {
                    const address = arg16(cpu);
                    wb(cpu, address, cpu.regs[REG_A]);
                    cpu.wz = ((address + 1) & 0xFF) | (@as(u32, cpu.regs[REG_A]) << 8);
                },
                else => {
                    const address = arg16(cpu);
                    cpu.regs[REG_A] = @intCast(rb(cpu, address));
                    cpu.wz = (address + 1) & 0xFFFF;
                },
            },
            3 => {
                const value = get_pair(cpu, p, index);
                if (q == 0) {
                    set_pair_code(cpu, p, index, (value + 1) & 0xFFFF);
                } else {
                    set_pair_code(cpu, p, index, (value -% 1) & 0xFFFF);
                }
            },
            4, 5 => {
                if (y == 6) {
                    const address = operand_address(cpu, index);
                    const value = rb(cpu, address);
                    if (z == 4) {
                        wb(cpu, address, inc8(cpu, value));
                    } else {
                        wb(cpu, address, dec8(cpu, value));
                    }
                } else {
                    const value = get_register(cpu, y, index);
                    if (z == 4) {
                        set_register(cpu, y, index, inc8(cpu, value));
                    } else {
                        set_register(cpu, y, index, dec8(cpu, value));
                    }
                }
            },
            6 => {
                if (y == 6) {
                    const address = operand_address(cpu, index);
                    wb(cpu, address, arg8(cpu));
                } else {
                    set_register(cpu, y, index, arg8(cpu));
                }
            },
            else => {
                const a: u32 = cpu.regs[REG_A];
                switch (y) {
                    0 => {
                        const result = ((a << 1) | (a >> 7)) & 0xFF;
                        cpu.f = (cpu.f & (SF | ZF | PF)) | (result & (YF | XF | CF));
                        cpu.regs[REG_A] = @intCast(result);
                    },
                    1 => {
                        const carry = a & 1;
                        const result = ((a >> 1) | (carry << 7)) & 0xFF;
                        cpu.f = (cpu.f & (SF | ZF | PF)) | carry | (result & (YF | XF));
                        cpu.regs[REG_A] = @intCast(result);
                    },
                    2 => {
                        const result = ((a << 1) | (cpu.f & CF)) & 0xFF;
                        cpu.f = (cpu.f & (SF | ZF | PF)) | ((a >> 7) & CF) | (result & (YF | XF));
                        cpu.regs[REG_A] = @intCast(result);
                    },
                    3 => {
                        const result = ((a >> 1) | ((cpu.f & CF) << 7)) & 0xFF;
                        cpu.f = (cpu.f & (SF | ZF | PF)) | (a & CF) | (result & (YF | XF));
                        cpu.regs[REG_A] = @intCast(result);
                    },
                    4 => daa(cpu),
                    5 => {
                        const result = a ^ 0xFF;
                        cpu.regs[REG_A] = @intCast(result);
                        cpu.f = (cpu.f & (SF | ZF | PF | CF)) | HF | NF | (result & (YF | XF));
                    },
                    6 => cpu.f = (cpu.f & (SF | ZF | YF | XF | PF)) | CF | (a & (YF | XF)),
                    else => cpu.f = (((cpu.f & (SF | ZF | YF | XF | PF | CF)) | ((cpu.f & CF) << 4) | (a & (YF | XF))) ^ CF),
                }
            },
        },
        1 => {
            if (z == 6 and y == 6) {
                cpu.pc = (cpu.pc -% 1) & 0xFFFF;
                cpu.halt = true;
            } else if (z == 6) {
                const address = operand_address(cpu, index);
                cpu.regs[y] = @intCast(rb(cpu, address));
            } else if (y == 6) {
                const address = operand_address(cpu, index);
                wb(cpu, address, cpu.regs[z]);
            } else {
                set_register(cpu, y, index, get_register(cpu, z, index));
            }
        },
        2 => {
            if (z == 6) {
                const address = operand_address(cpu, index);
                alu(cpu, y, rb(cpu, address));
            } else {
                alu(cpu, y, get_register(cpu, z, index));
            }
        },
        else => execute_high(cpu, opcode, index),
    }
}

fn execute_high(cpu: *Cpu, opcode: u32, index: u32) void {
    const y = (opcode >> 3) & 7;
    const z = opcode & 7;
    const p = y >> 1;
    const q = y & 1;
    switch (z) {
        0 => {
            if (condition(cpu, y)) {
                cpu.pc = pop(cpu);
                cpu.wz = cpu.pc;
                extra(cpu, opcode);
            }
        },
        1 => {
            if (q == 0) {
                const value = pop(cpu);
                switch (p) {
                    0 => set_pair(cpu, REG_B, value),
                    1 => set_pair(cpu, REG_D, value),
                    2 => set_index_value(cpu, index, value),
                    else => set_af(cpu, value),
                }
            } else switch (p) {
                0 => {
                    cpu.pc = pop(cpu);
                    cpu.wz = cpu.pc;
                },
                1 => {
                    for (0..6) |code| {
                        const swap = cpu.regs[code];
                        cpu.regs[code] = cpu.shadow[code];
                        cpu.shadow[code] = swap;
                    }
                },
                2 => cpu.pc = index_value(cpu, index),
                else => cpu.sp = index_value(cpu, index),
            }
        },
        2 => {
            const address = arg16(cpu);
            cpu.wz = address;
            if (condition(cpu, y)) {
                cpu.pc = address;
            }
        },
        3 => switch (y) {
            0 => {
                const address = arg16(cpu);
                cpu.pc = address;
                cpu.wz = address;
            },
            1 => {
                if (index == 0) {
                    execute_cb(cpu);
                } else {
                    execute_indexed_cb(cpu, index);
                }
            },
            2 => {
                const port = arg8(cpu) | (@as(u32, cpu.regs[REG_A]) << 8);
                io_write(cpu, port, cpu.regs[REG_A]);
                cpu.wz = ((port + 1) & 0xFF) | (@as(u32, cpu.regs[REG_A]) << 8);
            },
            3 => {
                const port = arg8(cpu) | (@as(u32, cpu.regs[REG_A]) << 8);
                cpu.regs[REG_A] = @intCast(io_read(cpu, port));
                cpu.wz = (port + 1) & 0xFFFF;
            },
            4 => {
                const value = rw(cpu, cpu.sp);
                ww(cpu, cpu.sp, index_value(cpu, index));
                set_index_value(cpu, index, value);
                cpu.wz = value;
            },
            5 => {
                const de = pair(cpu, REG_D);
                set_pair(cpu, REG_D, pair(cpu, REG_H));
                set_pair(cpu, REG_H, de);
            },
            6 => {
                cpu.iff1 = false;
                cpu.iff2 = false;
            },
            else => {
                cpu.after_ei = true;
                cpu.iff1 = true;
                cpu.iff2 = true;
            },
        },
        4 => {
            const address = arg16(cpu);
            cpu.wz = address;
            if (condition(cpu, y)) {
                push(cpu, cpu.pc);
                cpu.pc = address;
                extra(cpu, opcode);
            }
        },
        5 => {
            if (q == 0) {
                var value: u32 = 0;
                switch (p) {
                    0 => value = pair(cpu, REG_B),
                    1 => value = pair(cpu, REG_D),
                    2 => value = index_value(cpu, index),
                    else => value = af(cpu),
                }
                push(cpu, value);
            } else switch (p) {
                0 => {
                    const address = arg16(cpu);
                    cpu.wz = address;
                    push(cpu, cpu.pc);
                    cpu.pc = address;
                },
                1 => {
                    cpu.r = (cpu.r & 0x80) | ((cpu.r + 1) & 0x7F);
                    execute(cpu, 1);
                },
                2 => execute_ed(cpu),
                else => {
                    cpu.r = (cpu.r & 0x80) | ((cpu.r + 1) & 0x7F);
                    execute(cpu, 2);
                },
            }
        },
        6 => alu(cpu, y, arg8(cpu)),
        else => {
            push(cpu, cpu.pc);
            cpu.pc = y * 8;
            cpu.wz = cpu.pc;
        },
    }
}

fn take_interrupt(cpu: *Cpu) void {
    if (cpu.halt) {
        cpu.halt = false;
        cpu.pc = (cpu.pc + 1) & 0xFFFF;
    }
    cpu.iff1 = false;
    cpu.iff2 = false;
    const vector = cpu.bus.acknowledge();
    cpu.r = (cpu.r & 0x80) | ((cpu.r + 1) & 0x7F);
    if (cpu.im == 2) {
        const address = (vector & 0xFF) | (cpu.i << 8);
        push(cpu, cpu.pc);
        cpu.pc = rw(cpu, address);
        consume(cpu, @as(i32, cycle_tables.cycles_op[0xCD]) + cycle_tables.cycles_ex[0xFF]);
    } else if (cpu.im == 1) {
        push(cpu, cpu.pc);
        cpu.pc = 0x38;
        consume(cpu, @as(i32, cycle_tables.cycles_op[0xFF]) + cycle_tables.cycles_ex[0xFF]);
    } else {
        switch (vector & 0xFF0000) {
            0xCD0000 => {
                push(cpu, cpu.pc);
                cpu.pc = vector & 0xFFFF;
                consume(cpu, cycle_tables.cycles_op[0xCD]);
            },
            0xC30000 => {
                cpu.pc = vector & 0xFFFF;
                consume(cpu, cycle_tables.cycles_op[0xC3]);
            },
            else => {
                push(cpu, cpu.pc);
                cpu.pc = vector & 0x38;
                consume(cpu, cycle_tables.cycles_op[0xFF]);
            },
        }
        consume(cpu, cycle_tables.cycles_ex[0xFF]);
    }
    cpu.wz = cpu.pc;
}

pub fn run(cpu: *Cpu, cycles: i32) i32 {
    cpu.cycles = cycles;
    if (cpu.nmi_pending) {
        if (cpu.halt) {
            cpu.halt = false;
            cpu.pc = (cpu.pc + 1) & 0xFFFF;
        }
        cpu.iff1 = false;
        push(cpu, cpu.pc);
        cpu.pc = 0x66;
        cpu.wz = cpu.pc;
        consume(cpu, 11);
        cpu.nmi_pending = false;
    }
    for (0..std.math.maxInt(usize)) |_| {
        if (cpu.irq_line and cpu.iff1 and !cpu.after_ei) {
            take_interrupt(cpu);
        }
        cpu.after_ei = false;
        if (cpu.after_retn) {
            cpu.iff1 = cpu.iff2;
            cpu.after_retn = false;
        }
        cpu.r = (cpu.r & 0x80) | ((cpu.r + 1) & 0x7F);
        execute(cpu, 0);
        if (cpu.cycles <= 0) {
            break;
        }
    }
    const executed = cycles - cpu.cycles;
    cpu.cycles = 0;
    return executed;
}
