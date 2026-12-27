const std = @import("std");
const gba = @import("gba.zig");
const io = @import("io.zig");
const memory = @import("memory.zig");
const video = @import("video.zig");
const savedata = @import("savedata.zig");
const timing = @import("timing.zig");

pub const TIMING_NOW: u32 = 0;
pub const TIMING_VBLANK: u32 = 1;
pub const TIMING_HBLANK: u32 = 2;
pub const TIMING_CUSTOM: u32 = 3;

const INCREMENT_RELOAD: u32 = 3;
const BASE_ROM0: u32 = 0x08000000;
const BASE_SRAM: u32 = 0x0E000000;
const BASE_EWRAM: u32 = 0x02000000;
const BASE_OFFSET: u5 = 24;
const NONE: i32 = -1;

const offsets = [4]i32{ 1, -1, 0, 1 };
const source_masks = [4]u32{ 0x07FFFFFE, 0x0FFFFFFE, 0x0FFFFFFE, 0x0FFFFFFE };
const destination_masks = [4]u32{ 0x07FFFFFE, 0x07FFFFFE, 0x07FFFFFE, 0x0FFFFFFE };

pub const Channel = struct {
    control: u32 = 0,
    source: u32 = 0,
    destination: u32 = 0,
    count: u32 = 0,
    next_source: u32 = 0,
    next_destination: u32 = 0,
    next_count: u32 = 0,
    source_offset: i32 = 0,
    destination_offset: i32 = 0,
    when: u32 = 0,
    cycles: i32 = 0,
    latch: u32 = 0,
};

pub var channels: [4]Channel = @splat(.{});
pub var active: i32 = NONE;

var event: timing.Event = .{ .callback = &on_event, .priority = 0x40 };

pub fn get_timing(channel: *const Channel) u32 {
    return (channel.control >> 12) & 3;
}

pub fn is_enabled(channel: *const Channel) bool {
    return channel.control & 0x8000 != 0;
}

fn get_width(channel: *const Channel) u32 {
    return @as(u32, 2) << @intCast((channel.control >> 10) & 1);
}

fn get_source_control(channel: *const Channel) u32 {
    return (channel.control >> 7) & 3;
}

fn get_destination_control(channel: *const Channel) u32 {
    return (channel.control >> 5) & 3;
}

fn current_time() u32 {
    return @bitCast(timing.get_current_time(&gba.timing_state));
}

pub fn reset() void {
    channels = @splat(.{});
    for (0..4) |index| {
        channels[index].count = 0x4000;
    }
    channels[3].count = 0x10000;
    active = NONE;
}

pub fn write_source(index: u32, address: u32) u32 {
    channels[index].source = address & source_masks[index];
    return channels[index].source;
}

pub fn write_destination(index: u32, address: u32) u32 {
    channels[index].destination = address & destination_masks[index];
    return channels[index].destination;
}

fn reload(index: u32) void {
    const channel = &channels[index];
    channel.count = io.registers[(0x0B8 + index * 12) >> 1];

    if (index == 3) {
        if (channel.count == 0) {
            channel.count = 0x10000;
        }
    } else {
        channel.count = channel.count & 0x3FFF;
        if (channel.count == 0) {
            channel.count = 0x4000;
        }
    }
}

fn get_source_offset(channel: *const Channel, source: u32, width: u32) i32 {
    if (source >= BASE_ROM0 and source < BASE_SRAM) {
        return @intCast(width);
    }

    return offsets[get_source_control(channel)] * @as(i32, @intCast(width));
}

pub fn write_cnt_hi(index: u32, input: u32) u32 {
    const channel = &channels[index];
    const was_enabled = is_enabled(channel);

    var control = input;
    if (index < 3) {
        control = control & 0xF7E0;
    } else {
        control = control & 0xFFE0;
    }
    channel.control = control;

    const width = get_width(channel);
    channel.source_offset = get_source_offset(channel, channel.source, width);
    channel.destination_offset = offsets[get_destination_control(channel)] * @as(i32, @intCast(width));

    if (!was_enabled and is_enabled(channel)) {
        channel.next_source = channel.source;
        channel.next_destination = channel.destination;
        reload(index);

        channel.next_source = channel.next_source & ~(width - 1);
        channel.next_destination = channel.next_destination & ~(width - 1);

        if (get_timing(channel) == TIMING_NOW) {
            channel.next_count = channel.count;
            channel.when = current_time() +% 3;
            update();
        }
    }

    return channel.control;
}

fn schedule_timed(kind: u32, cycles: i32) void {
    var found = false;

    for (0..4) |index| {
        const channel = &channels[index];
        if (is_enabled(channel) and get_timing(channel) == kind) {
            channel.when = current_time() +% 3 +% @as(u32, @bitCast(cycles));
            if (channel.next_count == 0) {
                channel.next_count = channel.count;
            }
            found = true;
        }
    }

    if (found) {
        update();
    }
}

pub fn run_hblank(cycles: i32) void {
    schedule_timed(TIMING_HBLANK, cycles);
}

pub fn run_vblank(cycles: i32) void {
    schedule_timed(TIMING_VBLANK, cycles);
}

pub fn run_display_start(cycles: i32) void {
    const channel = &channels[3];

    if (is_enabled(channel) and get_timing(channel) == TIMING_CUSTOM) {
        channel.when = current_time() +% 3 +% @as(u32, @bitCast(cycles));
        if (channel.next_count == 0) {
            channel.next_count = channel.count;
        }
        update();
    }
}

fn on_event(_: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    if (active == NONE) {
        return;
    }

    const index: u32 = @intCast(active);
    const channel = &channels[index];

    if (channel.next_count == channel.count) {
        channel.when = current_time();
    }

    if (channel.next_count & 0xFFFFF != 0) {
        service(index);
        return;
    }

    channel.next_count = 0;

    var no_repeat = channel.control & 0x0200 == 0;
    if (get_timing(channel) == TIMING_NOW) {
        no_repeat = true;
    }
    if (index == 3 and get_timing(channel) == TIMING_CUSTOM and video.vcount == video.VERTICAL_PIXELS + 1) {
        no_repeat = true;
    }

    if (no_repeat) {
        channel.control = channel.control & ~@as(u32, 0x8000);
        const register = (0x0BA + index * 12) >> 1;
        io.registers[register] = io.registers[register] & 0x7FE0;
    } else {
        reload(index);
    }

    if (get_destination_control(channel) == INCREMENT_RELOAD) {
        channel.next_destination = channel.destination;
    }
    if (channel.control & 0x4000 != 0) {
        gba.raise_irq(@intCast(gba.IRQ_DMA0 + index), cycles_late);
    }

    update();
}

pub fn update() void {
    const now = current_time();
    var least: i32 = std.math.maxInt(i32);
    active = NONE;

    for (0..4) |index| {
        const channel = &channels[index];
        if (is_enabled(channel) and channel.next_count != 0) {
            const time: i32 = @bitCast(channel.when -% now);
            if (active == NONE or time < least) {
                least = time;
                active = @intCast(index);
            }
        }
    }

    if (active != NONE) {
        gba.dma_pc = gba.cpu.registers[15];
        timing.deschedule(&gba.timing_state, &event);
        timing.schedule(&gba.timing_state, &event, @bitCast(channels[@intCast(active)].when -% now));
    } else {
        gba.cpu_blocked = false;
    }
}

fn service(index: u32) void {
    const channel = &channels[index];
    const cpu = &gba.cpu;
    const width = get_width(channel);
    const source = channel.next_source;
    const destination = channel.next_destination;
    const source_region = source >> BASE_OFFSET;
    const destination_region = destination >> BASE_OFFSET;
    var cycles: i32 = 2;

    gba.cpu_blocked = true;
    gba.performing_dma = 1 | (index << 1);

    if (channel.count == channel.next_count) {
        if (width == 4) {
            cycles = cycles + memory.waitstates_nonsequential_32[source_region] + memory.waitstates_nonsequential_32[destination_region];
            channel.cycles = memory.waitstates_sequential_32[source_region] + memory.waitstates_sequential_32[destination_region];
        } else {
            if (source >= BASE_EWRAM) {
                channel.latch = memory.load32_counted(cpu, source, null);
            }
            cycles = cycles + memory.waitstates_nonsequential_16[source_region] + memory.waitstates_nonsequential_16[destination_region];
            channel.cycles = memory.waitstates_sequential_16[source_region] + memory.waitstates_sequential_16[destination_region];
        }
    } else {
        cycles = cycles + channel.cycles;
    }
    channel.when = channel.when +% @as(u32, @bitCast(cycles));

    if (width == 4) {
        if (source >= BASE_EWRAM) {
            channel.latch = memory.load32_counted(cpu, source, null);
        }
        memory.store32_counted(cpu, destination, channel.latch, null);
        gba.bus = channel.latch;
    } else {
        if (source_region == memory.REGION_ROM2_EX and savedata.is_eeprom()) {
            channel.latch = savedata.read_eeprom();
            channel.latch = channel.latch | (channel.latch << 16);
        } else if (source >= BASE_EWRAM) {
            channel.latch = memory.load16_counted(cpu, source, null);
            channel.latch = channel.latch | (channel.latch << 16);
        }

        if (destination_region == memory.REGION_ROM2_EX) {
            if (savedata.kind == .autodetect) {
                savedata.start_eeprom();
            }
            if (savedata.is_eeprom()) {
                savedata.write_eeprom(channel.latch, channel.next_count);
            }
        } else {
            memory.store16_counted(cpu, destination, (channel.latch >> @intCast(8 * (destination & 2))) & 0xFFFF, null);
        }

        gba.bus = (channel.latch & 0xFFFF) | (channel.latch << 16);
    }

    channel.next_source = channel.next_source +% @as(u32, @bitCast(channel.source_offset));
    channel.next_destination = channel.next_destination +% @as(u32, @bitCast(channel.destination_offset));

    if (source_region != channel.next_source >> BASE_OFFSET or destination_region != channel.next_destination >> BASE_OFFSET) {
        channel.source_offset = get_source_offset(channel, channel.next_source, width);
        recalculate_channel(channel, width);
    }

    channel.next_count = channel.next_count -% 1;

    gba.performing_dma = 0;

    for (0..4) |other_index| {
        const other = &channels[other_index];
        if (is_enabled(other) and other.next_count != 0) {
            const time: i32 = @bitCast(other.when -% channel.when);
            if (time < 0) {
                other.when = channel.when;
            }
        }
    }

    if (channel.next_count == 0) {
        channel.next_count = channel.next_count | 0x80000000;
        if (source_region < memory.REGION_ROM0 or destination_region < memory.REGION_ROM0) {
            channel.when = channel.when +% 2;
        }
    }

    update();
}

fn recalculate_channel(channel: *Channel, width: u32) void {
    const source_region = (channel.next_source >> BASE_OFFSET) & 0xFF;
    const destination_region = (channel.next_destination >> BASE_OFFSET) & 0xFF;

    if (width == 4) {
        channel.cycles = memory.waitstates_sequential_32[source_region] + memory.waitstates_sequential_32[destination_region];
    } else {
        channel.cycles = memory.waitstates_sequential_16[source_region] + memory.waitstates_sequential_16[destination_region];
    }
}

pub fn recalculate_cycles() void {
    for (0..4) |index| {
        const channel = &channels[index];
        if (is_enabled(channel)) {
            recalculate_channel(channel, get_width(channel));
        }
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &channels,
        &active,
    });
}

pub fn scheduled_event() *timing.Event {
    return &event;
}
