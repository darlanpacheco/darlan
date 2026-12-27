const std = @import("std");
const arm7 = @import("cpu.zig").arm7;
const timing = @import("timing.zig");
const memory = @import("memory.zig");
const io = @import("io.zig");
const video = @import("video.zig");
const audio = @import("audio.zig");
const timer = @import("timer.zig");
const sio = @import("sio.zig");
const bios = @import("bios.zig");
const bios_data = @import("bios_data.zig");
const savedata = @import("savedata.zig");

pub const FREQUENCY: i32 = 0x1000000;

pub const IRQ_VBLANK: u5 = 0x0;
pub const IRQ_HBLANK: u5 = 0x1;
pub const IRQ_VCOUNTER: u5 = 0x2;
pub const IRQ_TIMER0: u5 = 0x3;
pub const IRQ_SIO: u5 = 0x7;
pub const IRQ_DMA0: u5 = 0x8;
pub const IRQ_KEYPAD: u5 = 0xC;
pub const IRQ_GAMEPAK: u5 = 0xD;

const IRQ_DELAY: i32 = 7;

const SP_BASE_SYSTEM: u32 = 0x03007F00;
const SP_BASE_IRQ: u32 = 0x03007FA0;
const SP_BASE_SUPERVISOR: u32 = 0x03007FE0;

const WII_U_OPCODE_MASK: u32 = 0xFFC0;
const WII_U_OPCODE: u32 = 0xE800;

pub var cpu: arm7.Cpu = .{
    .memory = undefined,
    .handlers = .{
        .reset = &on_reset,
        .process_events = &process_events,
        .software_interrupt_16 = &bios.software_interrupt_16,
        .software_interrupt_32 = &bios.software_interrupt_32,
        .illegal = &on_illegal,
        .read_cpsr = &on_read_cpsr,
    },
};

pub var timing_state: timing.Timing = .{
    .relative_cycles = &cpu.cycles,
    .next_event = &cpu.next_event,
};

pub var bus: u32 = 0;
pub var performing_dma: u32 = 0;
pub var dma_pc: u32 = 0;
pub var cpu_blocked: bool = false;
pub var early_exit: bool = false;
pub var keys_active: u32 = 0;
pub var keys_last: u32 = 0x400;
pub var bios_stall: u32 = 0;

var irq_event: timing.Event = .{ .callback = &trigger_irq, .priority = 0 };

pub fn start() void {
    bios_data.start();
    arm7.start();
    memory.start();
    cpu.memory = memory.get_cpu_memory();
    video.start();
    audio.start();
}

pub fn shutdown() void {
    memory.stop();
}

pub fn reset() void {
    arm7.reset(&cpu);
    timing.interrupt(&timing_state);
}

fn on_reset(target: *arm7.Cpu) void {
    arm7.set_privilege_mode(target, arm7.MODE_IRQ);
    target.registers[arm7.REGISTER_SP] = SP_BASE_IRQ;
    arm7.set_privilege_mode(target, arm7.MODE_SUPERVISOR);
    target.registers[arm7.REGISTER_SP] = SP_BASE_SUPERVISOR;
    arm7.set_privilege_mode(target, arm7.MODE_SYSTEM);
    target.registers[arm7.REGISTER_SP] = SP_BASE_SYSTEM;

    cpu_blocked = false;
    early_exit = false;
    dma_pc = 0;
    bios_stall = 0;
    keys_last = 0x400;

    timing.clear(&timing_state);
    memory.reset();
    video.reset();
    audio.reset();
    io.reset();
    timer.reset();
    sio.reset();
}

fn process_events(target: *arm7.Cpu) void {
    bus = target.prefetch[1];
    if (target.execution_mode == .thumb) {
        bus = bus | (target.prefetch[1] << 16);
    }

    var next_event = target.next_event;

    for (0..std.math.maxInt(usize)) |_| {
        if (target.cycles < next_event) {
            break;
        }

        target.next_event = std.math.maxInt(i32);
        next_event = 0;

        for (0..std.math.maxInt(usize)) |_| {
            const cycles = target.cycles;
            target.cycles = 0;

            var ticked = cycles;
            if (cycles < next_event) {
                ticked = next_event;
            }

            next_event = timing.tick(&timing_state, ticked);

            if (!cpu_blocked or early_exit) {
                break;
            }
        }

        target.next_event = next_event;

        if (target.halted) {
            target.cycles = next_event;
            if (io.registers[io.REG_IME] == 0 or io.registers[io.REG_IE] == 0) {
                break;
            }
        }

        if (early_exit) {
            break;
        }
    }

    early_exit = false;

    if (cpu_blocked) {
        target.cycles = target.next_event;
    }
}

pub fn raise_irq(irq: u5, cycles_late: u32) void {
    io.registers[io.REG_IF] = io.registers[io.REG_IF] | (@as(u32, 1) << irq);
    test_irq(cycles_late);
}

pub fn test_irq(cycles_late: u32) void {
    if (io.registers[io.REG_IE] & io.registers[io.REG_IF] == 0) {
        return;
    }

    if (!timing.is_scheduled(&timing_state, &irq_event)) {
        timing.schedule(&timing_state, &irq_event, IRQ_DELAY -% @as(i32, @bitCast(cycles_late)));
    }
}

fn on_read_cpsr(_: *arm7.Cpu) void {
    test_irq(0);
}

fn on_illegal(target: *arm7.Cpu, opcode: u32) void {
    if (target.execution_mode == .thumb and opcode & WII_U_OPCODE_MASK == WII_U_OPCODE) {
        return;
    }

    arm7.raise_undefined(target);
}

fn trigger_irq(_: *timing.Timing, _: ?*anyopaque, _: u32) void {
    cpu.halted = false;

    if (io.registers[io.REG_IE] & io.registers[io.REG_IF] == 0) {
        return;
    }

    if (io.registers[io.REG_IME] != 0 and !arm7.get_flag(&cpu, arm7.PSR_I)) {
        arm7.raise_irq(&cpu);
    }
}

pub fn halt() void {
    cpu.next_event = cpu.cycles;
    cpu.halted = true;
}

pub fn stop() void {
    cpu.next_event = cpu.cycles;
}

pub fn interrupt() void {
    early_exit = true;
    timing.interrupt(&timing_state);
}

pub fn set_keys(keys: u32) void {
    keys_active = keys & 0x3FF;
}

pub fn test_keypad_irq() void {
    const keycnt_register = io.registers[io.REG_KEYCNT];
    if (keycnt_register & 0x4000 == 0) {
        return;
    }

    const previous = keys_last;
    keys_last = keys_active;

    const all = keycnt_register & 0x8000 != 0;
    const keycnt = keycnt_register & 0x3FF;

    if (all and keycnt == (keys_active & keycnt)) {
        if (previous == keys_active) {
            return;
        }
        raise_irq(IRQ_KEYPAD, 0);
    } else if (!all and keys_active & keycnt != 0) {
        raise_irq(IRQ_KEYPAD, 0);
    } else {
        keys_last = 0x400;
    }
}

pub fn frame_started() void {
    test_keypad_irq();
}

pub fn frame_ended() void {
    savedata.clean(video.frame_counter);
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &bus,
        &performing_dma,
        &dma_pc,
        &cpu_blocked,
        &early_exit,
        &keys_active,
        &keys_last,
        &bios_stall,
    });
}

pub fn scheduled_event() *timing.Event {
    return &irq_event;
}
