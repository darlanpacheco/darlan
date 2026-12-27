const std = @import("std");
const arm = @import("arm.zig");
const thumb = @import("thumb.zig");

pub const REGISTER_SP: u32 = 13;
pub const REGISTER_LR: u32 = 14;
pub const REGISTER_PC: u32 = 15;

pub const MODE_USER: u32 = 0x10;
pub const MODE_FIQ: u32 = 0x11;
pub const MODE_IRQ: u32 = 0x12;
pub const MODE_SUPERVISOR: u32 = 0x13;
pub const MODE_ABORT: u32 = 0x17;
pub const MODE_UNDEFINED: u32 = 0x1B;
pub const MODE_SYSTEM: u32 = 0x1F;

pub const WORD_SIZE_ARM: u32 = 4;
pub const WORD_SIZE_THUMB: u32 = 2;

pub const VECTOR_UNDEFINED: u32 = 0x04;
pub const VECTOR_SWI: u32 = 0x08;
pub const VECTOR_IRQ: u32 = 0x18;

pub const BANK_NONE: u32 = 0;
pub const BANK_FIQ: u32 = 1;
pub const BANK_IRQ: u32 = 2;
pub const BANK_SUPERVISOR: u32 = 3;
pub const BANK_ABORT: u32 = 4;
pub const BANK_UNDEFINED: u32 = 5;

pub const PSR_N: u32 = 0x80000000;
pub const PSR_Z: u32 = 0x40000000;
pub const PSR_C: u32 = 0x20000000;
pub const PSR_V: u32 = 0x10000000;
pub const PSR_I: u32 = 0x00000080;
pub const PSR_F: u32 = 0x00000040;
pub const PSR_T: u32 = 0x00000020;
pub const PSR_PRIVILEGE: u32 = 0x0000001F;

pub const ExecutionMode = enum { arm, thumb };

pub const Direction = enum(u32) {
    increment_after = 0,
    increment_before = 1,
    decrement_after = 2,
    decrement_before = 3,
};

pub const Memory = struct {
    load32: *const fn (*Cpu, u32, *i32) u32,
    load16: *const fn (*Cpu, u32, *i32) u32,
    load8: *const fn (*Cpu, u32, *i32) u32,
    store32: *const fn (*Cpu, u32, u32, *i32) void,
    store16: *const fn (*Cpu, u32, u32, *i32) void,
    store8: *const fn (*Cpu, u32, u32, *i32) void,
    load_multiple: *const fn (*Cpu, u32, u32, Direction, *i32) u32,
    store_multiple: *const fn (*Cpu, u32, u32, Direction, *i32) u32,
    stall: *const fn (*Cpu, i32) i32,
    set_active_region: *const fn (*Cpu, u32) void,
    active_region: [*]const u8,
    active_mask: u32,
    active_sequential_32: i32,
    active_sequential_16: i32,
    active_nonsequential_32: i32,
    active_nonsequential_16: i32,
};

pub const Handlers = struct {
    reset: *const fn (*Cpu) void,
    process_events: *const fn (*Cpu) void,
    software_interrupt_16: *const fn (*Cpu, u32) void,
    software_interrupt_32: *const fn (*Cpu, u32) void,
    illegal: *const fn (*Cpu, u32) void,
    read_cpsr: *const fn (*Cpu) void,
};

pub const Cpu = struct {
    registers: [16]u32 = @splat(0),
    cpsr: u32 = 0,
    spsr: u32 = 0,
    cycles: i32 = 0,
    next_event: i32 = 0,
    halted: bool = false,
    banked_registers: [6][7]u32 = @splat(@splat(0)),
    banked_spsrs: [6]u32 = @splat(0),
    shifter_operand: u32 = 0,
    shifter_carry: u32 = 0,
    prefetch: [2]u32 = .{ 0, 0 },
    execution_mode: ExecutionMode = .arm,
    privilege_mode: u32 = MODE_SYSTEM,
    idle_busy: bool = true,
    idle_pc: u32 = 0,
    idle_cpsr: u32 = 0,
    idle_cycles: i32 = 0,
    idle_period: i32 = 0,
    idle_registers: [16]u32 = @splat(0),
    memory: Memory,
    handlers: Handlers,
};

const condition_table = [16]u16{
    0xF0F0, 0x0F0F, 0xCCCC, 0x3333, 0xFF00, 0x00FF, 0xAAAA, 0x5555,
    0x0C0C, 0xF3F3, 0xAA55, 0x55AA, 0x0A05, 0xF5FA, 0xFFFF, 0x0000,
};

const steps_maximum = std.math.maxInt(usize);

pub fn start() void {
    arm.start();
    thumb.start();
}

pub fn reset(cpu: *Cpu) void {
    cpu.registers = @splat(0);
    cpu.banked_registers = @splat(@splat(0));
    cpu.banked_spsrs = @splat(0);

    cpu.privilege_mode = MODE_SYSTEM;
    cpu.cpsr = MODE_SYSTEM;
    cpu.spsr = 0;

    cpu.shifter_operand = 0;
    cpu.shifter_carry = 0;

    cpu.execution_mode = .thumb;
    set_execution_mode(cpu, .arm);
    _ = write_pc_arm(cpu);

    cpu.cycles = 0;
    cpu.next_event = 0;
    cpu.halted = false;
    cpu.idle_busy = true;

    cpu.handlers.reset(cpu);
}

pub fn run_loop(cpu: *Cpu) void {
    for (0..steps_maximum) |_| {
        if (cpu.cycles >= cpu.next_event) {
            break;
        }

        if (cpu.execution_mode == .thumb) {
            step_thumb(cpu);
        } else {
            step_arm(cpu);
        }
    }

    cpu.idle_busy = true;
    cpu.handlers.process_events(cpu);
}

// A loop that stores nothing and comes back to the same registers only changes when an event does,
// so whole passes are skipped up to the next one.
pub fn skip_idle_loop(cpu: *Cpu) void {
    if (cpu.idle_busy or cpu.registers[REGISTER_PC] != cpu.idle_pc or cpu.cpsr != cpu.idle_cpsr or !std.mem.eql(u32, &cpu.registers, &cpu.idle_registers)) {
        cpu.idle_busy = false;
        cpu.idle_pc = cpu.registers[REGISTER_PC];
        cpu.idle_cpsr = cpu.cpsr;
        cpu.idle_registers = cpu.registers;
        cpu.idle_cycles = cpu.cycles;
        cpu.idle_period = 0;
        return;
    }
    const period = cpu.cycles - cpu.idle_cycles;
    if (period > 0 and period == cpu.idle_period) {
        const left = cpu.next_event - cpu.cycles;
        if (left > period) {
            cpu.cycles += @divTrunc(left - 1, period) * period;
        }
    }
    cpu.idle_period = period;
    cpu.idle_cycles = cpu.cycles;
}

pub fn run(cpu: *Cpu) void {
    process_pending_events(cpu);

    if (cpu.execution_mode == .thumb) {
        step_thumb(cpu);
    } else {
        step_arm(cpu);
    }

    process_pending_events(cpu);
}

fn process_pending_events(cpu: *Cpu) void {
    for (0..steps_maximum) |_| {
        if (cpu.cycles < cpu.next_event) {
            break;
        }

        cpu.handlers.process_events(cpu);
    }
}

fn step_arm(cpu: *Cpu) void {
    const opcode = cpu.prefetch[0];
    cpu.prefetch[0] = cpu.prefetch[1];
    cpu.registers[REGISTER_PC] = cpu.registers[REGISTER_PC] +% WORD_SIZE_ARM;
    cpu.prefetch[1] = load_region_32(cpu, cpu.registers[REGISTER_PC] & cpu.memory.active_mask);

    const condition = opcode >> 28;
    if (condition != 0xE) {
        const flags: u4 = @intCast(cpu.cpsr >> 28);
        if ((condition_table[condition] >> flags) & 1 == 0) {
            cpu.cycles = cpu.cycles + get_prefetch_cycles_arm(cpu);
            return;
        }
    }

    arm.execute(cpu, opcode);
}

fn step_thumb(cpu: *Cpu) void {
    const opcode = cpu.prefetch[0];
    cpu.prefetch[0] = cpu.prefetch[1];
    cpu.registers[REGISTER_PC] = cpu.registers[REGISTER_PC] +% WORD_SIZE_THUMB;
    cpu.prefetch[1] = load_region_16(cpu, cpu.registers[REGISTER_PC] & cpu.memory.active_mask);

    thumb.execute(cpu, opcode);
}

pub fn get_prefetch_cycles_arm(cpu: *const Cpu) i32 {
    return 1 + cpu.memory.active_sequential_32;
}

pub fn get_prefetch_cycles_thumb(cpu: *const Cpu) i32 {
    return 1 + cpu.memory.active_sequential_16;
}

pub fn load_region_32(cpu: *const Cpu, offset: u32) u32 {
    const bytes = cpu.memory.active_region + offset;
    return @as(u32, bytes[0]) | (@as(u32, bytes[1]) << 8) | (@as(u32, bytes[2]) << 16) | (@as(u32, bytes[3]) << 24);
}

pub fn load_region_16(cpu: *const Cpu, offset: u32) u32 {
    const bytes = cpu.memory.active_region + offset;
    return @as(u32, bytes[0]) | (@as(u32, bytes[1]) << 8);
}

pub fn write_pc_arm(cpu: *Cpu) i32 {
    var pc = cpu.registers[REGISTER_PC] & ~@as(u32, 1);
    cpu.memory.set_active_region(cpu, pc);
    cpu.prefetch[0] = load_region_32(cpu, pc & cpu.memory.active_mask);
    pc = pc +% WORD_SIZE_ARM;
    cpu.prefetch[1] = load_region_32(cpu, pc & cpu.memory.active_mask);
    cpu.registers[REGISTER_PC] = pc;

    return 2 + cpu.memory.active_nonsequential_32 + cpu.memory.active_sequential_32;
}

pub fn write_pc_thumb(cpu: *Cpu) i32 {
    var pc = cpu.registers[REGISTER_PC] & ~@as(u32, 1);
    cpu.memory.set_active_region(cpu, pc);
    cpu.prefetch[0] = load_region_16(cpu, pc & cpu.memory.active_mask);
    pc = pc +% WORD_SIZE_THUMB;
    cpu.prefetch[1] = load_region_16(cpu, pc & cpu.memory.active_mask);
    cpu.registers[REGISTER_PC] = pc;

    return 2 + cpu.memory.active_nonsequential_16 + cpu.memory.active_sequential_16;
}

pub fn write_pc(cpu: *Cpu) i32 {
    if (cpu.execution_mode == .thumb) {
        return write_pc_thumb(cpu);
    }

    return write_pc_arm(cpu);
}

pub fn get_flag(cpu: *const Cpu, flag: u32) bool {
    return cpu.cpsr & flag != 0;
}

pub fn get_carry(cpu: *const Cpu) u32 {
    return (cpu.cpsr >> 29) & 1;
}

pub fn set_flag(cpu: *Cpu, flag: u32, value: bool) void {
    if (value) {
        cpu.cpsr = cpu.cpsr | flag;
    } else {
        cpu.cpsr = cpu.cpsr & ~flag;
    }
}

pub fn mode_has_spsr(mode: u32) bool {
    return mode != MODE_SYSTEM and mode != MODE_USER;
}

pub fn set_execution_mode(cpu: *Cpu, mode: ExecutionMode) void {
    if (mode == cpu.execution_mode) {
        return;
    }

    cpu.execution_mode = mode;

    if (mode == .arm) {
        set_flag(cpu, PSR_T, false);
        cpu.memory.active_mask = cpu.memory.active_mask & ~@as(u32, 2);
    } else {
        set_flag(cpu, PSR_T, true);
        cpu.memory.active_mask = cpu.memory.active_mask | 2;
    }

    cpu.next_event = cpu.cycles;
}

pub fn read_cpsr(cpu: *Cpu) void {
    if (get_flag(cpu, PSR_T)) {
        set_execution_mode(cpu, .thumb);
    } else {
        set_execution_mode(cpu, .arm);
    }

    set_privilege_mode(cpu, cpu.cpsr & PSR_PRIVILEGE);
    cpu.handlers.read_cpsr(cpu);
}

pub fn restore_cpsr(cpu: *Cpu) void {
    cpu.cpsr = cpu.spsr;
    read_cpsr(cpu);
}

fn select_bank(mode: u32) u32 {
    if (mode == MODE_FIQ) {
        return BANK_FIQ;
    }
    if (mode == MODE_IRQ) {
        return BANK_IRQ;
    }
    if (mode == MODE_SUPERVISOR) {
        return BANK_SUPERVISOR;
    }
    if (mode == MODE_ABORT) {
        return BANK_ABORT;
    }
    if (mode == MODE_UNDEFINED) {
        return BANK_UNDEFINED;
    }

    return BANK_NONE;
}

pub fn set_privilege_mode(cpu: *Cpu, mode: u32) void {
    if (mode == cpu.privilege_mode) {
        return;
    }

    const new_bank = select_bank(mode);
    const old_bank = select_bank(cpu.privilege_mode);

    if (new_bank != old_bank) {
        if (mode == MODE_FIQ or cpu.privilege_mode == MODE_FIQ) {
            const old_fiq: usize = @intFromBool(old_bank == BANK_FIQ);
            const new_fiq: usize = @intFromBool(new_bank == BANK_FIQ);

            for (0..5) |index| {
                cpu.banked_registers[old_fiq][index + 2] = cpu.registers[index + 8];
            }
            for (0..5) |index| {
                cpu.registers[index + 8] = cpu.banked_registers[new_fiq][index + 2];
            }
        }

        cpu.banked_registers[old_bank][0] = cpu.registers[REGISTER_SP];
        cpu.banked_registers[old_bank][1] = cpu.registers[REGISTER_LR];
        cpu.registers[REGISTER_SP] = cpu.banked_registers[new_bank][0];
        cpu.registers[REGISTER_LR] = cpu.banked_registers[new_bank][1];

        cpu.banked_spsrs[old_bank] = cpu.spsr;
        cpu.spsr = cpu.banked_spsrs[new_bank];
    }

    cpu.privilege_mode = mode;
}

fn enter_exception(cpu: *Cpu, mode: u32, vector: u32, return_offset: u32) void {
    const cpsr = cpu.cpsr;

    set_privilege_mode(cpu, mode);
    cpu.cpsr = (cpu.cpsr & ~PSR_PRIVILEGE) | mode;
    cpu.registers[REGISTER_LR] = cpu.registers[REGISTER_PC] +% return_offset;
    cpu.registers[REGISTER_PC] = vector;
    set_execution_mode(cpu, .arm);
    cpu.cycles = cpu.cycles + write_pc_arm(cpu);
    cpu.spsr = cpsr;
    set_flag(cpu, PSR_I, true);
}

fn get_instruction_width(cpu: *const Cpu) u32 {
    if (cpu.execution_mode == .thumb) {
        return WORD_SIZE_THUMB;
    }

    return WORD_SIZE_ARM;
}

pub fn raise_irq(cpu: *Cpu) void {
    if (get_flag(cpu, PSR_I)) {
        return;
    }

    const width = get_instruction_width(cpu);
    enter_exception(cpu, MODE_IRQ, VECTOR_IRQ, WORD_SIZE_ARM -% width);
    cpu.halted = false;
}

pub fn raise_software_interrupt(cpu: *Cpu) void {
    const width = get_instruction_width(cpu);
    enter_exception(cpu, MODE_SUPERVISOR, VECTOR_SWI, 0 -% width);
}

pub fn raise_undefined(cpu: *Cpu) void {
    const width = get_instruction_width(cpu);
    enter_exception(cpu, MODE_UNDEFINED, VECTOR_UNDEFINED, 0 -% width);
}

pub fn test_condition(cpu: *const Cpu, condition: u32) bool {
    const flags: u4 = @intCast(cpu.cpsr >> 28);
    return (condition_table[condition & 0xF] >> flags) & 1 != 0;
}

pub fn rotate_right(value: u32, amount: u32) u32 {
    const rotation: u5 = @intCast(amount & 31);
    if (rotation == 0) {
        return value;
    }

    const inverse: u5 = @intCast(32 - @as(u32, rotation));
    return (value >> rotation) | (value << inverse);
}

pub fn get_sign(value: u32) u32 {
    return value >> 31;
}

pub fn get_carry_from(m: u32, n: u32, d: u32) bool {
    return (m >> 31) + (n >> 31) > (d >> 31);
}

pub fn get_borrow_from(m: u32, n: u32) bool {
    return m >= n;
}

pub fn get_borrow_from_carry(m: u32, n: u32, carry: u32) bool {
    return @as(u64, m) >= @as(u64, n) + @as(u64, carry);
}

pub fn get_overflow_addition(m: u32, n: u32, d: u32) bool {
    return get_sign(m ^ n) == 0 and get_sign(m ^ d) != 0;
}

pub fn get_overflow_subtraction(m: u32, n: u32, d: u32) bool {
    return get_sign(m ^ n) != 0 and get_sign(m ^ d) != 0;
}

pub fn set_flags_addition(cpu: *Cpu, m: u32, n: u32, d: u32) void {
    cpu.cpsr = cpu.cpsr & 0x00FFFFFF;
    set_flag(cpu, PSR_N, get_sign(d) != 0);
    set_flag(cpu, PSR_Z, d == 0);
    set_flag(cpu, PSR_C, get_carry_from(m, n, d));
    set_flag(cpu, PSR_V, get_overflow_addition(m, n, d));
}

pub fn set_flags_subtraction(cpu: *Cpu, m: u32, n: u32, d: u32) void {
    cpu.cpsr = cpu.cpsr & 0x00FFFFFF;
    set_flag(cpu, PSR_N, get_sign(d) != 0);
    set_flag(cpu, PSR_Z, d == 0);
    set_flag(cpu, PSR_C, get_borrow_from(m, n));
    set_flag(cpu, PSR_V, get_overflow_subtraction(m, n, d));
}

pub fn set_flags_subtraction_carry(cpu: *Cpu, m: u32, n: u32, d: u32, carry: u32) void {
    set_flag(cpu, PSR_N, get_sign(d) != 0);
    set_flag(cpu, PSR_Z, d == 0);
    set_flag(cpu, PSR_C, get_borrow_from_carry(m, n, carry));
    set_flag(cpu, PSR_V, get_overflow_subtraction(m, n, d));
}

pub fn set_flags_neutral(cpu: *Cpu, d: u32) void {
    set_flag(cpu, PSR_N, get_sign(d) != 0);
    set_flag(cpu, PSR_Z, d == 0);
}

pub fn get_multiply_wait_signed(value: u32, wait: i32) i32 {
    if (value & 0xFFFFFF00 == 0xFFFFFF00 or value & 0xFFFFFF00 == 0) {
        return wait + 1;
    }
    if (value & 0xFFFF0000 == 0xFFFF0000 or value & 0xFFFF0000 == 0) {
        return wait + 2;
    }
    if (value & 0xFF000000 == 0xFF000000 or value & 0xFF000000 == 0) {
        return wait + 3;
    }

    return wait + 4;
}

pub fn get_multiply_wait_unsigned(value: u32, wait: i32) i32 {
    if (value & 0xFFFFFF00 == 0) {
        return wait + 1;
    }
    if (value & 0xFFFF0000 == 0) {
        return wait + 2;
    }
    if (value & 0xFF000000 == 0) {
        return wait + 3;
    }

    return wait + 4;
}

pub fn sign_extend_8(value: u32) u32 {
    const byte: i8 = @bitCast(@as(u8, @truncate(value)));
    return @bitCast(@as(i32, byte));
}

pub fn sign_extend_16(value: u32) u32 {
    const half: i16 = @bitCast(@as(u16, @truncate(value)));
    return @bitCast(@as(i32, half));
}

pub fn shift_right_arithmetic(value: u32, amount: u32) u32 {
    const signed: i32 = @bitCast(value);
    const shift: u5 = @intCast(amount);
    return @bitCast(signed >> shift);
}
