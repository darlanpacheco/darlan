const gba = @import("gba.zig");
const io = @import("io.zig");
const dma = @import("dma.zig");
const timing = @import("timing.zig");

pub const SAMPLE_RATE: u32 = 0x8000;

const FIFO_SIZE: u32 = 8;
const FIFO_A_ADDRESS: u32 = 0x040000A0;
const FIFO_B_ADDRESS: u32 = 0x040000A4;
const SAMPLE_INTERVAL: i32 = 0x1000000 / 0x8000;
const SAMPLES_MAXIMUM: usize = 4096;

const Fifo = struct {
    fifo: [8]u32 = @splat(0),
    write_index: u32 = 0,
    read_index: u32 = 0,
    internal_sample: u32 = 0,
    internal_remaining: u32 = 0,
    dma_source: u32 = 0,
};

pub var enabled: bool = false;

var channel_a: Fifo = .{};
var channel_b: Fifo = .{};
var channel_a_left: bool = false;
var channel_a_right: bool = false;
var channel_a_timer: u32 = 0;
var channel_b_left: bool = false;
var channel_b_right: bool = false;
var channel_b_timer: u32 = 0;
var soundbias: u32 = 0x200;
var wave_ram: [4]u32 = @splat(0);

var samples: [SAMPLES_MAXIMUM * 2]i16 = @splat(0);
var samples_count: usize = 0;

var sample_event: timing.Event = .{ .callback = &on_sample, .priority = 0x18 };

pub fn start() void {}

pub fn reset() void {
    channel_a = .{ .dma_source = 1 };
    channel_b = .{ .dma_source = 2 };
    channel_a_left = false;
    channel_a_right = false;
    channel_a_timer = 0;
    channel_b_left = false;
    channel_b_right = false;
    channel_b_timer = 0;
    soundbias = 0x200;
    enabled = false;
    samples_count = 0;

    timing.deschedule(&gba.timing_state, &sample_event);
    timing.schedule(&gba.timing_state, &sample_event, 0);
}

fn on_sample(target: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    if (samples_count < SAMPLES_MAXIMUM) {
        samples[samples_count * 2] = 0;
        samples[samples_count * 2 + 1] = 0;
        samples_count = samples_count + 1;
    }

    timing.schedule(target, &sample_event, SAMPLE_INTERVAL - @as(i32, @bitCast(cycles_late)));
}

pub fn take_samples() []const i16 {
    const result = samples[0 .. samples_count * 2];
    samples_count = 0;
    return result;
}

pub fn write_sound1cnt_lo(_: u32) void {}
pub fn write_sound1cnt_hi(_: u32) void {}
pub fn write_sound1cnt_x(_: u32) void {}
pub fn write_sound2cnt_lo(_: u32) void {}
pub fn write_sound2cnt_hi(_: u32) void {}
pub fn write_sound3cnt_lo(_: u32) void {}
pub fn write_sound3cnt_hi(_: u32) void {}
pub fn write_sound3cnt_x(_: u32) void {}
pub fn write_sound4cnt_lo(_: u32) void {}
pub fn write_sound4cnt_hi(_: u32) void {}
pub fn write_soundcnt_lo(_: u32) void {}

pub fn write_soundcnt_hi(value: u32) void {
    channel_a_right = value & 0x0100 != 0;
    channel_a_left = value & 0x0200 != 0;
    channel_a_timer = (value >> 10) & 1;
    channel_b_right = value & 0x1000 != 0;
    channel_b_left = value & 0x2000 != 0;
    channel_b_timer = (value >> 14) & 1;

    if (value & 0x0800 != 0) {
        channel_a.write_index = 0;
        channel_a.read_index = 0;
    }
    if (value & 0x8000 != 0) {
        channel_b.write_index = 0;
        channel_b.read_index = 0;
    }
}

pub fn write_soundcnt_x(value: u32) void {
    enabled = value & 0x80 != 0;

    if (!enabled) {
        var address: u32 = io.ADDRESS_SOUND1CNT_LO;
        for (0..16) |_| {
            if (address >= io.ADDRESS_SOUNDCNT_HI) {
                break;
            }
            io.registers[address >> 1] = 0;
            address = address + 2;
        }
        io.registers[io.ADDRESS_SOUNDCNT_HI >> 1] = io.registers[io.ADDRESS_SOUNDCNT_HI >> 1] & 0xFF00;
    }
}

pub fn write_soundbias(value: u32) void {
    soundbias = value;
}

pub fn write_psg_byte(address: u32, _: u32) bool {
    return switch (address) {
        0x062, 0x063, 0x064, 0x065, 0x068, 0x069, 0x06C, 0x06D, 0x072, 0x073, 0x074, 0x075, 0x078, 0x079, 0x07C, 0x07D => true,
        else => false,
    };
}

pub fn write_wave_ram(index: u32, value: u32) void {
    wave_ram[index & 3] = value;
}

pub fn read_wave_ram(index: u32) u32 {
    return wave_ram[index & 3];
}

pub fn clear_wave_ram() void {
    wave_ram = @splat(0);
}

pub fn write_fifo(address: u32, value: u32) u32 {
    var channel = &channel_a;
    if (address == io.ADDRESS_FIFO_B_LO) {
        channel = &channel_b;
    } else if (address != io.ADDRESS_FIFO_A_LO) {
        return value;
    }

    channel.fifo[channel.write_index] = value;
    channel.write_index = channel.write_index + 1;
    if (channel.write_index == FIFO_SIZE) {
        channel.write_index = 0;
    }

    return channel.fifo[channel.write_index];
}

pub fn on_timer_overflow(timer_index: u32, cycles_late: u32) void {
    if (!enabled) {
        return;
    }

    if ((channel_a_left or channel_a_right) and channel_a_timer == timer_index) {
        sample_fifo(&channel_a, cycles_late);
    }
    if ((channel_b_left or channel_b_right) and channel_b_timer == timer_index) {
        sample_fifo(&channel_b, cycles_late);
    }
}

fn schedule_fifo_dma(channel: *Fifo, number: u32) void {
    const info = &dma.channels[number];

    info.control = (info.control & ~@as(u32, 0x0060)) | (2 << 5);
    info.control = info.control | 0x0400;
    info.destination_offset = 0;

    if (info.source_offset > 0) {
        info.source_offset = 4;
    } else if (info.source_offset < 0) {
        info.source_offset = -4;
    }

    if (info.destination == FIFO_A_ADDRESS) {
        channel_a.dma_source = number;
    } else if (info.destination == FIFO_B_ADDRESS) {
        channel_b.dma_source = number;
    }

    _ = channel;
}

fn sample_fifo(channel: *Fifo, cycles_late: u32) void {
    var size: u32 = 0;
    if (channel.write_index >= channel.read_index) {
        size = channel.write_index - channel.read_index;
    } else {
        size = FIFO_SIZE - channel.read_index + channel.write_index;
    }

    if (FIFO_SIZE - size > 4 and channel.dma_source > 0) {
        const info = &dma.channels[channel.dma_source];
        if (dma.get_timing(info) == dma.TIMING_CUSTOM) {
            info.when = @as(u32, @bitCast(timing.get_current_time(&gba.timing_state))) -% cycles_late;
            info.next_count = 4;
            dma.recalculate_cycles();
            schedule_fifo_dma(channel, channel.dma_source);
            dma.update();
        }
    }

    if (channel.internal_remaining == 0 and size != 0) {
        channel.internal_sample = channel.fifo[channel.read_index];
        channel.internal_remaining = 4;
        channel.read_index = channel.read_index + 1;
        if (channel.read_index == FIFO_SIZE) {
            channel.read_index = 0;
        }
    }

    if (channel.internal_remaining != 0) {
        channel.internal_sample = channel.internal_sample >> 8;
        channel.internal_remaining = channel.internal_remaining - 1;
    }
}
