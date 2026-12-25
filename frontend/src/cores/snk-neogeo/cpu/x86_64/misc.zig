const state = @import("state.zig");
const integer = @import("integer.zig");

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

fn control_index(mode: u32, register: u32) u32 {
    return switch (mode) {
        2 => 0,
        5 => 1,
        6 => 2,
        7 => switch (register) {
            0 => 3,
            1 => 4,
            2 => 5,
            3 => 6,
            else => 7,
        },
        else => 7,
    };
}

fn control_address(cpu: *Cpu, op: u32) ?u32 {
    const mode = (op >> 3) & 7;
    const register = op & 7;
    if (control_index(mode, register) == 7 or (mode == 7 and register == 4)) {
        return null;
    }
    const operand = state.resolve(cpu, mode, register, .long);
    return operand.value;
}

pub fn move(cpu: *Cpu, op: u32) void {
    var size: Size = .long;
    if ((op >> 12) == 1) {
        size = .byte;
    } else if ((op >> 12) == 3) {
        size = .word;
    }
    if ((size == .byte and (((op >> 3) & 7) == 1 or ((op >> 6) & 7) == 1)) or (((op >> 6) & 7) == 7 and ((op >> 9) & 7) > 1)) {
        state.illegal(cpu);
        return;
    }
    const source = state.resolve(cpu, (op >> 3) & 7, op & 7, size);
    if (source.kind == .invalid) {
        state.illegal(cpu);
        return;
    }
    const value = state.load(cpu, source, size);
    const destination_mode = (op >> 6) & 7;
    const destination_register = (op >> 9) & 7;
    if (destination_mode == 1) {
        if (size == .byte) {
            state.illegal(cpu);
            return;
        }
        cpu.a[destination_register] = state.sign_extend(size, value);
        state.consume(cpu, 4 + source.cycles);
        return;
    }
    const destination = state.resolve(cpu, destination_mode, destination_register, size);
    if (destination.kind == .invalid or !destination.writable) {
        state.illegal(cpu);
        return;
    }
    state.store(cpu, destination, size, value);
    state.set_logic_flags(cpu, size, value);
    var destination_cycles = destination.cycles;
    if (destination_mode == 4) {
        destination_cycles = destination_cycles - 2;
    }
    state.consume(cpu, 4 + source.cycles + destination_cycles);
}

pub fn group_6(cpu: *Cpu, op: u32) void {
    const code = (op >> 8) & 15;
    const base = cpu.pc;
    var displacement = state.sign_extend_8(op & 0xFF);
    var word = false;
    if ((op & 0xFF) == 0) {
        displacement = state.sign_extend_16(state.fetch16(cpu));
        word = true;
    }
    const target = base +% displacement;
    if (code == 1) {
        state.push32(cpu, cpu.pc);
        cpu.pc = target;
        state.consume(cpu, 18);
    } else if (state.condition(cpu, code)) {
        cpu.pc = target;
        state.consume(cpu, 10);
    } else if (word) {
        state.consume(cpu, 12);
    } else {
        state.consume(cpu, 8);
    }
}

pub fn group_7(cpu: *Cpu, op: u32) void {
    if ((op & 0x100) != 0) {
        state.illegal(cpu);
        return;
    }
    const value = state.sign_extend_8(op & 0xFF);
    cpu.d[(op >> 9) & 7] = value;
    state.set_logic_flags(cpu, .long, value);
    state.consume(cpu, 4);
}

pub fn line_a(cpu: *Cpu) void {
    state.exception(cpu, state.VECTOR_LINE_A, cpu.previous_pc, 34);
}

pub fn line_f(cpu: *Cpu) void {
    state.exception(cpu, state.VECTOR_LINE_F, cpu.previous_pc, 34);
}

fn movem(cpu: *Cpu, op: u32) void {
    const mode = (op >> 3) & 7;
    const register = op & 7;
    var size: Size = .word;
    var step: u32 = 2;
    var unit: i32 = 4;
    if ((op & 0x40) != 0) {
        size = .long;
        step = 4;
        unit = 8;
    }
    const mask = state.fetch16(cpu);
    var count: i32 = 0;
    if ((op & 0x400) == 0) {
        if (mode == 4) {
            var address = cpu.a[register];
            for (0..16) |index| {
                if ((mask & (@as(u32, 1) << @as(u5, @intCast(index)))) != 0) {
                    address = address -% step;
                    var value: u32 = 0;
                    if (index < 8) {
                        value = cpu.a[7 - index];
                    } else {
                        value = cpu.d[15 - index];
                    }
                    state.write(cpu, address, size, value);
                    count = count + 1;
                }
            }
            cpu.a[register] = address;
            state.consume(cpu, 8 + count * unit);
            return;
        }
        if (mode == 3) {
            state.illegal(cpu);
            return;
        }
        const operand = state.resolve(cpu, mode, register, .word);
        if (operand.kind != .memory or !operand.writable) {
            state.illegal(cpu);
            return;
        }
        var address = operand.value;
        for (0..16) |index| {
            if ((mask & (@as(u32, 1) << @as(u5, @intCast(index)))) != 0) {
                var value: u32 = 0;
                if (index < 8) {
                    value = cpu.d[index];
                } else {
                    value = cpu.a[index - 8];
                }
                state.write(cpu, address, size, value);
                address = address +% step;
                count = count + 1;
            }
        }
        state.consume(cpu, 4 + operand.cycles + count * unit);
        return;
    }
    var address: u32 = 0;
    var base_cycles: i32 = 8;
    var program = false;
    if (mode == 4) {
        state.illegal(cpu);
        return;
    }
    if (mode == 3) {
        address = cpu.a[register];
        base_cycles = 12;
    } else {
        const operand = state.resolve(cpu, mode, register, .word);
        if (operand.kind != .memory) {
            state.illegal(cpu);
            return;
        }
        address = operand.value;
        program = operand.program;
        base_cycles = 8 + operand.cycles;
    }
    for (0..16) |index| {
        if ((mask & (@as(u32, 1) << @as(u5, @intCast(index)))) != 0) {
            var raw: u32 = 0;
            if (program) {
                raw = state.read_program(cpu, address, size);
            } else {
                raw = state.read(cpu, address, size);
            }
            const value = state.sign_extend(size, raw);
            if (index < 8) {
                cpu.d[index] = value;
            } else {
                cpu.a[index - 8] = value;
            }
            address = address +% step;
            count = count + 1;
        }
    }
    if (mode == 3) {
        cpu.a[register] = address;
    }
    state.consume(cpu, base_cycles + count * unit);
}

fn unary(cpu: *Cpu, op: u32, kind: u32) void {
    const size = size_from_code((op >> 6) & 3);
    const operand = state.resolve(cpu, (op >> 3) & 7, op & 7, size);
    if (operand.kind == .invalid or operand.kind == .address or !operand.writable) {
        state.illegal(cpu);
        return;
    }
    const value = state.load(cpu, operand, size);
    var result: u32 = 0;
    switch (kind) {
        0 => {
            const previous_z = cpu.flag_z;
            result = state.sub_values(cpu, size, value, 0, cpu.flag_x);
            if (result != 0) {
                cpu.flag_z = 0;
            } else {
                cpu.flag_z = previous_z;
            }
        },
        1 => {
            result = 0;
            cpu.flag_n = 0;
            cpu.flag_z = 1;
            cpu.flag_v = 0;
            cpu.flag_c = 0;
        },
        2 => result = state.sub_values(cpu, size, value, 0, 0),
        else => {
            result = ~value;
            state.set_logic_flags(cpu, size, result);
        },
    }
    state.store(cpu, operand, size, result);
    if (operand.kind == .data) {
        if (size == .long) {
            state.consume(cpu, 6);
        } else {
            state.consume(cpu, 4);
        }
    } else if (size == .long) {
        state.consume(cpu, 12 + operand.cycles);
    } else {
        state.consume(cpu, 8 + operand.cycles);
    }
}

fn status_move(cpu: *Cpu, op: u32, kind: u32) void {
    if (((op >> 3) & 7) == 1 or (((op >> 3) & 7) == 7 and (op & 7) > 4)) {
        state.illegal(cpu);
        return;
    }
    if (kind == 2 and !cpu.supervisor) {
        state.privilege(cpu);
        return;
    }
    const operand = state.resolve(cpu, (op >> 3) & 7, op & 7, .word);
    if (operand.kind == .invalid or operand.kind == .address) {
        state.illegal(cpu);
        return;
    }
    switch (kind) {
        0 => {
            if (!operand.writable) {
                state.illegal(cpu);
                return;
            }
            state.store(cpu, operand, .word, state.get_sr(cpu));
            if (operand.kind == .data) {
                state.consume(cpu, 6);
            } else {
                state.consume(cpu, 8 + operand.cycles);
            }
        },
        1 => {
            state.set_ccr(cpu, state.load(cpu, operand, .word));
            state.consume(cpu, 12 + operand.cycles);
        },
        else => {
            if (!cpu.supervisor) {
                cpu.pc = cpu.previous_pc +% 2;
                state.privilege(cpu);
                return;
            }
            state.set_sr(cpu, state.load(cpu, operand, .word));
            state.consume(cpu, 12 + operand.cycles);
        },
    }
}

fn control(cpu: *Cpu, op: u32) void {
    const register = op & 7;
    if ((op & 0xFFC0) == 0x4E80 or (op & 0xFFC0) == 0x4EC0) {
        const jump = (op & 0x40) != 0;
        const index = control_index((op >> 3) & 7, register);
        const address = control_address(cpu, op);
        if (address) |target| {
            const jmp_cycles = [7]i32{ 8, 10, 14, 10, 12, 10, 14 };
            if (jump) {
                cpu.pc = target;
                state.consume(cpu, jmp_cycles[index]);
            } else {
                state.push32(cpu, cpu.pc);
                cpu.pc = target;
                state.consume(cpu, jmp_cycles[index] + 8);
            }
        } else {
            state.illegal(cpu);
        }
        return;
    }
    switch (op & 0xFFF8) {
        0x4E40, 0x4E48 => {
            state.exception(cpu, state.VECTOR_TRAP + (op & 15), cpu.pc, 34);
            return;
        },
        0x4E50 => {
            const displacement = state.sign_extend_16(state.fetch16(cpu));
            cpu.a[7] = cpu.a[7] -% 4;
            state.write(cpu, cpu.a[7], .long, cpu.a[register]);
            cpu.a[register] = cpu.a[7];
            cpu.a[7] = cpu.a[7] +% displacement;
            state.consume(cpu, 16);
            return;
        },
        0x4E58 => {
            cpu.a[7] = cpu.a[register];
            cpu.a[register] = state.pop32(cpu);
            state.consume(cpu, 12);
            return;
        },
        0x4E60, 0x4E68 => {
            if (!cpu.supervisor) {
                state.privilege(cpu);
                return;
            }
            if ((op & 8) == 0) {
                cpu.other_sp = cpu.a[register];
            } else {
                cpu.a[register] = cpu.other_sp;
            }
            state.consume(cpu, 4);
            return;
        },
        else => {},
    }
    switch (op) {
        0x4E70 => {
            if (!cpu.supervisor) {
                state.privilege(cpu);
                return;
            }
            cpu.bus.reset();
            state.consume(cpu, 132);
        },
        0x4E71 => state.consume(cpu, 4),
        0x4E72 => {
            if (!cpu.supervisor) {
                state.privilege(cpu);
                return;
            }
            state.set_sr(cpu, state.fetch16(cpu));
            cpu.stopped = true;
            state.consume(cpu, 4);
        },
        0x4E73 => {
            if (!cpu.supervisor) {
                state.privilege(cpu);
                return;
            }
            const sr = state.pop16(cpu);
            cpu.pc = state.pop32(cpu);
            state.set_sr(cpu, sr);
            state.consume(cpu, 20);
        },
        0x4E75 => {
            cpu.pc = state.pop32(cpu);
            state.consume(cpu, 16);
        },
        0x4E76 => {
            if (cpu.flag_v != 0) {
                state.exception(cpu, state.VECTOR_TRAPV, cpu.pc, 34);
            } else {
                state.consume(cpu, 4);
            }
        },
        0x4E77 => {
            state.set_ccr(cpu, state.pop16(cpu));
            cpu.pc = state.pop32(cpu);
            state.consume(cpu, 20);
        },
        else => state.illegal(cpu),
    }
}

pub fn group_4(cpu: *Cpu, op: u32) void {
    const mode = (op >> 3) & 7;
    const register = op & 7;
    const size_code = (op >> 6) & 3;
    if ((op & 0x100) != 0) {
        if ((op & 0xC0) == 0xC0) {
            if (control_address(cpu, op)) |address| {
                const lea_cycles = [7]i32{ 4, 8, 12, 8, 12, 8, 12 };
                cpu.a[(op >> 9) & 7] = address;
                state.consume(cpu, lea_cycles[control_index(mode, register)]);
            } else {
                state.illegal(cpu);
            }
        } else if ((op & 0xC0) == 0x80) {
            const operand = state.resolve(cpu, mode, register, .word);
            if (operand.kind == .invalid or operand.kind == .address) {
                state.illegal(cpu);
                return;
            }
            const bound: i32 = @bitCast(state.sign_extend_16(state.load(cpu, operand, .word)));
            const value: i32 = @bitCast(state.sign_extend_16(cpu.d[(op >> 9) & 7]));
            cpu.flag_z = @intFromBool((value & 0xFFFF) == 0);
            cpu.flag_v = 0;
            cpu.flag_c = 0;
            if (value >= 0 and value <= bound) {
                state.consume(cpu, 10 + operand.cycles);
                return;
            }
            cpu.flag_n = @intFromBool(value < 0);
            state.exception(cpu, state.VECTOR_CHK, cpu.pc, 40 + operand.cycles);
        } else {
            state.illegal(cpu);
        }
        return;
    }
    switch ((op >> 9) & 7) {
        0 => {
            if (size_code == 3) {
                status_move(cpu, op, 0);
            } else {
                unary(cpu, op, 0);
            }
        },
        1 => {
            if (size_code == 3) {
                state.illegal(cpu);
            } else {
                unary(cpu, op, 1);
            }
        },
        2 => {
            if (size_code == 3) {
                status_move(cpu, op, 1);
            } else {
                unary(cpu, op, 2);
            }
        },
        3 => {
            if (size_code == 3) {
                status_move(cpu, op, 2);
            } else {
                unary(cpu, op, 3);
            }
        },
        4 => {
            if (size_code == 0) {
                const operand = state.resolve(cpu, mode, register, .byte);
                if (operand.kind == .invalid or operand.kind == .address or !operand.writable) {
                    state.illegal(cpu);
                    return;
                }
                const value = state.load(cpu, operand, .byte);
                const result = integer.bcd_negate(cpu, value);
                state.store(cpu, operand, .byte, result);
                if (operand.kind == .data) {
                    state.consume(cpu, 6);
                } else {
                    state.consume(cpu, 8 + operand.cycles);
                }
            } else if (size_code == 1 and mode == 0) {
                const value = (cpu.d[register] << 16) | (cpu.d[register] >> 16);
                cpu.d[register] = value;
                state.set_logic_flags(cpu, .long, value);
                state.consume(cpu, 4);
            } else if (size_code == 1) {
                if (control_address(cpu, op)) |address| {
                    const pea_cycles = [7]i32{ 12, 16, 20, 16, 20, 16, 20 };
                    state.push32(cpu, address);
                    state.consume(cpu, pea_cycles[control_index(mode, register)]);
                } else {
                    state.illegal(cpu);
                }
            } else if (mode == 0) {
                if (size_code == 2) {
                    const value = state.sign_extend_8(cpu.d[register]) & 0xFFFF;
                    cpu.d[register] = (cpu.d[register] & 0xFFFF0000) | value;
                    state.set_logic_flags(cpu, .word, value);
                } else {
                    const value = state.sign_extend_16(cpu.d[register]);
                    cpu.d[register] = value;
                    state.set_logic_flags(cpu, .long, value);
                }
                state.consume(cpu, 4);
            } else {
                movem(cpu, op);
            }
        },
        5 => {
            if (size_code == 3) {
                if (op == 0x4AFC) {
                    state.illegal(cpu);
                    return;
                }
                const operand = state.resolve(cpu, mode, register, .byte);
                if (operand.kind == .invalid or operand.kind == .address or !operand.writable) {
                    state.illegal(cpu);
                    return;
                }
                const value = state.load(cpu, operand, .byte);
                state.set_logic_flags(cpu, .byte, value);
                if (operand.kind == .data or cpu.tas_memory_write) {
                    state.store(cpu, operand, .byte, value | 0x80);
                }
                if (operand.kind == .data) {
                    state.consume(cpu, 4);
                } else {
                    state.consume(cpu, 14 + operand.cycles);
                }
            } else {
                const size = size_from_code(size_code);
                const operand = state.resolve(cpu, mode, register, size);
                if (operand.kind == .invalid or operand.kind == .address or !operand.writable) {
                    state.illegal(cpu);
                    return;
                }
                state.set_logic_flags(cpu, size, state.load(cpu, operand, size));
                state.consume(cpu, 4 + operand.cycles);
            }
        },
        6 => {
            if (size_code >= 2) {
                movem(cpu, op);
            } else {
                state.illegal(cpu);
            }
        },
        else => control(cpu, op),
    }
}
