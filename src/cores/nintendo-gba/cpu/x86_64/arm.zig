const arm7 = @import("arm7.zig");

const Cpu = arm7.Cpu;
const Handler = *const fn (*Cpu, u32) void;

const PSR_USER_MASK: u32 = 0xF0000000;
const PSR_PRIVILEGE_MASK: u32 = 0x000000CF;
const PSR_STATE_MASK: u32 = 0x00000020;

const THUMB_NOP: u32 = 0x46C0;

var table: [4096]Handler = @splat(&illegal);

pub fn start() void {
    for (0..4096) |index| {
        table[index] = classify(@intCast(index));
    }
}

pub fn execute(cpu: *Cpu, opcode: u32) void {
    table[((opcode >> 16) & 0xFF0) | ((opcode >> 4) & 0x00F)](cpu, opcode);
}

fn classify(index: u32) Handler {
    const high = index >> 4;
    const low = index & 0xF;

    if (high < 0x20) {
        return classify_extension(high, low);
    }
    if (high < 0x40) {
        if (high == 0x30 or high == 0x34) {
            return &illegal;
        }
        if (high == 0x32 or high == 0x36) {
            return &move_to_status_immediate;
        }
        return &data_processing;
    }
    if (high < 0x80) {
        if (high >= 0x60 and low & 1 == 1) {
            return &illegal;
        }
        return &single_data_transfer;
    }
    if (high < 0xA0) {
        return &block_data_transfer;
    }
    if (high < 0xB0) {
        return &branch;
    }
    if (high < 0xC0) {
        return &branch_link;
    }
    if (high < 0xE0) {
        return &illegal;
    }
    if (high < 0xF0) {
        return &illegal;
    }

    return &software_interrupt;
}

fn classify_extension(high: u32, low: u32) Handler {
    if (low == 0x9) {
        if (high < 0x04) {
            return &multiply;
        }
        if (high < 0x08) {
            return &illegal;
        }
        if (high < 0x10) {
            return &multiply_long;
        }
        if (high == 0x10 or high == 0x14) {
            return &swap;
        }
        return &illegal;
    }

    if (low == 0xB or low == 0xD or low == 0xF) {
        if (high & 1 == 0 and low != 0xB) {
            return &illegal;
        }
        return &halfword_data_transfer;
    }

    if (high & 0x19 == 0x10) {
        if (low == 0) {
            if (high == 0x12 or high == 0x16) {
                return &move_to_status_register;
            }
            return &move_from_status;
        }
        if (high == 0x12 and low == 1) {
            return &branch_exchange;
        }
        return &illegal;
    }

    return &data_processing;
}

fn illegal(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_arm(cpu);

    cpu.handlers.illegal(cpu, opcode);

    cpu.cycles = cpu.cycles + cycles;
}

fn shift_operand(cpu: *Cpu, opcode: u32) void {
    if (opcode & 0x02000000 != 0) {
        const rotate = (opcode & 0x00000F00) >> 7;
        const immediate = opcode & 0x000000FF;

        if (rotate == 0) {
            cpu.shifter_operand = immediate;
            cpu.shifter_carry = arm7.get_carry(cpu);
        } else {
            cpu.shifter_operand = arm7.rotate_right(immediate, rotate);
            cpu.shifter_carry = arm7.get_sign(cpu.shifter_operand);
        }
        return;
    }

    const kind = (opcode >> 5) & 3;
    const rm = opcode & 0xF;

    if (opcode & 0x00000010 != 0) {
        const rs = (opcode >> 8) & 0xF;
        cpu.cycles = cpu.cycles + 1;

        var value = cpu.registers[rm];
        if (rm == arm7.REGISTER_PC) {
            value = value +% 4;
        }

        shift_by_register(cpu, kind, value, cpu.registers[rs] & 0xFF);
        return;
    }

    shift_by_immediate(cpu, kind, cpu.registers[rm], (opcode & 0x00000F80) >> 7);
}

fn shift_by_register(cpu: *Cpu, kind: u32, value: u32, shift: u32) void {
    if (shift == 0) {
        cpu.shifter_operand = value;
        cpu.shifter_carry = arm7.get_carry(cpu);
        return;
    }

    if (kind == 0) {
        if (shift < 32) {
            cpu.shifter_operand = value << @intCast(shift);
            cpu.shifter_carry = (value >> @intCast(32 - shift)) & 1;
        } else if (shift == 32) {
            cpu.shifter_operand = 0;
            cpu.shifter_carry = value & 1;
        } else {
            cpu.shifter_operand = 0;
            cpu.shifter_carry = 0;
        }
    } else if (kind == 1) {
        if (shift < 32) {
            cpu.shifter_operand = value >> @intCast(shift);
            cpu.shifter_carry = (value >> @intCast(shift - 1)) & 1;
        } else if (shift == 32) {
            cpu.shifter_operand = 0;
            cpu.shifter_carry = value >> 31;
        } else {
            cpu.shifter_operand = 0;
            cpu.shifter_carry = 0;
        }
    } else if (kind == 2) {
        if (shift < 32) {
            cpu.shifter_operand = arm7.shift_right_arithmetic(value, shift);
            cpu.shifter_carry = (value >> @intCast(shift - 1)) & 1;
        } else if (value >> 31 != 0) {
            cpu.shifter_operand = 0xFFFFFFFF;
            cpu.shifter_carry = 1;
        } else {
            cpu.shifter_operand = 0;
            cpu.shifter_carry = 0;
        }
    } else {
        const rotate = shift & 0x1F;
        if (rotate != 0) {
            cpu.shifter_operand = arm7.rotate_right(value, rotate);
            cpu.shifter_carry = (value >> @intCast(rotate - 1)) & 1;
        } else {
            cpu.shifter_operand = value;
            cpu.shifter_carry = arm7.get_sign(value);
        }
    }
}

fn shift_by_immediate(cpu: *Cpu, kind: u32, value: u32, immediate: u32) void {
    if (kind == 0) {
        if (immediate == 0) {
            cpu.shifter_operand = value;
            cpu.shifter_carry = arm7.get_carry(cpu);
        } else {
            cpu.shifter_operand = value << @intCast(immediate);
            cpu.shifter_carry = (value >> @intCast(32 - immediate)) & 1;
        }
    } else if (kind == 1) {
        if (immediate != 0) {
            cpu.shifter_operand = value >> @intCast(immediate);
            cpu.shifter_carry = (value >> @intCast(immediate - 1)) & 1;
        } else {
            cpu.shifter_operand = 0;
            cpu.shifter_carry = arm7.get_sign(value);
        }
    } else if (kind == 2) {
        if (immediate != 0) {
            cpu.shifter_operand = arm7.shift_right_arithmetic(value, immediate);
            cpu.shifter_carry = (value >> @intCast(immediate - 1)) & 1;
        } else {
            cpu.shifter_carry = arm7.get_sign(value);
            cpu.shifter_operand = 0 -% cpu.shifter_carry;
        }
    } else {
        if (immediate != 0) {
            cpu.shifter_operand = arm7.rotate_right(value, immediate);
            cpu.shifter_carry = (value >> @intCast(immediate - 1)) & 1;
        } else {
            cpu.shifter_operand = (arm7.get_carry(cpu) << 31) | (value >> 1);
            cpu.shifter_carry = value & 1;
        }
    }
}

fn data_processing(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    shift_operand(cpu, opcode);

    const operation = (opcode >> 21) & 0xF;
    const set_flags = opcode & 0x00100000 != 0;
    const rd = (opcode >> 12) & 0xF;
    const rn = (opcode >> 16) & 0xF;

    var n = cpu.registers[rn];
    if (rn == arm7.REGISTER_PC and opcode & 0x02000010 == 0x00000010) {
        n = n +% arm7.WORD_SIZE_ARM;
    }

    const operand = cpu.shifter_operand;
    const carry = arm7.get_carry(cpu);
    const borrow = 1 - carry;
    const writes = operation < 8 or operation > 11;

    var result: u32 = 0;

    switch (operation) {
        0x0, 0x8 => result = n & operand,
        0x1, 0x9 => result = n ^ operand,
        0x2, 0xA => result = n -% operand,
        0x3 => result = operand -% n,
        0x4, 0xB => result = n +% operand,
        0x5 => result = n +% operand +% carry,
        0x6 => result = n -% operand -% borrow,
        0x7 => result = operand -% n -% borrow,
        0xC => result = n | operand,
        0xD => result = operand,
        0xE => result = n & ~operand,
        else => result = ~operand,
    }

    if (writes) {
        cpu.registers[rd] = result;
    }

    if (set_flags) {
        if (rd == arm7.REGISTER_PC and arm7.mode_has_spsr(cpu.cpsr & arm7.PSR_PRIVILEGE)) {
            arm7.restore_cpsr(cpu);
        } else {
            switch (operation) {
                0x2, 0xA => arm7.set_flags_subtraction(cpu, n, operand, result),
                0x3 => arm7.set_flags_subtraction(cpu, operand, n, result),
                0x4, 0x5, 0xB => arm7.set_flags_addition(cpu, n, operand, result),
                0x6 => arm7.set_flags_subtraction_carry(cpu, n, operand, result, borrow),
                0x7 => arm7.set_flags_subtraction_carry(cpu, operand, n, result, borrow),
                else => {
                    arm7.set_flags_neutral(cpu, result);
                    arm7.set_flag(cpu, arm7.PSR_C, cpu.shifter_carry != 0);
                },
            }
        }
    }

    if (writes and rd == arm7.REGISTER_PC) {
        cycles = cycles + arm7.write_pc(cpu);
    }

    cpu.cycles = cpu.cycles + cycles;
}

fn multiply(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    const rd = (opcode >> 16) & 0xF;
    const rn = (opcode >> 12) & 0xF;
    const rs = (opcode >> 8) & 0xF;
    const rm = opcode & 0xF;
    const accumulate = opcode & 0x00200000 != 0;
    const set_flags = opcode & 0x00100000 != 0;

    if (rd != arm7.REGISTER_PC and (!accumulate or rn != arm7.REGISTER_PC)) {
        var wait: i32 = 0;
        if (accumulate) {
            wait = 1;
        }
        cycles = cycles + cpu.memory.stall(cpu, arm7.get_multiply_wait_signed(cpu.registers[rs], wait));

        var result = cpu.registers[rm] *% cpu.registers[rs];
        if (accumulate) {
            result = result +% cpu.registers[rn];
        }
        cpu.registers[rd] = result;

        if (set_flags) {
            arm7.set_flags_neutral(cpu, result);
            arm7.set_flag(cpu, arm7.PSR_C, cpu.shifter_carry != 0);
        }
    }

    cycles = cycles + cpu.memory.active_nonsequential_32 - cpu.memory.active_sequential_32;
    cpu.cycles = cpu.cycles + cycles;
}

fn multiply_long(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    const rd_high = (opcode >> 16) & 0xF;
    const rd_low = (opcode >> 12) & 0xF;
    const rs = (opcode >> 8) & 0xF;
    const rm = opcode & 0xF;
    const signed = opcode & 0x00400000 != 0;
    const accumulate = opcode & 0x00200000 != 0;
    const set_flags = opcode & 0x00100000 != 0;

    if (rd_high != arm7.REGISTER_PC and rd_low != arm7.REGISTER_PC) {
        var wait: i32 = 1;
        if (accumulate) {
            wait = 2;
        }

        var low: u32 = 0;
        var high: u32 = 0;

        if (signed) {
            cycles = cycles + cpu.memory.stall(cpu, arm7.get_multiply_wait_signed(cpu.registers[rs], wait));

            const a: i64 = @as(i32, @bitCast(cpu.registers[rm]));
            const b: i64 = @as(i32, @bitCast(cpu.registers[rs]));
            var product: i64 = a *% b;
            if (accumulate) {
                product = product +% @as(i64, cpu.registers[rd_low]);
            }
            const bits: u64 = @bitCast(product);
            low = @truncate(bits);
            high = @truncate(bits >> 32);
            if (accumulate) {
                high = high +% cpu.registers[rd_high];
            }
        } else {
            cycles = cycles + cpu.memory.stall(cpu, arm7.get_multiply_wait_unsigned(cpu.registers[rs], wait));

            var product: u64 = @as(u64, cpu.registers[rm]) *% @as(u64, cpu.registers[rs]);
            if (accumulate) {
                product = product +% @as(u64, cpu.registers[rd_low]);
            }
            low = @truncate(product);
            high = @truncate(product >> 32);
            if (accumulate) {
                high = high +% cpu.registers[rd_high];
            }
        }

        cpu.registers[rd_low] = low;
        cpu.registers[rd_high] = high;

        if (set_flags) {
            arm7.set_flag(cpu, arm7.PSR_N, arm7.get_sign(high) != 0);
            arm7.set_flag(cpu, arm7.PSR_Z, (high | low) == 0);
        }
    }

    cycles = cycles + cpu.memory.active_nonsequential_32 - cpu.memory.active_sequential_32;
    cpu.cycles = cpu.cycles + cycles;
}

fn get_transfer_offset(cpu: *Cpu, opcode: u32) u32 {
    if (opcode & 0x02000000 == 0) {
        return opcode & 0x00000FFF;
    }

    const rm = opcode & 0xF;
    const value = cpu.registers[rm];
    const immediate = (opcode & 0x00000F80) >> 7;
    const kind = (opcode >> 5) & 3;

    if (kind == 0) {
        return value << @intCast(immediate);
    }
    if (kind == 1) {
        if (immediate == 0) {
            return 0;
        }
        return value >> @intCast(immediate);
    }
    if (kind == 2) {
        if (immediate == 0) {
            return arm7.shift_right_arithmetic(value, 31);
        }
        return arm7.shift_right_arithmetic(value, immediate);
    }
    if (immediate == 0) {
        return (arm7.get_carry(cpu) << 31) | (value >> 1);
    }

    return arm7.rotate_right(value, immediate);
}

fn get_halfword_offset(cpu: *Cpu, opcode: u32) u32 {
    if (opcode & 0x00400000 != 0) {
        return ((opcode & 0x00000F00) >> 4) | (opcode & 0x0000000F);
    }

    return cpu.registers[opcode & 0xF];
}

fn apply_offset(base: u32, offset: u32, up: bool) u32 {
    if (up) {
        return base +% offset;
    }

    return base -% offset;
}

fn write_back(cpu: *Cpu, rn: u32, address: u32, cycles: *i32) void {
    cpu.registers[rn] = address;

    if (rn == arm7.REGISTER_PC) {
        cycles.* = cycles.* + arm7.write_pc_arm(cpu);
    }
}

const TransferKind = enum { word, byte, halfword, signed_byte, signed_halfword };

fn transfer(cpu: *Cpu, opcode: u32, kind: TransferKind, offset: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    const rn = (opcode >> 16) & 0xF;
    const rd = (opcode >> 12) & 0xF;
    const pre = opcode & 0x01000000 != 0;
    const up = opcode & 0x00800000 != 0;
    const write = opcode & 0x00200000 != 0;
    const load = opcode & 0x00100000 != 0;
    const user = !pre and write and (kind == .word or kind == .byte);

    var data = cpu.registers[rd];
    if (rd == arm7.REGISTER_PC) {
        data = data +% arm7.WORD_SIZE_ARM;
    }

    var address = cpu.registers[rn];
    if (pre) {
        address = apply_offset(address, offset, up);
    }

    const writeback_address = apply_offset(cpu.registers[rn], offset, up);
    const writes_back = !pre or write;

    if (load and writes_back) {
        if (pre) {
            write_back(cpu, rn, address, &cycles);
        } else {
            write_back(cpu, rn, writeback_address, &cycles);
        }
    }

    const privilege = cpu.privilege_mode;
    if (user) {
        arm7.set_privilege_mode(cpu, arm7.MODE_USER);
    }

    if (load) {
        var value: u32 = 0;
        switch (kind) {
            .word => value = cpu.memory.load32(cpu, address, &cycles),
            .byte => value = cpu.memory.load8(cpu, address, &cycles),
            .halfword => value = cpu.memory.load16(cpu, address, &cycles),
            .signed_byte => value = arm7.sign_extend_8(cpu.memory.load8(cpu, address, &cycles)),
            .signed_halfword => {
                if (address & 1 != 0) {
                    value = arm7.sign_extend_8(cpu.memory.load16(cpu, address, &cycles));
                } else {
                    value = arm7.sign_extend_16(cpu.memory.load16(cpu, address, &cycles));
                }
            },
        }

        if (user) {
            arm7.set_privilege_mode(cpu, privilege);
        }

        cpu.registers[rd] = value;
        cycles = cycles + cpu.memory.active_nonsequential_32 - cpu.memory.active_sequential_32;

        if (rd == arm7.REGISTER_PC) {
            cycles = cycles + arm7.write_pc_arm(cpu);
        }
    } else {
        switch (kind) {
            .word => cpu.memory.store32(cpu, address, data, &cycles),
            .byte => cpu.memory.store8(cpu, address, data, &cycles),
            else => cpu.memory.store16(cpu, address, data, &cycles),
        }

        if (user) {
            arm7.set_privilege_mode(cpu, privilege);
        }

        cycles = cycles + cpu.memory.active_nonsequential_32 - cpu.memory.active_sequential_32;

        if (writes_back) {
            if (pre) {
                write_back(cpu, rn, address, &cycles);
            } else {
                write_back(cpu, rn, writeback_address, &cycles);
            }
        }
    }

    cpu.cycles = cpu.cycles + cycles;
}

fn single_data_transfer(cpu: *Cpu, opcode: u32) void {
    var kind: TransferKind = .word;
    if (opcode & 0x00400000 != 0) {
        kind = .byte;
    }

    transfer(cpu, opcode, kind, get_transfer_offset(cpu, opcode));
}

fn halfword_data_transfer(cpu: *Cpu, opcode: u32) void {
    const shape = (opcode >> 5) & 3;

    var kind: TransferKind = .halfword;
    if (shape == 2) {
        kind = .signed_byte;
    } else if (shape == 3) {
        kind = .signed_halfword;
    }

    var forced = opcode;
    if (opcode & 0x01000000 == 0) {
        forced = opcode & ~@as(u32, 0x00200000);
    }

    transfer(cpu, forced, kind, get_halfword_offset(cpu, opcode));
}

fn block_data_transfer(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    const rn = (opcode >> 16) & 0xF;
    const list = opcode & 0x0000FFFF;
    const pre = opcode & 0x01000000 != 0;
    const up = opcode & 0x00800000 != 0;
    const user = opcode & 0x00400000 != 0;
    const write = opcode & 0x00200000 != 0;
    const load = opcode & 0x00100000 != 0;

    var direction: arm7.Direction = .increment_after;
    if (pre and up) {
        direction = .increment_before;
    } else if (!pre and !up) {
        direction = .decrement_after;
    } else if (pre and !up) {
        direction = .decrement_before;
    }

    var address = cpu.registers[rn];
    const privilege = cpu.privilege_mode;
    const switches_bank = user and (!load or (list & 0x8000 == 0 and list != 0));

    if (switches_bank) {
        arm7.set_privilege_mode(cpu, arm7.MODE_SYSTEM);
    }

    if (load) {
        address = cpu.memory.load_multiple(cpu, address, list, direction, &cycles);

        if (write and (@as(u32, 1) << @intCast(rn)) & list == 0) {
            cpu.registers[rn] = address;
        }
    } else {
        address = cpu.memory.store_multiple(cpu, address, list, direction, &cycles);

        if (write) {
            cpu.registers[rn] = address;
        }
    }

    if (switches_bank) {
        arm7.set_privilege_mode(cpu, privilege);
    } else if (user and load and arm7.mode_has_spsr(cpu.cpsr & arm7.PSR_PRIVILEGE)) {
        arm7.restore_cpsr(cpu);
    }

    cycles = cycles + cpu.memory.active_nonsequential_32 - cpu.memory.active_sequential_32;

    if (load and (list & 0x8000 != 0 or list == 0)) {
        cycles = cycles + arm7.write_pc(cpu);
    }

    cpu.cycles = cpu.cycles + cycles;
}

fn swap(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    const rm = opcode & 0xF;
    const rd = (opcode >> 12) & 0xF;
    const rn = (opcode >> 16) & 0xF;
    const byte = opcode & 0x00400000 != 0;

    if (byte) {
        const data = cpu.memory.load8(cpu, cpu.registers[rn], &cycles);
        cpu.memory.store8(cpu, cpu.registers[rn], cpu.registers[rm], &cycles);
        cpu.registers[rd] = data;
    } else {
        const data = cpu.memory.load32(cpu, cpu.registers[rn], &cycles);
        cpu.memory.store32(cpu, cpu.registers[rn], cpu.registers[rm], &cycles);
        cpu.registers[rd] = data;
    }

    cpu.cycles = cpu.cycles + cycles;
}

fn get_branch_offset(opcode: u32) u32 {
    return arm7.shift_right_arithmetic(opcode << 8, 6);
}

fn branch(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    cpu.registers[arm7.REGISTER_PC] = cpu.registers[arm7.REGISTER_PC] +% get_branch_offset(opcode);
    cycles = cycles + arm7.write_pc_arm(cpu);

    cpu.cycles = cpu.cycles + cycles;
}

fn branch_link(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    cpu.registers[arm7.REGISTER_LR] = cpu.registers[arm7.REGISTER_PC] -% arm7.WORD_SIZE_ARM;
    cpu.registers[arm7.REGISTER_PC] = cpu.registers[arm7.REGISTER_PC] +% get_branch_offset(opcode);
    cycles = cycles + arm7.write_pc_arm(cpu);

    cpu.cycles = cpu.cycles + cycles;
}

fn branch_exchange(cpu: *Cpu, opcode: u32) void {
    var cycles = arm7.get_prefetch_cycles_arm(cpu);

    const rm = opcode & 0xF;
    const target = cpu.registers[rm];

    if (target & 1 != 0) {
        arm7.set_execution_mode(cpu, .thumb);
    } else {
        arm7.set_execution_mode(cpu, .arm);
    }

    cpu.registers[arm7.REGISTER_PC] = target & 0xFFFFFFFE;
    cycles = cycles + arm7.write_pc(cpu);

    cpu.cycles = cpu.cycles + cycles;
}

fn move_from_status(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_arm(cpu);
    const rd = (opcode >> 12) & 0xF;

    if (opcode & 0x00400000 != 0) {
        cpu.registers[rd] = cpu.spsr;
    } else {
        cpu.registers[rd] = cpu.cpsr;
    }

    cpu.cycles = cpu.cycles + cycles;
}

fn get_status_mask(opcode: u32) u32 {
    var mask: u32 = 0;

    if (opcode & 0x00010000 != 0) {
        mask = mask | 0x000000FF;
    }
    if (opcode & 0x00080000 != 0) {
        mask = mask | 0xFF000000;
    }

    return mask;
}

fn move_to_status(cpu: *Cpu, opcode: u32, operand: u32) void {
    const cycles = arm7.get_prefetch_cycles_arm(cpu);
    const mask = get_status_mask(opcode);

    if (opcode & 0x00400000 != 0) {
        const saved_mask = mask & (PSR_USER_MASK | PSR_PRIVILEGE_MASK | PSR_STATE_MASK);
        cpu.spsr = (cpu.spsr & ~saved_mask) | (operand & saved_mask) | 0x00000010;
        cpu.cycles = cpu.cycles + cycles;
        return;
    }

    if (mask & PSR_USER_MASK != 0) {
        cpu.cpsr = (cpu.cpsr & ~PSR_USER_MASK) | (operand & PSR_USER_MASK);
    }
    if (mask & PSR_STATE_MASK != 0) {
        cpu.cpsr = (cpu.cpsr & ~PSR_STATE_MASK) | (operand & PSR_STATE_MASK);
    }
    if (cpu.privilege_mode != arm7.MODE_USER and mask & PSR_PRIVILEGE_MASK != 0) {
        arm7.set_privilege_mode(cpu, (operand & 0x0000000F) | 0x00000010);
        cpu.cpsr = (cpu.cpsr & ~PSR_PRIVILEGE_MASK) | (operand & PSR_PRIVILEGE_MASK);
    }

    arm7.read_cpsr(cpu);

    if (cpu.execution_mode == .thumb) {
        cpu.prefetch[0] = THUMB_NOP;
        cpu.prefetch[1] = cpu.prefetch[1] & 0xFFFF;
        cpu.registers[arm7.REGISTER_PC] = cpu.registers[arm7.REGISTER_PC] +% arm7.WORD_SIZE_THUMB;
    } else {
        const pc = cpu.registers[arm7.REGISTER_PC];
        cpu.prefetch[0] = arm7.load_region_32(cpu, (pc -% arm7.WORD_SIZE_ARM) & cpu.memory.active_mask);
        cpu.prefetch[1] = arm7.load_region_32(cpu, pc & cpu.memory.active_mask);
    }

    cpu.cycles = cpu.cycles + cycles;
}

fn move_to_status_register(cpu: *Cpu, opcode: u32) void {
    move_to_status(cpu, opcode, cpu.registers[opcode & 0xF]);
}

fn move_to_status_immediate(cpu: *Cpu, opcode: u32) void {
    const rotate = (opcode & 0x00000F00) >> 7;
    move_to_status(cpu, opcode, arm7.rotate_right(opcode & 0x000000FF, rotate));
}

fn software_interrupt(cpu: *Cpu, opcode: u32) void {
    const cycles = arm7.get_prefetch_cycles_arm(cpu);

    cpu.handlers.software_interrupt_32(cpu, opcode & 0xFFFFFF);

    cpu.cycles = cpu.cycles + cycles;
}
