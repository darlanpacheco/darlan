const std = @import("std");
const cpu = @import("cpu/x86_64/m6502.zig");
const expansion = @import("expansion.zig");
const machine = @import("machine.zig");

pub const SAMPLE_RATE: u32 = 48000;
const CAPACITY: usize = 8192;

pub var output: [CAPACITY * 2]i16 = @splat(0);
pub var output_frames: usize = 0;

var pending: u32 = 0;
var deadline: u32 = 0;

var square_table: [32]i32 = @splat(0);
var mix_table: [256]i32 = @splat(0);
var sample_phase: u64 = 0;
var sample_sum: i64 = 0;
var sample_count: i64 = 0;
var last_input: f32 = 0;
var last_output: f32 = 0;

var registers: [20]u8 = @splat(0);
var enabled: u8 = 0;
var length: [4]u8 = @splat(0);
var frame_count: i64 = 0;
var frame_step: u32 = 0;
var frame_mode: u8 = 0;
var irq_flags: u8 = 0;

const Envelope = struct {
    speed: u8 = 0,
    mode: u8 = 0,
    volume: u8 = 0,
    divider: u8 = 0,
    reload: bool = false,

    fn level(self: *const Envelope) u32 {
        return if (self.mode & 1 != 0) self.speed else self.volume;
    }

    fn set(self: *Envelope, value: u8) void {
        self.mode = (value >> 4) & 3;
        self.speed = value & 15;
    }

    fn clock(self: *Envelope) void {
        if (self.reload) {
            self.volume = 15;
            self.divider = self.speed + 1;
            self.reload = false;
            return;
        }
        if (self.divider > 0) {
            self.divider = self.divider - 1;
        }
        if (self.divider == 0) {
            self.divider = self.speed + 1;
            if (self.volume != 0 or self.mode & 2 != 0) {
                self.volume = (self.volume -% 1) & 15;
            }
        }
    }
};

var envelopes: [3]Envelope = @splat(.{});

var period: [2]u32 = @splat(0);
var square_count: [2]u32 = @splat(2048);
var square_duty: [2]u32 = @splat(0);
var sweep_on: [2]bool = @splat(false);
var sweep_period: [2]i32 = @splat(0);
var sweep_shift: [2]u32 = @splat(0);
var sweep_count: [2]i32 = @splat(0);
var sweep_reload: [2]bool = @splat(false);

var triangle_count: u32 = 1;
var triangle_step: u32 = 0;
var linear_count: u8 = 0;
var linear_reload = false;

var noise_count: u32 = 2048;
var noise_register: u32 = 1;

var dmc_timer: i32 = 1;
var dmc_period: i32 = 428;
var dmc_bits: u32 = 0;
var dmc_shift: u8 = 0;
var dmc_buffer: u8 = 0;
var dmc_full = false;
var dmc_active = false;
var dmc_level: u8 = 0;
var dmc_format: u8 = 0;
var dmc_address_latch: u8 = 0;
var dmc_size_latch: u8 = 0;
var dmc_address: u32 = 0;
var dmc_size: u32 = 0;

const lengths = [32]u8{
    0x0a, 0xfe, 0x14, 0x02, 0x28, 0x04, 0x50, 0x06, 0xa0, 0x08, 0x3c, 0x0a, 0x0e, 0x0c, 0x1a, 0x0e,
    0x0c, 0x10, 0x18, 0x12, 0x30, 0x14, 0x60, 0x16, 0xc0, 0x18, 0x48, 0x1a, 0x10, 0x1c, 0x20, 0x1e,
};
const duties = [4]u32{ 1, 2, 4, 6 };
const noise_ntsc = [16]u32{ 4, 8, 16, 32, 64, 96, 128, 160, 202, 254, 380, 508, 762, 1016, 2034, 4068 };
const noise_pal = [16]u32{ 4, 8, 14, 30, 60, 88, 118, 148, 188, 236, 354, 472, 708, 944, 1890, 3778 };
const dmc_ntsc = [16]i32{ 428, 380, 340, 320, 286, 254, 226, 214, 190, 160, 142, 128, 106, 84, 72, 54 };
const dmc_pal = [16]i32{ 398, 354, 316, 298, 276, 236, 210, 198, 176, 148, 132, 118, 98, 78, 66, 50 };

fn frame_increment() i64 {
    return @as(i64, if (machine.pal) 16626 else 14915) * 24;
}

fn build_tables() void {
    square_table[0] = 0;
    for (1..32) |i| {
        const value: f64 = @floatFromInt(i);
        square_table[i] = @intFromFloat(16384.0 * 95.52 / (8128.0 / value + 100.0));
    }
    mix_table[0] = 0;
    for (1..256) |i| {
        const value: f64 = @floatFromInt(i);
        mix_table[i] = @intFromFloat(16384.0 * 163.67 / (24329.0 / value + 100.0));
    }
}

pub fn reset() void {
    flush();
    deadline = 0;
    frame_mode = 0;
    frame_count = frame_increment();
    frame_step = 0;
    noise_register = 1;
    square_count = @splat(2048);
    sweep_on = @splat(false);
    period = @splat(0);
    triangle_count = 1;
    noise_count = 2048;
    dmc_level = 0;
    linear_count = 0;
    linear_reload = false;
    triangle_step = 0;
    enabled = 0;
    length = @splat(0);
    dmc_timer = 1;
    dmc_period = if (machine.pal) dmc_pal[0] else dmc_ntsc[0];
    dmc_bits = 0;
    dmc_address_latch = 0;
    dmc_size_latch = 0;
    dmc_format = 0;
    dmc_address = 0;
    dmc_size = 0;
    dmc_shift = 0;
    dmc_full = false;
    dmc_active = false;
    irq_flags = 0;
    cpu.irq_end(cpu.IRQ_FRAME | cpu.IRQ_DMC);
}

pub fn power() void {
    build_tables();
    pending = 0;
    registers = @splat(0);
    envelopes = @splat(.{});
    output_frames = 0;
    sample_phase = 0;
    sample_sum = 0;
    sample_count = 0;
    last_input = 0;
    last_output = 0;
    reset();
}

fn prepare_dmc() void {
    dmc_address = 0x4000 + (@as(u32, dmc_address_latch) << 6);
    dmc_size = (@as(u32, dmc_size_latch) << 4) + 1;
}

fn frame_clock() void {
    if (frame_step & 1 != 0) {
        if (registers[8] & 0x80 == 0 and length[2] > 0) {
            length[2] = length[2] - 1;
        }
        if (registers[12] & 0x20 == 0 and length[3] > 0) {
            length[3] = length[3] - 1;
        }
        for (0..2) |i| {
            if (registers[i * 4] & 0x20 == 0 and length[i] > 0) {
                length[i] = length[i] - 1;
            }
            if (sweep_count[i] > 0) {
                sweep_count[i] = sweep_count[i] - 1;
            }
            if (sweep_count[i] <= 0) {
                sweep_count[i] = sweep_period[i];
                if (sweep_on[i] and period[i] >= 8) {
                    const offset = period[i] >> @intCast(sweep_shift[i]);
                    if (registers[i * 4 + 1] & 8 != 0) {
                        period[i] = period[i] -% (offset + @as(u32, @intCast(i ^ 1)));
                        period[i] = period[i] & 0x7ff;
                    } else if (period[i] + offset < 0x800) {
                        period[i] = period[i] + offset;
                    }
                }
            }
            if (sweep_reload[i]) {
                sweep_count[i] = sweep_period[i];
                sweep_reload[i] = false;
            }
        }
    }
    if (linear_reload) {
        linear_count = registers[8] & 0x7f;
    } else if (linear_count > 0) {
        linear_count = linear_count - 1;
    }
    if (registers[8] & 0x80 == 0) {
        linear_reload = false;
    }
    for (0..3) |i| {
        envelopes[i].clock();
    }
}

fn frame_update() void {
    if (frame_step == 3 and frame_mode & 2 != 0) {
        frame_count = frame_count + frame_increment();
    }
    frame_step = (frame_step + 1) & 3;
    frame_clock();
    if (frame_step == 0 and frame_mode & 3 == 0) {
        irq_flags = irq_flags | 0x40;
        cpu.irq_begin(cpu.IRQ_FRAME);
    }
}

fn square_write(channel: usize, register: u32, value: u8) void {
    switch (register) {
        0 => envelopes[channel].set(value),
        1 => {
            sweep_on[channel] = value & 0x80 != 0 and value & 7 != 0;
            sweep_period[channel] = @as(i32, (value >> 4) & 7) + 1;
            sweep_shift[channel] = value & 7;
            sweep_reload[channel] = true;
        },
        2 => period[channel] = (period[channel] & 0x700) | value,
        else => {
            period[channel] = (period[channel] & 0xff) | (@as(u32, value & 7) << 8);
            if (enabled & (@as(u8, 1) << @intCast(channel)) != 0) {
                length[channel] = lengths[value >> 3];
            }
            square_duty[channel] = 7;
            envelopes[channel].reload = true;
        },
    }
}

pub fn write(addr: u16, value: u8) void {
    flush();
    deadline = 0;
    const register: u32 = addr - 0x4000;
    if (register < 20) {
        registers[register] = value;
    }
    switch (addr) {
        0x4000...0x4007 => square_write((register >> 2) & 1, register & 3, value),
        0x400b => {
            if (enabled & 4 != 0) {
                length[2] = lengths[value >> 3];
            }
            linear_reload = true;
        },
        0x400c => envelopes[2].set(value),
        0x400f => {
            if (enabled & 8 != 0) {
                length[3] = lengths[value >> 3];
            }
            envelopes[2].reload = true;
        },
        0x4010 => {
            dmc_period = if (machine.pal) dmc_pal[value & 15] else dmc_ntsc[value & 15];
            dmc_format = value;
            if (value & 0x80 == 0) {
                cpu.irq_end(cpu.IRQ_DMC);
                irq_flags = irq_flags & 0x7f;
            }
        },
        0x4011 => dmc_level = value & 0x7f,
        0x4012 => dmc_address_latch = value,
        0x4013 => dmc_size_latch = value,
        0x4015 => {
            for (0..4) |i| {
                if (value & (@as(u8, 1) << @intCast(i)) == 0) {
                    length[i] = 0;
                }
            }
            if (value & 0x10 != 0) {
                if (dmc_size == 0) {
                    prepare_dmc();
                }
            } else {
                dmc_size = 0;
            }
            irq_flags = irq_flags & 0x7f;
            cpu.irq_end(cpu.IRQ_DMC);
            enabled = value & 0x1f;
        },
        0x4017 => {
            const mode = (value & 0xc0) >> 6;
            frame_step = 0;
            if (mode & 2 != 0) {
                frame_update();
            }
            frame_count = frame_increment();
            if (mode & 1 != 0) {
                cpu.irq_end(cpu.IRQ_FRAME);
                irq_flags = irq_flags & ~@as(u8, 0x40);
            }
            frame_mode = mode;
        },
        else => {},
    }
}

pub fn read_status() u8 {
    flush();
    var value = irq_flags;
    for (0..4) |i| {
        if (length[i] != 0) {
            value = value | (@as(u8, 1) << @intCast(i));
        }
    }
    if (dmc_size != 0) {
        value = value | 0x10;
    }
    irq_flags = irq_flags & ~@as(u8, 0x40);
    cpu.irq_end(cpu.IRQ_FRAME);
    return value;
}

fn dmc_fetch() void {
    if (dmc_size == 0 or dmc_full) {
        return;
    }
    cpu.stall = cpu.stall + 4;
    dmc_buffer = machine.read(@intCast(0x8000 + dmc_address));
    dmc_full = true;
    dmc_address = (dmc_address + 1) & 0x7fff;
    dmc_size = dmc_size - 1;
    if (dmc_size == 0) {
        if (dmc_format & 0x40 != 0) {
            prepare_dmc();
        } else if (dmc_format & 0x80 != 0) {
            irq_flags = irq_flags | 0x80;
            cpu.irq_begin(cpu.IRQ_DMC);
        }
    }
}

fn dmc_tick() void {
    dmc_fetch();
    dmc_timer = dmc_timer - 1;
    if (dmc_timer > 0) {
        return;
    }
    dmc_timer = dmc_timer + dmc_period;
    if (dmc_active) {
        const next: u8 = if (dmc_shift & 1 != 0) dmc_level +% 2 else dmc_level -% 2;
        if (next & 0x80 == 0) {
            dmc_level = next;
        }
    }
    dmc_bits = (dmc_bits + 1) & 7;
    dmc_shift = dmc_shift >> 1;
    if (dmc_bits == 0) {
        dmc_active = dmc_full;
        if (dmc_full) {
            dmc_shift = dmc_buffer;
            dmc_full = false;
        }
    }
}

fn square_muted(channel: usize) bool {
    const frequency = period[channel];
    const sweep = registers[channel * 4 + 1];
    if (frequency < 8 or length[channel] == 0) {
        return true;
    }
    return sweep & 8 == 0 and (frequency + (frequency >> @intCast(sweep & 7))) & 0x800 != 0;
}

fn square(channel: usize) u32 {
    const muted = square_muted(channel);
    if (square_count[channel] > 1) {
        square_count[channel] = square_count[channel] - 1;
    } else {
        square_count[channel] = (period[channel] + 1) * 2;
        if (!muted) {
            square_duty[channel] = (square_duty[channel] + 1) & 7;
        }
    }
    return if (muted) 0 else square_level(channel);
}

fn square_level(channel: usize) u32 {
    const duty = registers[channel * 4] >> 6;
    var position = square_duty[channel];
    if (duty == 3) {
        position = (position + 6) & 7;
    }
    return if (position < duties[duty]) envelopes[channel].level() else 0;
}

fn triangle_running() bool {
    return length[2] != 0 and linear_count != 0;
}

fn triangle() u32 {
    if (triangle_running()) {
        if (triangle_count > 1) {
            triangle_count = triangle_count - 1;
        } else {
            triangle_count = (@as(u32, registers[10]) | (@as(u32, registers[11] & 7) << 8)) + 1;
            triangle_step = (triangle_step + 1) & 31;
        }
    }
    return triangle_level();
}

fn triangle_level() u32 {
    var level = triangle_step & 15;
    if (triangle_step & 16 == 0) {
        level = level ^ 15;
    }
    return level * 3;
}

fn noise() u32 {
    if (noise_count > 1) {
        noise_count = noise_count - 1;
    } else {
        const index = registers[14] & 15;
        noise_count = if (machine.pal) noise_pal[index] else noise_ntsc[index];
        const first: u5 = if (registers[14] & 0x80 != 0) 8 else 13;
        const feedback = ((noise_register >> first) ^ (noise_register >> 14)) & 1;
        noise_register = ((noise_register << 1) | feedback) & 0x7fff;
    }
    return noise_level();
}

fn noise_level() u32 {
    if (length[3] == 0 or (noise_register >> 14) & 1 != 0) {
        return 0;
    }
    return envelopes[2].level() * 2;
}

fn emit() void {
    const average: f32 = @as(f32, @floatFromInt(sample_sum)) / @as(f32, @floatFromInt(sample_count));
    sample_sum = 0;
    sample_count = 0;
    last_output = average - last_input + last_output * 0.995;
    last_input = average;
    if (output_frames >= CAPACITY) {
        return;
    }
    const value: i16 = @intFromFloat(std.math.clamp(last_output * 1.5, -32768.0, 32767.0));
    output[output_frames * 2] = value;
    output[output_frames * 2 + 1] = value;
    output_frames = output_frames + 1;
}

fn mix(squares: u32, rest: u32) i32 {
    return square_table[squares & 31] + mix_table[rest & 255];
}

fn square_silent(channel: usize) bool {
    return square_muted(channel) or envelopes[channel].level() == 0;
}

fn noise_silent() bool {
    return length[3] == 0 or envelopes[2].level() == 0;
}

fn noise_reload() u32 {
    const index = registers[14] & 15;
    return if (machine.pal) noise_pal[index] else noise_ntsc[index];
}

fn advance(counter: *u32, reload: u32, count: u32) u32 {
    const first = @max(counter.*, 1);
    if (count < first) {
        counter.* -= count;
        return 0;
    }
    const past = count - first;
    counter.* = reload - past % reload;
    return 1 + past / reload;
}

fn quiet_cycles(left: u32, rate: u64) u32 {
    var count = @min(left, @as(u32, @intCast(@max(dmc_timer, 1))), @as(u32, @intCast(@max(@divTrunc(frame_count + 47, 48), 1))));
    for (0..2) |channel| {
        if (!square_silent(channel)) {
            count = @min(count, @max(square_count[channel], 1));
        }
    }
    if (!noise_silent()) {
        count = @min(count, @max(noise_count, 1));
    }
    if (triangle_running()) {
        count = @min(count, @max(triangle_count, 1));
    }
    count = @min(count, @as(u32, @intCast((rate - sample_phase + SAMPLE_RATE - 1) / SAMPLE_RATE)));
    return count - 1;
}

fn skip(count: u32) void {
    var squares: u32 = 0;
    for (0..2) |channel| {
        const events = advance(&square_count[channel], (period[channel] + 1) * 2, count);
        if (!square_muted(channel)) {
            square_duty[channel] = (square_duty[channel] + events) & 7;
            squares += square_level(channel);
        }
    }
    const first: u5 = if (registers[14] & 0x80 != 0) 8 else 13;
    for (0..advance(&noise_count, noise_reload(), count)) |_| {
        const feedback = ((noise_register >> first) ^ (noise_register >> 14)) & 1;
        noise_register = ((noise_register << 1) | feedback) & 0x7fff;
    }
    if (triangle_running()) {
        triangle_count -= count;
    }
    dmc_timer -= @intCast(count);
    frame_count -= 48 * @as(i64, count);
    sample_sum += @as(i64, mix(squares, triangle_level() + noise_level() + dmc_level)) * count;
    sample_count += count;
    sample_phase += SAMPLE_RATE * @as(u64, count);
}

pub fn clock(cycles: u32) void {
    pending += cycles;
    if (pending >= deadline) {
        flush();
    }
}

pub fn flush() void {
    run(pending);
    pending = 0;
    deadline = if (expansion.chip != .none or dmc_size != 0) 0 else @intCast(@max(@divTrunc(frame_count + 47, 48), 0));
}

fn run(cycles: u32) void {
    const rate = machine.clock_rate();
    var left = cycles;
    for (0..cycles) |_| {
        if (left == 0) {
            break;
        }
        dmc_fetch();
        if (expansion.chip == .none) {
            const count = quiet_cycles(left, rate);
            if (count > 0) {
                skip(count);
                left -= count;
            }
        }
        dmc_tick();
        frame_count = frame_count - 48;
        if (frame_count <= 0) {
            frame_update();
            frame_count = frame_count + frame_increment();
        }
        const squares = square(0) + square(1);
        const rest = triangle() + noise() + dmc_level;
        const mixed = mix(squares, rest) + expansion.clock();
        sample_sum = sample_sum + mixed;
        sample_count = sample_count + 1;
        sample_phase = sample_phase + SAMPLE_RATE;
        if (sample_phase >= rate) {
            sample_phase = sample_phase - rate;
            emit();
        }
        left -= 1;
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &output_frames,
        &pending,
        &deadline,
        &sample_phase,
        &sample_sum,
        &sample_count,
        &last_input,
        &last_output,
        &registers,
        &enabled,
        &length,
        &frame_count,
        &frame_step,
        &frame_mode,
        &irq_flags,
        &envelopes,
        &period,
        &square_count,
        &square_duty,
        &sweep_on,
        &sweep_period,
        &sweep_shift,
        &sweep_count,
        &sweep_reload,
        &triangle_count,
        &triangle_step,
        &linear_count,
        &linear_reload,
        &noise_count,
        &noise_register,
        &dmc_timer,
        &dmc_period,
        &dmc_bits,
        &dmc_shift,
        &dmc_buffer,
        &dmc_full,
        &dmc_active,
        &dmc_level,
        &dmc_format,
        &dmc_address_latch,
        &dmc_size_latch,
        &dmc_address,
        &dmc_size,
    });
}
