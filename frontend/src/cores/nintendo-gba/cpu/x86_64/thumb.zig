const arm7 = @import("arm7.zig");

const Cpu = arm7.Cpu;
const Handler = *const fn (*Cpu, u32) void;

const WII_U_OPCODE_MASK: u32 = 0xFFC0;
const WII_U_OPCODE: u32 = 0xE800;

var table: [1024]Handler = @splat(&illegal);

pub fn start() void {
    for (0..1024) |index| {
        table[index] = classify(@intCast(index));
    }
}

pub fn execute(cpu: *Cpu, opcode: u32) void {
    table[opcode >> 6](cpu, opcode);
}

fn classify(index: u32) Handler {
    if (index < 0x060) {
        return &shift_immediate;
    }
    if (index < 0x080) {
        return &add_subtract;
    }
    if (index < 0x100) {
        return &immediate_operation;
    }
    if (index < 0x110) {
        return &alu_operation;
    }
    if (index < 0x11C) {
        return &high_register_operation;
    }
    if (index < 0x11E) {
        return &branch_exchange;
    }
    if (index < 0x120) {
        return &illegal;
    }
    if (index < 0x140) {
        return &load_pc_relative;
    }
    if (index < 0x180) {
        return &transfer_register_offset;
    }
    if (index < 0x200) {
        return &transfer_immediate_offset;
    }
    if (index < 0x240) {
        return &transfer_halfword_immediate;
    }
    if (index < 0x280) {
        return &transfer_stack_relative;
    }
    if (index < 0x2C0) {
        return &load_address;
    }
    if (index < 0x2C4) {
        return &adjust_stack;
    }
    if (index >= 0x2D0 and index < 0x2D8) {
        return &push;
    }
    if (index >= 0x2F0 and index < 0x2F8) {
        return &pop;
    }
    if (index < 0x300) {
        return &illegal;
    }
    if (index < 0x340) {
        return &transfer_multiple;
    }
    if (index < 0x378) {
        return &conditional_branch;
    }
    if (index < 0x37C) {
        return &illegal;
    }
    if (index < 0x380) {
        return &software_interrupt;
    }
    if (index < 0x3A0) {
        return &branch;
    }
    if (index < 0x3C0) {
        return &illegal;
    }
    if (index < 0x3E0) {
        return &branch_link_high;
    }

    return &branch_link_low;
}

fn finish(cpu: *Cpu, cycles: i32) void {
    cpu.cycles = cpu.cycles + cycles;
}

fn get_transfer_penalty(cpu: *const Cpu) i32 {
    return cpu.memory.active_nonsequential_16 - cpu.memory.active_sequential_16;
}

fn illegal(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_thumb(cpu);

    if (opcode & WII_U_OPCODE_MASK != WII_U_OPCODE) {
        cpu.handlers.illegal(cpu, opcode);
    }

    finish(cpu, cycles);
}

fn shift_immediate(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const kind = (opcode >> 11) & 3;
    const immediate = (opcode >> 6) & 0x1F;
    const rd = opcode & 7;
    const value = cpu.registers[(opcode >> 3) & 7];

    if (kind == 0) {
        if (immediate == 0) {
            cpu.registers[rd] = value;
        } else {
            arm7.set_flag(cpu, arm7.PSR_C, (value >> @intCast(32 - immediate)) & 1 != 0);
            cpu.registers[rd] = value << @intCast(immediate);
        }
    } else if (kind == 1) {
        if (immediate == 0) {
            arm7.set_flag(cpu, arm7.PSR_C, arm7.get_sign(value) != 0);
            cpu.registers[rd] = 0;
        } else {
            arm7.set_flag(cpu, arm7.PSR_C, (value >> @intCast(immediate - 1)) & 1 != 0);
            cpu.registers[rd] = value >> @intCast(immediate);
        }
    } else {
        if (immediate == 0) {
            arm7.set_flag(cpu, arm7.PSR_C, arm7.get_sign(value) != 0);
            if (arm7.get_sign(value) != 0) {
                cpu.registers[rd] = 0xFFFFFFFF;
            } else {
                cpu.registers[rd] = 0;
            }
        } else {
            arm7.set_flag(cpu, arm7.PSR_C, (value >> @intCast(immediate - 1)) & 1 != 0);
            cpu.registers[rd] = arm7.shift_right_arithmetic(value, immediate);
        }
    }

    arm7.set_flags_neutral(cpu, cpu.registers[rd]);
    finish(cpu, cycles);
}

fn add_subtract(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const rd = opcode & 7;
    const m = cpu.registers[(opcode >> 3) & 7];
    const field = (opcode >> 6) & 7;
    const immediate = opcode & 0x0400 != 0;
    const subtract = opcode & 0x0200 != 0;

    var n = field;
    if (!immediate) {
        n = cpu.registers[field];
    }

    if (subtract) {
        const result = m -% n;
        cpu.registers[rd] = result;
        arm7.set_flags_subtraction(cpu, m, n, result);
    } else {
        const result = m +% n;
        cpu.registers[rd] = result;
        arm7.set_flags_addition(cpu, m, n, result);
    }

    finish(cpu, cycles);
}

fn immediate_operation(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const operation = (opcode >> 11) & 3;
    const rd = (opcode >> 8) & 7;
    const immediate = opcode & 0xFF;
    const value = cpu.registers[rd];

    if (operation == 0) {
        cpu.registers[rd] = immediate;
        arm7.set_flags_neutral(cpu, immediate);
    } else if (operation == 1) {
        arm7.set_flags_subtraction(cpu, value, immediate, value -% immediate);
    } else if (operation == 2) {
        const result = value +% immediate;
        cpu.registers[rd] = result;
        arm7.set_flags_addition(cpu, value, immediate, result);
    } else {
        const result = value -% immediate;
        cpu.registers[rd] = result;
        arm7.set_flags_subtraction(cpu, value, immediate, result);
    }

    finish(cpu, cycles);
}

fn alu_operation(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const operation = (opcode >> 6) & 0xF;
    const rd = opcode & 7;
    const rn = (opcode >> 3) & 7;
    const d = cpu.registers[rd];
    const n = cpu.registers[rn];

    switch (operation) {
        0x0 => {
            cpu.registers[rd] = d & n;
            arm7.set_flags_neutral(cpu, cpu.registers[rd]);
        },
        0x1 => {
            cpu.registers[rd] = d ^ n;
            arm7.set_flags_neutral(cpu, cpu.registers[rd]);
        },
        0x2, 0x3, 0x4, 0x7 => {
            shift_register(cpu, operation, rd, n & 0xFF);
            cycles = cycles + 1;
            arm7.set_flags_neutral(cpu, cpu.registers[rd]);
        },
        0x5 => {
            const result = d +% n +% arm7.get_carry(cpu);
            cpu.registers[rd] = result;
            arm7.set_flags_addition(cpu, d, n, result);
        },
        0x6 => {
            const borrow = 1 - arm7.get_carry(cpu);
            const result = d -% n -% borrow;
            cpu.registers[rd] = result;
            arm7.set_flags_subtraction_carry(cpu, d, n, result, borrow);
        },
        0x8 => arm7.set_flags_neutral(cpu, d & n),
        0x9 => {
            const result = 0 -% n;
            cpu.registers[rd] = result;
            arm7.set_flags_subtraction(cpu, 0, n, result);
        },
        0xA => arm7.set_flags_subtraction(cpu, d, n, d -% n),
        0xB => arm7.set_flags_addition(cpu, d, n, d +% n),
        0xC => {
            cpu.registers[rd] = d | n;
            arm7.set_flags_neutral(cpu, cpu.registers[rd]);
        },
        0xD => {
            cycles = cycles + cpu.memory.stall(cpu, arm7.get_multiply_wait_signed(d, 0));
            cpu.registers[rd] = d *% n;
            arm7.set_flags_neutral(cpu, cpu.registers[rd]);
            cycles = cycles + get_transfer_penalty(cpu);
        },
        0xE => {
            cpu.registers[rd] = d & ~n;
            arm7.set_flags_neutral(cpu, cpu.registers[rd]);
        },
        else => {
            cpu.registers[rd] = ~n;
            arm7.set_flags_neutral(cpu, cpu.registers[rd]);
        },
    }

    finish(cpu, cycles);
}

fn shift_register(cpu: *Cpu, operation: u32, rd: u32, shift: u32) void {
    if (shift == 0) {
        return;
    }

    const value = cpu.registers[rd];

    if (operation == 0x2) {
        if (shift < 32) {
            arm7.set_flag(cpu, arm7.PSR_C, (value >> @intCast(32 - shift)) & 1 != 0);
            cpu.registers[rd] = value << @intCast(shift);
        } else {
            arm7.set_flag(cpu, arm7.PSR_C, shift == 32 and value & 1 != 0);
            cpu.registers[rd] = 0;
        }
    } else if (operation == 0x3) {
        if (shift < 32) {
            arm7.set_flag(cpu, arm7.PSR_C, (value >> @intCast(shift - 1)) & 1 != 0);
            cpu.registers[rd] = value >> @intCast(shift);
        } else {
            arm7.set_flag(cpu, arm7.PSR_C, shift == 32 and arm7.get_sign(value) != 0);
            cpu.registers[rd] = 0;
        }
    } else if (operation == 0x4) {
        if (shift < 32) {
            arm7.set_flag(cpu, arm7.PSR_C, (value >> @intCast(shift - 1)) & 1 != 0);
            cpu.registers[rd] = arm7.shift_right_arithmetic(value, shift);
        } else {
            arm7.set_flag(cpu, arm7.PSR_C, arm7.get_sign(value) != 0);
            if (arm7.get_sign(value) != 0) {
                cpu.registers[rd] = 0xFFFFFFFF;
            } else {
                cpu.registers[rd] = 0;
            }
        }
    } else {
        const rotate = shift & 0x1F;
        if (rotate > 0) {
            arm7.set_flag(cpu, arm7.PSR_C, (value >> @intCast(rotate - 1)) & 1 != 0);
            cpu.registers[rd] = arm7.rotate_right(value, rotate);
        } else {
            arm7.set_flag(cpu, arm7.PSR_C, arm7.get_sign(value) != 0);
        }
    }
}

fn high_register_operation(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const operation = (opcode >> 8) & 3;
    const rd = (opcode & 7) | ((opcode >> 4) & 8);
    const rm = ((opcode >> 3) & 7) | ((opcode >> 3) & 8);

    if (operation == 0) {
        cpu.registers[rd] = cpu.registers[rd] +% cpu.registers[rm];
        if (rd == arm7.REGISTER_PC) {
            cycles = cycles + arm7.write_pc_thumb(cpu);
        }
    } else if (operation == 1) {
        const d = cpu.registers[rd];
        const m = cpu.registers[rm];
        arm7.set_flags_subtraction(cpu, d, m, d -% m);
    } else {
        cpu.registers[rd] = cpu.registers[rm];
        if (rd == arm7.REGISTER_PC) {
            cycles = cycles + arm7.write_pc_thumb(cpu);
        }
    }

    finish(cpu, cycles);
}

fn branch_exchange(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const rm = (opcode >> 3) & 0xF;
    const target = cpu.registers[rm];

    if (target & 1 != 0) {
        arm7.set_execution_mode(cpu, .thumb);
    } else {
        arm7.set_execution_mode(cpu, .arm);
    }

    cpu.registers[arm7.REGISTER_PC] = target & 0xFFFFFFFE;
    cycles = cycles + arm7.write_pc(cpu);

    finish(cpu, cycles);
}

fn load_pc_relative(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const rd = (opcode >> 8) & 7;
    const address = (cpu.registers[arm7.REGISTER_PC] & 0xFFFFFFFC) +% ((opcode & 0xFF) << 2);

    cpu.registers[rd] = cpu.memory.load32(cpu, address, &cycles);
    cycles = cycles + get_transfer_penalty(cpu);

    finish(cpu, cycles);
}

fn transfer_register_offset(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const operation = (opcode >> 9) & 7;
    const rd = opcode & 7;
    const address = cpu.registers[(opcode >> 3) & 7] +% cpu.registers[(opcode >> 6) & 7];

    switch (operation) {
        0 => cpu.memory.store32(cpu, address, cpu.registers[rd], &cycles),
        1 => cpu.memory.store16(cpu, address, cpu.registers[rd], &cycles),
        2 => cpu.memory.store8(cpu, address, cpu.registers[rd], &cycles),
        3 => cpu.registers[rd] = arm7.sign_extend_8(cpu.memory.load8(cpu, address, &cycles)),
        4 => cpu.registers[rd] = cpu.memory.load32(cpu, address, &cycles),
        5 => cpu.registers[rd] = cpu.memory.load16(cpu, address, &cycles),
        6 => cpu.registers[rd] = cpu.memory.load8(cpu, address, &cycles),
        else => {
            if (address & 1 != 0) {
                cpu.registers[rd] = arm7.sign_extend_8(cpu.memory.load16(cpu, address, &cycles));
            } else {
                cpu.registers[rd] = arm7.sign_extend_16(cpu.memory.load16(cpu, address, &cycles));
            }
        },
    }

    cycles = cycles + get_transfer_penalty(cpu);
    finish(cpu, cycles);
}

fn transfer_immediate_offset(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const byte = opcode & 0x1000 != 0;
    const load = opcode & 0x0800 != 0;
    const immediate = (opcode >> 6) & 0x1F;
    const rd = opcode & 7;
    const base = cpu.registers[(opcode >> 3) & 7];

    if (byte) {
        const address = base +% immediate;
        if (load) {
            cpu.registers[rd] = cpu.memory.load8(cpu, address, &cycles);
        } else {
            cpu.memory.store8(cpu, address, cpu.registers[rd], &cycles);
        }
    } else {
        const address = base +% (immediate << 2);
        if (load) {
            cpu.registers[rd] = cpu.memory.load32(cpu, address, &cycles);
        } else {
            cpu.memory.store32(cpu, address, cpu.registers[rd], &cycles);
        }
    }

    cycles = cycles + get_transfer_penalty(cpu);
    finish(cpu, cycles);
}

fn transfer_halfword_immediate(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const load = opcode & 0x0800 != 0;
    const rd = opcode & 7;
    const address = cpu.registers[(opcode >> 3) & 7] +% (((opcode >> 6) & 0x1F) << 1);

    if (load) {
        cpu.registers[rd] = cpu.memory.load16(cpu, address, &cycles);
    } else {
        cpu.memory.store16(cpu, address, cpu.registers[rd], &cycles);
    }

    cycles = cycles + get_transfer_penalty(cpu);
    finish(cpu, cycles);
}

fn transfer_stack_relative(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const load = opcode & 0x0800 != 0;
    const rd = (opcode >> 8) & 7;
    const address = cpu.registers[arm7.REGISTER_SP] +% ((opcode & 0xFF) << 2);

    if (load) {
        cpu.registers[rd] = cpu.memory.load32(cpu, address, &cycles);
    } else {
        cpu.memory.store32(cpu, address, cpu.registers[rd], &cycles);
    }

    cycles = cycles + get_transfer_penalty(cpu);
    finish(cpu, cycles);
}

fn load_address(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const rd = (opcode >> 8) & 7;
    const immediate = (opcode & 0xFF) << 2;

    if (opcode & 0x0800 != 0) {
        cpu.registers[rd] = cpu.registers[arm7.REGISTER_SP] +% immediate;
    } else {
        cpu.registers[rd] = (cpu.registers[arm7.REGISTER_PC] & 0xFFFFFFFC) +% immediate;
    }

    finish(cpu, cycles);
}

fn adjust_stack(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const amount = (opcode & 0x7F) << 2;

    if (opcode & 0x0080 != 0) {
        cpu.registers[arm7.REGISTER_SP] = cpu.registers[arm7.REGISTER_SP] -% amount;
    } else {
        cpu.registers[arm7.REGISTER_SP] = cpu.registers[arm7.REGISTER_SP] +% amount;
    }

    finish(cpu, cycles);
}

fn push(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    var list = opcode & 0xFF;
    if (opcode & 0x0100 != 0) {
        list = list | (@as(u32, 1) << arm7.REGISTER_LR);
    }

    const address = cpu.memory.store_multiple(cpu, cpu.registers[arm7.REGISTER_SP], list, .decrement_before, &cycles);
    cycles = cycles + get_transfer_penalty(cpu);
    cpu.registers[arm7.REGISTER_SP] = address;

    finish(cpu, cycles);
}

fn pop(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const with_pc = opcode & 0x0100 != 0;
    var list = opcode & 0xFF;
    if (with_pc) {
        list = list | (@as(u32, 1) << arm7.REGISTER_PC);
    }

    const address = cpu.memory.load_multiple(cpu, cpu.registers[arm7.REGISTER_SP], list, .increment_after, &cycles);
    cycles = cycles + get_transfer_penalty(cpu);
    cpu.registers[arm7.REGISTER_SP] = address;

    if (with_pc) {
        cycles = cycles + arm7.write_pc_thumb(cpu);
    }

    finish(cpu, cycles);
}

fn transfer_multiple(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const load = opcode & 0x0800 != 0;
    const rn = (opcode >> 8) & 7;
    const list = opcode & 0xFF;

    if (load) {
        const address = cpu.memory.load_multiple(cpu, cpu.registers[rn], list, .increment_after, &cycles);
        cycles = cycles + get_transfer_penalty(cpu);

        if (list == 0) {
            cycles = cycles + arm7.write_pc_thumb(cpu);
        }
        if ((@as(u32, 1) << @intCast(rn)) & list == 0) {
            cpu.registers[rn] = address;
        }
    } else {
        const address = cpu.memory.store_multiple(cpu, cpu.registers[rn], list, .increment_after, &cycles);
        cycles = cycles + get_transfer_penalty(cpu);
        cpu.registers[rn] = address;
    }

    finish(cpu, cycles);
}

fn conditional_branch(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    if (arm7.test_condition(cpu, (opcode >> 8) & 0xF)) {
        const offset = arm7.sign_extend_8(opcode) << 1;
        cpu.registers[arm7.REGISTER_PC] = cpu.registers[arm7.REGISTER_PC] +% offset;
        cycles = cycles + arm7.write_pc_thumb(cpu);
        finish(cpu, cycles);
        if (offset >= 0xFFFFFFC0) {
            arm7.skip_idle_loop(cpu);
        }
        return;
    }

    finish(cpu, cycles);
}

fn software_interrupt(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_thumb(cpu);

    cpu.idle_busy = true;
    cpu.handlers.software_interrupt_16(cpu, opcode & 0xFF);

    finish(cpu, cycles);
}

fn branch(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const offset = arm7.shift_right_arithmetic((opcode & 0x07FF) << 21, 20);
    cpu.registers[arm7.REGISTER_PC] = cpu.registers[arm7.REGISTER_PC] +% offset;
    cycles = cycles + arm7.write_pc_thumb(cpu);

    finish(cpu, cycles);
    if (offset >= 0xFFFFFFC0) {
        arm7.skip_idle_loop(cpu);
    }
}

fn branch_link_high(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const offset = arm7.shift_right_arithmetic((opcode & 0x07FF) << 21, 9);
    cpu.registers[arm7.REGISTER_LR] = cpu.registers[arm7.REGISTER_PC] +% offset;

    finish(cpu, cycles);
}

fn branch_link_low(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_thumb(cpu);

    const offset = (opcode & 0x07FF) << 1;
    const pc = cpu.registers[arm7.REGISTER_PC];
    cpu.registers[arm7.REGISTER_PC] = cpu.registers[arm7.REGISTER_LR] +% offset;
    cpu.registers[arm7.REGISTER_LR] = pc -% 1;
    cycles = cycles + arm7.write_pc_thumb(cpu);

    finish(cpu, cycles);
}
