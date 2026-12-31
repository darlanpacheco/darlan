const std = @import("std");
const state = @import("state.zig");
const integer = @import("integer.zig");
const shift = @import("shift.zig");
const misc = @import("misc.zig");

pub const Cpu = state.Cpu;
pub const Bus = state.Bus;
pub const AUTOVECTOR = state.AUTOVECTOR;
pub const SPURIOUS = state.SPURIOUS;

pub const init = state.init;
pub const reset = state.reset;
pub const set_irq = state.set_irq;
pub const get_sr = state.get_sr;
pub const set_sr = state.set_sr;

pub fn step(cpu: *Cpu) void {
    if (state.check_interrupt(cpu)) {
        return;
    }
    if (cpu.stopped) {
        cpu.cycles = 0;
        return;
    }
    cpu.previous_pc = cpu.pc;
    const op = state.fetch16(cpu);
    switch (op >> 12) {
        0 => integer.group0(cpu, op),
        1, 2, 3 => misc.move(cpu, op),
        4 => misc.group_4(cpu, op),
        5 => integer.group5(cpu, op),
        6 => misc.group_6(cpu, op),
        7 => misc.group_7(cpu, op),
        8 => integer.group8(cpu, op),
        9 => integer.group9(cpu, op),
        10 => misc.line_a(cpu),
        11 => integer.group_b(cpu, op),
        12 => integer.group_c(cpu, op),
        13 => integer.group_d(cpu, op),
        14 => shift.group_e(cpu, op),
        else => misc.line_f(cpu),
    }
}

pub fn run(cpu: *Cpu, cycles: i32) i32 {
    cpu.cycles = cycles;
    for (0..std.math.maxInt(usize)) |_| {
        if (cpu.cycles <= 0) {
            break;
        }
        step(cpu);
    }
    return cycles - cpu.cycles;
}
