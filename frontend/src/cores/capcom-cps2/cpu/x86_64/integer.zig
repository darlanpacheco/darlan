const state = @import("state.zig");

const Cpu = state.Cpu;
const Size = state.Size;
const Operand = state.Operand;

fn size_from_code(code: u32) Size {
    return switch (code) {
        0 => .byte,
        1 => .word,
        else => .long,
    };
}

fn register_like(operand: Operand) bool {
    return operand.kind != .memory;
}

fn long_extra(size: Size, operand: Operand) i32 {
    if (size == .long and register_like(operand)) {
        return 2;
    }
    return 0;
}

fn base_cycles(size: Size) i32 {
    if (size == .long) {
        return 6;
    }
    return 4;
}

fn bcd_add(cpu: *Cpu, source: u32, destination: u32) u32 {
    var result: u32 = (source & 0xF) + (destination & 0xF) + cpu.flag_x;
    var correction: u32 = 0;
    if (result > 9) {
        correction = 6;
    }
    result = result + (source & 0xF0) + (destination & 0xF0);
    const undefined_v = ~result;
    result = result + correction;
    cpu.flag_c = @intFromBool(result > 0x9F);
    cpu.flag_x = cpu.flag_c;
    if (cpu.flag_c != 0) {
        result = result -% 0xA0;
    }
    cpu.flag_v = (undefined_v & result) >> 7 & 1;
    cpu.flag_n = (result >> 7) & 1;
    result = result & 0xFF;
    if (result != 0) {
        cpu.flag_z = 0;
    }
    return result;
}

pub fn bcd_sub(cpu: *Cpu, source: u32, destination: u32) u32 {
    var result: u32 = (destination & 0xF) -% (source & 0xF) -% cpu.flag_x;
    var correction: u32 = 0;
    if (result > 0xF) {
        correction = 6;
    }
    result = result +% (destination & 0xF0) -% (source & 0xF0);
    const undefined_v = result;
    if (result > 0xFF) {
        result = result +% 0xA0;
        cpu.flag_x = 1;
        cpu.flag_c = 1;
    } else if (result < correction) {
        cpu.flag_x = 1;
        cpu.flag_c = 1;
    } else {
        cpu.flag_n = 0;
        cpu.flag_x = 0;
        cpu.flag_c = 0;
    }
    result = (result -% correction) & 0xFF;
    cpu.flag_v = (undefined_v & ~result) >> 7 & 1;
    cpu.flag_n = (result >> 7) & 1;
    if (result != 0) {
        cpu.flag_z = 0;
    }
    return result;
}

pub fn bcd_negate(cpu: *Cpu, destination: u32) u32 {
    var result: u32 = 0 -% destination -% cpu.flag_x;
    if (result == 0) {
        cpu.flag_v = 0;
        cpu.flag_c = 0;
        cpu.flag_x = 0;
        cpu.flag_n = 0;
        return destination;
    }
    const undefined_v = result;
    if (((result | destination) & 0xF) == 0) {
        result = (result & 0xF0) | 6;
    }
    result = (result +% 0x9A) & 0xFF;
    cpu.flag_v = (undefined_v & ~result) >> 7 & 1;
    cpu.flag_n = (result >> 7) & 1;
    if (result != 0) {
        cpu.flag_z = 0;
    }
    cpu.flag_c = 1;
    cpu.flag_x = 1;
    return result;
}

fn bit_operation(cpu: *Cpu, op: u32, dynamic: bool) void {
    const kind = (op >> 6) & 3;
    const mode = (op >> 3) & 7;
    const register = op & 7;
    var bit: u32 = 0;
    if (dynamic) {
        bit = cpu.d[(op >> 9) & 7];
    } else {
        bit = state.fetch16(cpu) & 0xFF;
    }
    var operand: Operand = undefined;
    var size: Size = .byte;
    if (mode == 0) {
        size = .long;
        bit = bit & 31;
        operand = .{ .kind = .data, .value = register, .cycles = 0 };
    } else {
        bit = bit & 7;
        operand = state.resolve(cpu, mode, register, .byte);
        if (operand.kind == .invalid or operand.kind == .address or (kind != 0 and !operand.writable) or (!dynamic and kind == 0 and operand.kind == .immediate)) {
            state.illegal(cpu);
            return;
        }
    }
    const value = state.load(cpu, operand, size);
    const mask: u32 = @as(u32, 1) << @as(u5, @intCast(bit));
    cpu.flag_z = @intFromBool((value & mask) == 0);
    if (kind == 0) {
        if (mode == 0) {
            if (dynamic) {
                state.consume(cpu, 6);
            } else {
                state.consume(cpu, 10);
            }
        } else if (dynamic) {
            state.consume(cpu, 4 + operand.cycles);
        } else {
            state.consume(cpu, 8 + operand.cycles);
        }
        return;
    }
    var result = value;
    if (kind == 1) {
        result = value ^ mask;
    } else if (kind == 2) {
        result = value & ~mask;
    } else {
        result = value | mask;
    }
    state.store(cpu, operand, size, result);
    if (mode == 0) {
        var cycles: i32 = 8;
        if (kind == 2) {
            cycles = 10;
        }
        if (!dynamic) {
            cycles = cycles + 4;
        }
        state.consume(cpu, cycles);
    } else if (dynamic) {
        state.consume(cpu, 8 + operand.cycles);
    } else {
        state.consume(cpu, 12 + operand.cycles);
    }
}

fn movep(cpu: *Cpu, op: u32) void {
    const data = (op >> 9) & 7;
    const address_register = op & 7;
    const mode = (op >> 6) & 7;
    const displacement = state.sign_extend_16(state.fetch16(cpu));
    var address = cpu.a[address_register] +% displacement;
    switch (mode) {
        4 => {
            const high = state.read(cpu, address, .byte);
            const low = state.read(cpu, address +% 2, .byte);
            cpu.d[data] = (cpu.d[data] & 0xFFFF0000) | (high << 8) | low;
            state.consume(cpu, 16);
        },
        5 => {
            var value: u32 = 0;
            for (0..4) |_| {
                value = (value << 8) | state.read(cpu, address, .byte);
                address = address +% 2;
            }
            cpu.d[data] = value;
            state.consume(cpu, 24);
        },
        6 => {
            state.write(cpu, address, .byte, cpu.d[data] >> 8);
            state.write(cpu, address +% 2, .byte, cpu.d[data]);
            state.consume(cpu, 16);
        },
        else => {
            var shift: u32 = 24;
            for (0..4) |_| {
                state.write(cpu, address, .byte, cpu.d[data] >> @as(u5, @intCast(shift)));
                address = address +% 2;
                if (shift >= 8) {
                    shift = shift - 8;
                }
            }
            state.consume(cpu, 24);
        },
    }
}

fn logic_to_status(cpu: *Cpu, kind: u32, size: Size) void {
    const immediate = state.fetch16(cpu);
    if (size == .byte) {
        const ccr = state.get_sr(cpu) & 0x1F;
        var result = ccr;
        if (kind == 0) {
            result = ccr | immediate;
        } else if (kind == 1) {
            result = ccr & immediate;
        } else {
            result = ccr ^ immediate;
        }
        state.set_ccr(cpu, result);
        state.consume(cpu, 20);
        return;
    }
    if (!cpu.supervisor) {
        cpu.pc = cpu.pc -% 2;
        state.privilege(cpu);
        return;
    }
    const sr = state.get_sr(cpu);
    var result = sr;
    if (kind == 0) {
        result = sr | immediate;
    } else if (kind == 1) {
        result = sr & immediate;
    } else {
        result = sr ^ immediate;
    }
    state.set_sr(cpu, result);
    state.consume(cpu, 20);
}

pub fn group0(cpu: *Cpu, op: u32) void {
    const mode = (op >> 3) & 7;
    const register = op & 7;
    if ((op & 0x100) != 0) {
        if (mode == 1) {
            movep(cpu, op);
        } else {
            bit_operation(cpu, op, true);
        }
        return;
    }
    const kind = (op >> 9) & 7;
    if (kind == 4) {
        bit_operation(cpu, op, false);
        return;
    }
    const size_code = (op >> 6) & 3;
    if (kind == 7 or size_code == 3) {
        state.illegal(cpu);
        return;
    }
    const size = size_from_code(size_code);
    if (mode == 7 and register == 4 and (kind == 0 or kind == 1 or kind == 5)) {
        if (size == .long) {
            state.illegal(cpu);
            return;
        }
        var op_kind: u32 = 2;
        if (kind == 0) {
            op_kind = 0;
        } else if (kind == 1) {
            op_kind = 1;
        }
        logic_to_status(cpu, op_kind, size);
        return;
    }
    var immediate: u32 = 0;
    if (size == .long) {
        immediate = state.fetch32(cpu);
    } else {
        immediate = state.fetch16(cpu) & state.size_mask(size);
    }
    const destination = state.resolve(cpu, mode, register, size);
    if (destination.kind == .invalid or destination.kind == .address or !destination.writable) {
        state.illegal(cpu);
        return;
    }
    const value = state.load(cpu, destination, size);
    var result: u32 = 0;
    var write_back = true;
    switch (kind) {
        0 => {
            result = value | immediate;
            state.set_logic_flags(cpu, size, result);
        },
        1 => {
            result = value & immediate;
            state.set_logic_flags(cpu, size, result);
        },
        2 => result = state.sub_values(cpu, size, immediate, value, 0),
        3 => result = state.add_values(cpu, size, immediate, value, 0),
        5 => {
            result = value ^ immediate;
            state.set_logic_flags(cpu, size, result);
        },
        else => {
            const flag_x = cpu.flag_x;
            result = state.sub_values(cpu, size, immediate, value, 0);
            cpu.flag_x = flag_x;
            write_back = false;
        },
    }
    if (write_back) {
        state.store(cpu, destination, size, result);
    }
    var cycles: i32 = 0;
    if (destination.kind == .data) {
        cycles = 8;
        if (size == .long) {
            cycles = 16;
            if (!write_back or kind == 1) {
                cycles = 14;
            }
        }
    } else {
        cycles = 12 + destination.cycles;
        if (size == .long) {
            cycles = 20 + destination.cycles;
        }
        if (!write_back) {
            cycles = 8 + destination.cycles;
            if (size == .long) {
                cycles = 12 + destination.cycles;
            }
        }
    }
    state.consume(cpu, cycles);
}

pub fn group5(cpu: *Cpu, op: u32) void {
    const mode = (op >> 3) & 7;
    const register = op & 7;
    const size_code = (op >> 6) & 3;
    if (size_code == 3) {
        const code = (op >> 8) & 15;
        if (mode == 1) {
            const base = cpu.pc;
            const displacement = state.sign_extend_16(state.fetch16(cpu));
            if (state.condition(cpu, code)) {
                state.consume(cpu, 12);
                return;
            }
            const counter = ((cpu.d[register] & 0xFFFF) -% 1) & 0xFFFF;
            cpu.d[register] = (cpu.d[register] & 0xFFFF0000) | counter;
            if (counter != 0xFFFF) {
                cpu.pc = base +% displacement;
                state.consume(cpu, 10);
            } else {
                state.consume(cpu, 14);
            }
            return;
        }
        const destination = state.resolve(cpu, mode, register, .byte);
        if (destination.kind == .invalid or !destination.writable) {
            state.illegal(cpu);
            return;
        }
        var value: u32 = 0;
        if (state.condition(cpu, code)) {
            value = 0xFF;
        }
        state.store(cpu, destination, .byte, value);
        if (destination.kind == .data) {
            if (value != 0) {
                state.consume(cpu, 6);
            } else {
                state.consume(cpu, 4);
            }
        } else {
            state.consume(cpu, 8 + destination.cycles);
        }
        return;
    }
    const size = size_from_code(size_code);
    var data = (op >> 9) & 7;
    if (data == 0) {
        data = 8;
    }
    const subtract = (op & 0x100) != 0;
    if (mode == 1 and size == .byte) {
        state.illegal(cpu);
        return;
    }
    const destination = state.resolve(cpu, mode, register, size);
    if (destination.kind == .invalid or !destination.writable) {
        state.illegal(cpu);
        return;
    }
    if (destination.kind == .address) {
        if (subtract) {
            cpu.a[register] = cpu.a[register] -% data;
        } else {
            cpu.a[register] = cpu.a[register] +% data;
        }
        if (size == .long or subtract) {
            state.consume(cpu, 8);
        } else {
            state.consume(cpu, 4);
        }
        return;
    }
    const value = state.load(cpu, destination, size);
    var result: u32 = 0;
    if (subtract) {
        result = state.sub_values(cpu, size, data, value, 0);
    } else {
        result = state.add_values(cpu, size, data, value, 0);
    }
    state.store(cpu, destination, size, result);
    if (destination.kind == .data) {
        state.consume(cpu, base_cycles(size));
        if (size == .long) {
            state.consume(cpu, 2);
        }
    } else {
        if (size == .long) {
            state.consume(cpu, 12 + destination.cycles);
        } else {
            state.consume(cpu, 8 + destination.cycles);
        }
    }
}

fn divide(cpu: *Cpu, op: u32, signed: bool) void {
    const register = (op >> 9) & 7;
    const source = state.resolve(cpu, (op >> 3) & 7, op & 7, .word);
    if (source.kind == .invalid or source.kind == .address) {
        state.illegal(cpu);
        return;
    }
    const divisor = state.load(cpu, source, .word);
    if (divisor == 0) {
        state.exception(cpu, state.VECTOR_ZERO_DIVIDE, cpu.pc, 38 + source.cycles);
        return;
    }
    const dividend = cpu.d[register];
    if (!signed) {
        const quotient = dividend / divisor;
        const remainder = dividend % divisor;
        if (quotient > 0xFFFF) {
            cpu.flag_v = 1;
            state.consume(cpu, 140 + source.cycles);
            return;
        }
        cpu.d[register] = (remainder << 16) | quotient;
        cpu.flag_n = (quotient >> 15) & 1;
        cpu.flag_z = @intFromBool(quotient == 0);
        cpu.flag_v = 0;
        cpu.flag_c = 0;
        state.consume(cpu, 140 + source.cycles);
        return;
    }
    const signed_dividend: i32 = @bitCast(dividend);
    const signed_divisor: i32 = @as(i16, @truncate(@as(i32, @bitCast(divisor))));
    if (signed_dividend == -2147483648 and signed_divisor == -1) {
        cpu.d[register] = 0;
        cpu.flag_n = 0;
        cpu.flag_z = 1;
        cpu.flag_v = 0;
        cpu.flag_c = 0;
        state.consume(cpu, 158 + source.cycles);
        return;
    }
    const quotient = @divTrunc(signed_dividend, signed_divisor);
    const remainder = @rem(signed_dividend, signed_divisor);
    if (quotient > 32767 or quotient < -32768) {
        cpu.flag_v = 1;
        state.consume(cpu, 158 + source.cycles);
        return;
    }
    const quotient_bits: u32 = @as(u32, @bitCast(quotient)) & 0xFFFF;
    const remainder_bits: u32 = @as(u32, @bitCast(remainder)) & 0xFFFF;
    cpu.d[register] = (remainder_bits << 16) | quotient_bits;
    cpu.flag_n = (quotient_bits >> 15) & 1;
    cpu.flag_z = @intFromBool(quotient_bits == 0);
    cpu.flag_v = 0;
    cpu.flag_c = 0;
    state.consume(cpu, 158 + source.cycles);
}

fn multiply(cpu: *Cpu, op: u32, signed: bool) void {
    const register = (op >> 9) & 7;
    const source = state.resolve(cpu, (op >> 3) & 7, op & 7, .word);
    if (source.kind == .invalid or source.kind == .address) {
        state.illegal(cpu);
        return;
    }
    const factor = state.load(cpu, source, .word);
    var result: u32 = 0;
    if (signed) {
        const left: i32 = @as(i16, @truncate(@as(i32, @bitCast(factor))));
        const right: i32 = @as(i16, @truncate(@as(i32, @bitCast(cpu.d[register]))));
        result = @bitCast(left *% right);
    } else {
        result = factor * (cpu.d[register] & 0xFFFF);
    }
    cpu.d[register] = result;
    cpu.flag_n = result >> 31;
    cpu.flag_z = @intFromBool(result == 0);
    cpu.flag_v = 0;
    cpu.flag_c = 0;
    state.consume(cpu, 54 + source.cycles);
}

fn extended_operands(cpu: *Cpu, op: u32, size: Size) [2]Operand {
    const source_register = op & 7;
    const destination_register = (op >> 9) & 7;
    if ((op & 8) != 0) {
        const source = state.resolve(cpu, 4, source_register, size);
        const destination = state.resolve(cpu, 4, destination_register, size);
        return .{ source, destination };
    }
    return .{
        .{ .kind = .data, .value = source_register, .cycles = 0 },
        .{ .kind = .data, .value = destination_register, .cycles = 0 },
    };
}

fn extended_cycles(cpu: *Cpu, op: u32, size: Size) void {
    if ((op & 8) != 0) {
        if (size == .long) {
            state.consume(cpu, 30);
        } else {
            state.consume(cpu, 18);
        }
    } else if (size == .long) {
        state.consume(cpu, 8);
    } else {
        state.consume(cpu, 4);
    }
}

fn binary_operation(cpu: *Cpu, op: u32, kind: u32) void {
    const opmode = (op >> 6) & 7;
    const register = (op >> 9) & 7;
    const size = size_from_code(opmode & 3);
    const mode = (op >> 3) & 7;
    const source_register = op & 7;
    const to_register = opmode < 3;
    const operand = state.resolve(cpu, mode, source_register, size);
    if (operand.kind == .invalid or (operand.kind == .address and (size == .byte or kind < 2))) {
        state.illegal(cpu);
        return;
    }
    if (!to_register and (operand.kind == .address or operand.kind == .data or !operand.writable)) {
        state.illegal(cpu);
        return;
    }
    var left: u32 = 0;
    var right: u32 = 0;
    if (to_register) {
        left = state.load(cpu, operand, size);
        right = cpu.d[register] & state.size_mask(size);
    } else {
        left = cpu.d[register] & state.size_mask(size);
        right = state.load(cpu, operand, size);
    }
    var result: u32 = 0;
    switch (kind) {
        0 => {
            result = left | right;
            state.set_logic_flags(cpu, size, result);
        },
        1 => {
            result = left & right;
            state.set_logic_flags(cpu, size, result);
        },
        2 => result = state.sub_values(cpu, size, left, right, 0),
        else => result = state.add_values(cpu, size, left, right, 0),
    }
    if (to_register) {
        state.store(cpu, .{ .kind = .data, .value = register, .cycles = 0 }, size, result);
        state.consume(cpu, base_cycles(size) + long_extra(size, operand) + operand.cycles);
    } else {
        state.store(cpu, operand, size, result);
        if (size == .long) {
            state.consume(cpu, 12 + operand.cycles);
        } else {
            state.consume(cpu, 8 + operand.cycles);
        }
    }
}

pub fn group8(cpu: *Cpu, op: u32) void {
    const opmode = (op >> 6) & 7;
    const mode = (op >> 3) & 7;
    if (opmode == 3) {
        divide(cpu, op, false);
    } else if (opmode == 7) {
        divide(cpu, op, true);
    } else if (opmode == 4 and mode <= 1) {
        const operands = extended_operands(cpu, op, .byte);
        const source = state.load(cpu, operands[0], .byte);
        const destination = state.load(cpu, operands[1], .byte);
        const result = bcd_sub(cpu, source, destination);
        state.store(cpu, operands[1], .byte, result);
        if (mode == 0) {
            state.consume(cpu, 6);
        } else {
            state.consume(cpu, 18);
        }
    } else {
        binary_operation(cpu, op, 0);
    }
}

pub fn group9(cpu: *Cpu, op: u32) void {
    arithmetic(cpu, op, true);
}

pub fn group_d(cpu: *Cpu, op: u32) void {
    arithmetic(cpu, op, false);
}

fn arithmetic(cpu: *Cpu, op: u32, subtract: bool) void {
    const opmode = (op >> 6) & 7;
    const mode = (op >> 3) & 7;
    const register = (op >> 9) & 7;
    if (opmode == 3 or opmode == 7) {
        var size: Size = .word;
        if (opmode == 7) {
            size = .long;
        }
        const operand = state.resolve(cpu, mode, op & 7, size);
        if (operand.kind == .invalid) {
            state.illegal(cpu);
            return;
        }
        const value = state.sign_extend(size, state.load(cpu, operand, size));
        if (subtract) {
            cpu.a[register] = cpu.a[register] -% value;
        } else {
            cpu.a[register] = cpu.a[register] +% value;
        }
        if (size == .word) {
            state.consume(cpu, 8 + operand.cycles);
        } else {
            state.consume(cpu, 6 + long_extra(size, operand) + operand.cycles);
        }
        return;
    }
    if (opmode >= 4 and mode <= 1) {
        const size = size_from_code(opmode & 3);
        const operands = extended_operands(cpu, op, size);
        const source = state.load(cpu, operands[0], size);
        const destination = state.load(cpu, operands[1], size);
        const previous_z = cpu.flag_z;
        var result: u32 = 0;
        if (subtract) {
            result = state.sub_values(cpu, size, source, destination, cpu.flag_x);
        } else {
            result = state.add_values(cpu, size, source, destination, cpu.flag_x);
        }
        if (result != 0) {
            cpu.flag_z = 0;
        } else {
            cpu.flag_z = previous_z;
        }
        state.store(cpu, operands[1], size, result);
        extended_cycles(cpu, op, size);
        return;
    }
    if (subtract) {
        binary_operation(cpu, op, 2);
    } else {
        binary_operation(cpu, op, 3);
    }
}

pub fn group_b(cpu: *Cpu, op: u32) void {
    const opmode = (op >> 6) & 7;
    const mode = (op >> 3) & 7;
    const register = (op >> 9) & 7;
    if (opmode == 3 or opmode == 7) {
        var size: Size = .word;
        if (opmode == 7) {
            size = .long;
        }
        const operand = state.resolve(cpu, mode, op & 7, size);
        if (operand.kind == .invalid) {
            state.illegal(cpu);
            return;
        }
        const value = state.sign_extend(size, state.load(cpu, operand, size));
        const flag_x = cpu.flag_x;
        _ = state.sub_values(cpu, .long, value, cpu.a[register], 0);
        cpu.flag_x = flag_x;
        state.consume(cpu, 6 + operand.cycles);
        return;
    }
    const size = size_from_code(opmode & 3);
    if (opmode < 3) {
        const operand = state.resolve(cpu, mode, op & 7, size);
        if (operand.kind == .invalid or (operand.kind == .address and size == .byte)) {
            state.illegal(cpu);
            return;
        }
        const value = state.load(cpu, operand, size);
        const flag_x = cpu.flag_x;
        _ = state.sub_values(cpu, size, value, cpu.d[register] & state.size_mask(size), 0);
        cpu.flag_x = flag_x;
        state.consume(cpu, base_cycles(size) + operand.cycles);
        return;
    }
    if (mode == 1) {
        const source = state.resolve(cpu, 3, op & 7, size);
        const destination = state.resolve(cpu, 3, register, size);
        const left = state.load(cpu, source, size);
        const right = state.load(cpu, destination, size);
        const flag_x = cpu.flag_x;
        _ = state.sub_values(cpu, size, left, right, 0);
        cpu.flag_x = flag_x;
        if (size == .long) {
            state.consume(cpu, 20);
        } else {
            state.consume(cpu, 12);
        }
        return;
    }
    const operand = state.resolve(cpu, mode, op & 7, size);
    if (operand.kind == .invalid or operand.kind == .address or !operand.writable) {
        state.illegal(cpu);
        return;
    }
    const value = state.load(cpu, operand, size);
    const result = value ^ (cpu.d[register] & state.size_mask(size));
    state.set_logic_flags(cpu, size, result);
    state.store(cpu, operand, size, result);
    if (operand.kind == .data) {
        if (size == .long) {
            state.consume(cpu, 8);
        } else {
            state.consume(cpu, 4);
        }
    } else if (size == .long) {
        state.consume(cpu, 12 + operand.cycles);
    } else {
        state.consume(cpu, 8 + operand.cycles);
    }
}

pub fn group_c(cpu: *Cpu, op: u32) void {
    const opmode = (op >> 6) & 7;
    const mode = (op >> 3) & 7;
    const x = (op >> 9) & 7;
    const y = op & 7;
    if (opmode == 3) {
        multiply(cpu, op, false);
    } else if (opmode == 7) {
        multiply(cpu, op, true);
    } else if (opmode == 4 and mode <= 1) {
        const operands = extended_operands(cpu, op, .byte);
        const source = state.load(cpu, operands[0], .byte);
        const destination = state.load(cpu, operands[1], .byte);
        const result = bcd_add(cpu, source, destination);
        state.store(cpu, operands[1], .byte, result);
        if (mode == 0) {
            state.consume(cpu, 6);
        } else {
            state.consume(cpu, 18);
        }
    } else if (opmode == 5 and mode == 0) {
        const swap = cpu.d[x];
        cpu.d[x] = cpu.d[y];
        cpu.d[y] = swap;
        state.consume(cpu, 6);
    } else if (opmode == 5 and mode == 1) {
        const swap = cpu.a[x];
        cpu.a[x] = cpu.a[y];
        cpu.a[y] = swap;
        state.consume(cpu, 6);
    } else if (opmode == 6 and mode == 1) {
        const swap = cpu.d[x];
        cpu.d[x] = cpu.a[y];
        cpu.a[y] = swap;
        state.consume(cpu, 6);
    } else {
        binary_operation(cpu, op, 1);
    }
}
