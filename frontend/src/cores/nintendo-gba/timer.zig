const gba = @import("gba.zig");
const io = @import("io.zig");
const audio = @import("audio.zig");
const timing = @import("timing.zig");

const prescale_table = [4]u32{ 0, 6, 8, 10 };

const Timer = struct {
    reload: u32 = 0,
    last_event: i32 = 0,
    prescale_bits: u32 = 0,
    count_up: bool = false,
    do_irq: bool = false,
    enabled: bool = false,
};

var timers: [4]Timer = @splat(.{});

var events: [4]timing.Event = .{
    .{ .callback = &on_overflow_0, .priority = 0x20 },
    .{ .callback = &on_overflow_1, .priority = 0x21 },
    .{ .callback = &on_overflow_2, .priority = 0x22 },
    .{ .callback = &on_overflow_3, .priority = 0x23 },
};

fn counter_register(index: u32) u32 {
    return (0x100 + (index << 2)) >> 1;
}

pub fn reset() void {
    timers = @splat(.{});
}

fn on_overflow_0(_: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    overflow(0, cycles_late);
}

fn on_overflow_1(_: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    overflow(1, cycles_late);
}

fn on_overflow_2(_: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    overflow(2, cycles_late);
}

fn on_overflow_3(_: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    overflow(3, cycles_late);
}

fn overflow(index: u32, cycles_late: u32) void {
    const timer = &timers[index];

    if (timer.count_up) {
        io.registers[counter_register(index)] = timer.reload;
    } else {
        update_register(index, @bitCast(cycles_late));
    }

    if (timer.do_irq) {
        gba.raise_irq(@intCast(gba.IRQ_TIMER0 + index), cycles_late);
    }

    if (index < 2) {
        audio.on_timer_overflow(index, cycles_late);
    }

    if (index < 3) {
        const next = &timers[index + 1];
        if (next.count_up and next.enabled) {
            const register = counter_register(index + 1);
            io.registers[register] = (io.registers[register] + 1) & 0xFFFF;
            if (io.registers[register] == 0 and next.enabled) {
                overflow(index + 1, cycles_late);
            }
        }
    }
}

pub fn update_register(index: u32, cycles_late: i32) void {
    const timer = &timers[index];

    if (!timer.enabled or timer.count_up) {
        return;
    }

    const prescale: u5 = @intCast(timer.prescale_bits);
    const tick_mask: i32 = (@as(i32, 1) << prescale) - 1;
    var now = timing.get_current_time(&gba.timing_state) -% cycles_late;
    now = now & ~tick_mask;

    var ticks = now -% timer.last_event;
    timer.last_event = now;
    ticks = ticks >> prescale;
    ticks = ticks +% @as(i32, @intCast(io.registers[counter_register(index)]));

    if (ticks >= 0x10000) {
        const period = 0x10000 - @as(i32, @intCast(timer.reload));
        const steps = @divTrunc(ticks - 0x10000, period) + 1;
        ticks = ticks - steps * period;
    }

    io.registers[counter_register(index)] = @as(u32, @bitCast(ticks)) & 0xFFFF;

    ticks = (0x10000 - ticks) << prescale;
    now = now +% ticks;
    now = now & ~tick_mask;

    timing.deschedule(&gba.timing_state, &events[index]);
    timing.schedule_absolute(&gba.timing_state, &events[index], now);
}

pub fn write_cnt_lo(index: u32, value: u32) void {
    timers[index].reload = value & 0xFFFF;
}

pub fn write_cnt_hi(index: u32, control: u32) void {
    const timer = &timers[index];

    update_register(index, 0);

    const prescale_bits = prescale_table[control & 3];
    const old = timer.*;

    timer.prescale_bits = prescale_bits;
    timer.count_up = index > 0 and control & 0x0004 != 0;
    timer.do_irq = control & 0x0040 != 0;
    timer.enabled = control & 0x0080 != 0;

    var reschedule = false;
    if (old.enabled != timer.enabled) {
        reschedule = true;
        if (timer.enabled) {
            io.registers[counter_register(index)] = timer.reload;
        }
    } else if (old.count_up != timer.count_up) {
        reschedule = true;
    } else if (old.prescale_bits != timer.prescale_bits) {
        reschedule = true;
    }

    if (!reschedule) {
        return;
    }

    timing.deschedule(&gba.timing_state, &events[index]);

    if (timer.enabled and !timer.count_up) {
        const prescale: u5 = @intCast(prescale_bits);
        const tick_mask: i32 = (@as(i32, 1) << prescale) - 1;
        timer.last_event = timing.get_current_time(&gba.timing_state) & ~tick_mask;
        update_register(index, 0);
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &timers,
    });
}

pub fn scheduled() [4]*timing.Event {
    return .{ &events[0], &events[1], &events[2], &events[3] };
}
