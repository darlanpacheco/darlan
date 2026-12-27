const cdc = @import("cdc.zig");
const irq = @import("irq.zig");
const gauss = @import("gauss.zig").table;

pub const SAMPLE_RATE = 44100;
const BUFFER = 4096;

const Phase = enum { attack, decay, sustain, release };

const Sweep = struct {
    control: u16 = 0,
    current: u16 = 0,
    divider: u32 = 0,

    fn volume(s: *const Sweep) i32 {
        return @as(i16, @bitCast(s.current));
    }
};

const Voice = struct {
    decoded: [32]i16 = @splat(0),
    old1: i16 = 0,
    old2: i16 = 0,
    start_delay: u32 = 0,
    write_position: u32 = 0,
    read_position: u32 = 0,
    available: u32 = 0,
    shift: u32 = 0,
    weight: u32 = 0,
    flags: u32 = 0,
    ignore_loop: bool = false,
    sweep: [2]Sweep = @splat(.{}),
    pitch: u16 = 0,
    fraction: u32 = 0,
    start: u32 = 0,
    address: u32 = 0,
    envelope_control: u32 = 0,
    loop: u32 = 0,
    last_sample: i32 = 0,
    level: u16 = 0,
    divider: u32 = 0,
    phase: Phase = .attack,
};

const Rate = struct { increment: i32, step: u32 };

const weights = [16][2]i32{
    .{ 0, 0 }, .{ 60, 0 }, .{ 115, -52 }, .{ 98, -55 }, .{ 122, -60 }, .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 },
    .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 },     .{ 0, 0 },    .{ 0, 0 },      .{ 0, 0 }, .{ 0, 0 }, .{ 0, 0 },
};

const down_taps = [40]i32{ -1, 0, 2, 0, -10, 0, 35, 0, -103, 0, 266, 0, -616, 0, 1332, 0, -2960, 0, 10246, 16384, 10246, 0, -2960, 0, 1332, 0, -616, 0, 266, 0, -103, 0, 35, 0, -10, 0, 2, 0, -1, 0 };
const up_taps = [20]i32{ -1, 2, -10, 35, -103, 266, -616, 1332, -2960, 10246, 10246, -2960, 1332, -616, 266, -103, 35, -10, 2, -1 };

pub var output: [BUFFER * 2]i16 = @splat(0);
pub var output_frames: usize = 0;

var voices: [24]Voice = @splat(.{});
var noise_divider: u32 = 0;
var noise_counter: u32 = 0;
var noise: u16 = 0;
var modulation_mask: u32 = 0;
var noise_mask: u32 = 0;
var reverb_mask: u32 = 0;
var reverb_base: u32 = 0;
var global_sweep: [2]Sweep = @splat(.{});
var reverb_volume: [2]i32 = @splat(0);
var cd_volume: [2]i32 = @splat(0);
var irq_address: u32 = 0;
var transfer_address: u32 = 0;
var control: u16 = 0;
var key_on: u32 = 0;
var key_off: u32 = 0;
var block_end: u32 = 0;
var capture: u32 = 0;
var regs: [0x100]u16 = @splat(0);
var aux: [0x10]u16 = @splat(0);
var reverb_input: [2][128]i16 = @splat(@splat(0));
var reverb_output: [2][64]i16 = @splat(@splat(0));
var input_zeros: [2]u32 = @splat(0);
var output_zeros: [2]u32 = @splat(0);
var reverb_position: u32 = 0;
var reverb_current: u32 = 0;
var irq_asserted = false;
var divider: i32 = 768;
var memory: [0x40000]u16 = @splat(0);

pub fn power() void {
    voices = @splat(.{});
    global_sweep = @splat(.{});
    memory = @splat(0);
    divider = 768;
    noise_divider = 0;
    noise_counter = 0;
    noise = 0;
    modulation_mask = 0;
    noise_mask = 0;
    reverb_mask = 0;
    reverb_base = 0;
    reverb_volume = @splat(0);
    cd_volume = @splat(0);
    irq_address = 0;
    transfer_address = 0;
    control = 0;
    key_on = 0;
    key_off = 0;
    block_end = 0;
    capture = 0;
    regs = @splat(0);
    aux = @splat(0);
    reverb_input = @splat(@splat(0));
    reverb_output = @splat(@splat(0));
    input_zeros = @splat(0);
    output_zeros = @splat(0);
    reverb_position = 0;
    reverb_current = 0;
    irq_asserted = false;
    output_frames = 0;
}

fn raise_irq() void {
    irq_asserted = true;
    irq.set(irq.SPU, true);
}

fn check_irq(address: u32) void {
    if (control & 0x40 != 0 and irq_address == address) {
        raise_irq();
    }
}

fn write_memory(address: u32, value: u16) void {
    check_irq(address);
    memory[address] = value;
}

fn read_memory(address: u32) u16 {
    check_irq(address);
    return memory[address];
}

fn clamp(value: i32) i32 {
    return @max(-32768, @min(32767, value));
}

fn low16(value: i32) u16 {
    return @truncate(@as(u32, @bitCast(value)));
}

fn signed16(value: u16) i32 {
    return @as(i16, @bitCast(value));
}

fn rate(zero_step: u32, speed: u32, logarithmic: bool, decreasing: bool, inverted: bool, current: i32) Rate {
    var increment: i32 = 7 - @as(i32, @intCast(speed & 0x3));
    if (inverted) {
        increment = ~increment;
    }
    var step: u32 = 32768;
    if (speed < 0x2c) {
        increment = increment << @intCast((0x2f - speed) >> 2);
    }
    if (speed >= 0x30) {
        step = step >> @intCast((speed - 0x2c) >> 2);
    }
    if (logarithmic) {
        if (decreasing) {
            increment = (current * increment) >> 15;
        } else if (current & 0x7fff >= 0x6000) {
            if (speed < 0x28) {
                increment = increment >> 2;
            } else if (speed >= 0x2c) {
                step = step >> 2;
            } else {
                increment = increment >> 1;
                step = step >> 1;
            }
        }
    }
    if (step == 0 and speed < zero_step) {
        step = 1;
    }
    return .{ .increment = increment, .step = step };
}

fn clock_sweep(s: *Sweep) void {
    if (s.control & 0x8000 == 0) {
        s.current = (s.control & 0x7fff) << 1;
        return;
    }
    const logarithmic = s.control & 0x4000 != 0;
    const decreasing = s.control & 0x2000 != 0;
    const inverted = s.control & 0x1000 != 0;
    const inverse_increment = (decreasing != inverted) or (decreasing and logarithmic);
    const current_flip: u16 = if (inverted and !(decreasing and logarithmic)) 0xffff else 0;
    const test_flip: u16 = if (inverted) 0xffff else 0;
    const r = rate(0x7f, s.control & 0x7f, logarithmic, decreasing, inverse_increment, signed16(s.current ^ current_flip));
    const stops = decreasing and !(inverted and logarithmic);
    const sign_stop: u16 = if (inverted) 0 else 0x8000;
    if (stops and (s.current & 0x8000 == sign_stop or s.current == 0)) {
        s.current = 0;
        return;
    }
    s.divider = s.divider +% r.step;
    if (s.divider & 0x8000 == 0) {
        return;
    }
    s.divider = 0;
    if (decreasing or (s.current ^ test_flip) != 0x7fff) {
        const previous = s.current;
        s.current = s.current +% low16(r.increment);
        if (!decreasing and (s.current ^ previous) & 0x8000 != 0 and (s.current ^ test_flip) & 0x8000 != 0) {
            s.current = 0x7fff ^ test_flip;
        }
    }
}

fn voice_bit(index: usize) u32 {
    return @as(u32, 1) << @intCast(index);
}

fn run_decoder(v: *Voice, index: usize) void {
    if (v.available >= 11) {
        if (control & 0x40 != 0) {
            const previous = (v.address -% 1) & 0x3ffff;
            if (irq_address == previous or irq_address == (previous & 0x3fff8)) {
                raise_irq();
            }
        }
        return;
    }
    if (v.address & 0x7 == 0 and v.flags & 0x1 != 0) {
        v.address = v.loop & ~@as(u32, 0x7);
        block_end = block_end | voice_bit(index);
        if (v.flags & 0x2 == 0 and noise_mask & voice_bit(index) == 0) {
            v.phase = .release;
            v.level = 0;
        }
    }
    if (control & 0x40 != 0) {
        const here = v.address & 0x3ffff;
        if (irq_address == here or irq_address == (here & 0x3fff8)) {
            raise_irq();
        }
    }
    if (v.address & 0x7 == 0) {
        const header = memory[v.address];
        v.shift = header & 0xf;
        v.weight = (header >> 4) & 0xf;
        v.flags = header >> 8;
        if (v.flags & 0x4 != 0 and !v.ignore_loop) {
            v.loop = v.address;
        }
        v.address = (v.address + 1) & 0x3ffff;
    }
    var data = memory[v.address];
    var shift = v.shift;
    if (shift > 12) {
        shift = 8;
        data = data & 0x8888;
    }
    for (0..4) |i| {
        const nibble: u16 = @truncate((data >> @intCast(i * 4)) << 12);
        var sample: i32 = signed16(nibble) >> @intCast(shift);
        sample = sample + ((@as(i32, v.old2) * weights[v.weight][1]) >> 6);
        sample = sample + ((@as(i32, v.old1) * weights[v.weight][0]) >> 6);
        sample = clamp(sample);
        v.decoded[v.write_position + i] = @intCast(sample);
        v.old2 = v.old1;
        v.old1 = @intCast(sample);
    }
    v.write_position = (v.write_position + 4) & 0x1f;
    v.available = v.available +% 4;
    v.address = (v.address + 1) & 0x3ffff;
}

fn run_envelope(v: *Voice) void {
    if (v.phase == .attack and v.level == 0x7fff) {
        v.phase = .decay;
    }
    const raw = v.envelope_control;
    const sustain_level: u32 = ((raw & 0x0f) + 1) << 11;
    const current = signed16(v.level);
    var overflow: u16 = 0;
    var r: Rate = undefined;
    switch (v.phase) {
        .attack => {
            r = rate(0x7f, (raw >> 8) & 0x7f, raw & (1 << 15) != 0, false, false, current);
            overflow = 0x7fff;
        },
        .decay => r = rate(0x1f << 2, ((raw >> 4) & 0x0f) << 2, true, true, true, current),
        .sustain => {
            const falling = raw & (1 << 30) != 0;
            r = rate(0x7f, (raw >> 22) & 0x7f, raw & (1 << 31) != 0, falling, falling, current);
            overflow = if (falling) 0 else 0x7fff;
        },
        .release => r = rate(0x1f << 2, ((raw >> 16) & 0x1f) << 2, raw & (1 << 21) != 0, true, true, current),
    }
    v.divider = v.divider +% r.step;
    if (v.divider & 0x8000 == 0) {
        return;
    }
    const previous = v.level;
    v.divider = 0;
    v.level = v.level +% low16(r.increment);
    if (v.phase == .attack) {
        if ((previous ^ v.level) & v.level & 0x8000 != 0) {
            v.level = overflow;
        }
    } else if (v.level & 0x8000 != 0) {
        v.level = overflow;
    }
    if (v.phase == .decay and v.level < sustain_level) {
        v.phase = .sustain;
    }
}

fn reverb_offset(offset: i32) u32 {
    var result = reverb_current +% (@as(u32, @bitCast(offset)) & 0x3ffff);
    if ((result >> 18) & 1 != 0) {
        result = result +% reverb_base;
    }
    return result & 0x3ffff;
}

fn reverb_register(index: usize) u16 {
    return regs[0xe0 + index];
}

fn coefficient(index: usize) i32 {
    return signed16(regs[0xe0 + index]);
}

fn reverb_read(register: u16, extra: i32) i32 {
    return signed16(read_memory(reverb_offset((@as(i32, register) << 2) + extra)));
}

fn reverb_write(register: u16, value: i32) void {
    if (control & 0x80 != 0) {
        write_memory(reverb_offset(@as(i32, register) << 2), low16(value));
    }
}

fn iir_keep(alpha: i32, sample: i32) i32 {
    if (alpha == -32768) {
        return if (sample == -32768) 0 else sample *% -65536;
    }
    return sample *% (32768 - alpha);
}

fn negate(value: i32) i32 {
    return if (value == -32768) 0x7fff else -value;
}

fn reverb_channel(lr: usize, sample: i32) void {
    const wall = coefficient(7);
    const alpha = coefficient(2);
    const feedback = coefficient(8);
    const cross = coefficient(9);
    const input = (sample * coefficient(30 + lr)) >> 14;
    const same_in = clamp((((reverb_read(reverb_register(16 + lr), 0) * wall) >> 14) + input) >> 1);
    const other_in = clamp((((reverb_read(reverb_register(24 + (lr ^ 1)), 0) * wall) >> 14) + input) >> 1);
    const same = clamp((((same_in * alpha) >> 14) + (iir_keep(alpha, reverb_read(reverb_register(10 + lr), -1)) >> 14)) >> 1);
    const other = clamp((((other_in * alpha) >> 14) + (iir_keep(alpha, reverb_read(reverb_register(18 + lr), -1)) >> 14)) >> 1);
    reverb_write(reverb_register(10 + lr), same);
    reverb_write(reverb_register(18 + lr), other);
    const comb = ((reverb_read(reverb_register(12 + lr), 0) * coefficient(3)) >> 14) +
        ((reverb_read(reverb_register(14 + lr), 0) * coefficient(4)) >> 14) +
        ((reverb_read(reverb_register(20 + lr), 0) * coefficient(5)) >> 14) +
        ((reverb_read(reverb_register(22 + lr), 0) * coefficient(6)) >> 14);
    const first = reverb_read(reverb_register(26 + lr) -% reverb_register(0), 0);
    const second = reverb_read(reverb_register(28 + lr) -% reverb_register(1), 0);
    const mix_a = clamp((comb + ((first * negate(feedback)) >> 14)) >> 1);
    const mix_b = clamp(first + ((((mix_a * feedback) >> 14) + ((second * negate(cross)) >> 14)) >> 1));
    const result = clamp(second + ((mix_b * cross) >> 15));
    reverb_write(reverb_register(26 + lr), mix_a);
    reverb_write(reverb_register(28 + lr), mix_b);
    const at = reverb_position >> 1;
    reverb_output[lr][at] = @intCast(result);
    reverb_output[lr][at | 0x20] = @intCast(result);
    output_zeros[lr] = if (result != 0) 0 else @min(32, output_zeros[lr] + 1);
}

fn filter_down(source: *const [40]i16) i32 {
    const a: @Vector(40, i32) = source.*;
    const b: @Vector(40, i32) = down_taps;
    return clamp(@reduce(.Add, a * b) >> 15);
}

fn filter_up(source: *const [20]i16) i32 {
    const a: @Vector(20, i32) = source.*;
    const b: @Vector(20, i32) = up_taps;
    return clamp(@reduce(.Add, a * b) >> 14);
}

fn run_reverb(input: [2]i32) [2]i32 {
    for (0..2) |lr| {
        const value: i16 = @intCast(input[lr]);
        reverb_input[lr][reverb_position] = value;
        reverb_input[lr][reverb_position | 0x40] = value;
        input_zeros[lr] = if (value != 0) 0 else @min(64, input_zeros[lr] + 1);
    }
    const odd: usize = reverb_position & 1;
    const lr: usize = odd ^ 1;
    const start = (reverb_position -% 38) & 0x3f;
    const sample = if (input_zeros[lr] == 64) 0 else filter_down(reverb_input[lr][start..][0..40]);
    reverb_channel(lr, sample);
    if (lr == 1) {
        reverb_current = (reverb_current + 1) & 0x3ffff;
        if (reverb_current == 0) {
            reverb_current = reverb_base;
        }
    }
    const from = ((reverb_position >> 1) -% 19) & 0x1f;
    var result: [2]i32 = undefined;
    for (0..2) |side| {
        const source = reverb_output[side][from..][0..20];
        const filtered = (side == 0) == (odd == 1);
        if (filtered) {
            result[side] = if (output_zeros[side] == 32) 0 else filter_up(source);
        } else {
            result[side] = source[9];
        }
    }
    reverb_position = (reverb_position + 1) & 0x3f;
    return result;
}

fn run_noise() void {
    const frequency: u32 = (control >> 8) & 0x3f;
    var divider_step: u32 = @as(u32, 2) << @intCast(frequency >> 2);
    var counter_step: u32 = 4 + (frequency & 0x3);
    if (frequency >= 0x3c) {
        divider_step = 0x8000;
        counter_step = 8;
    }
    noise_divider = noise_divider +% divider_step;
    if (noise_divider & 0x8000 == 0) {
        return;
    }
    noise_divider = 0;
    noise_counter = noise_counter + counter_step;
    if (noise_counter & 0x8 != 0) {
        noise_counter = noise_counter & 0x7;
        const tap = ((noise >> 15) ^ (noise >> 12) ^ (noise >> 11) ^ (noise >> 10) ^ 1) & 1;
        noise = (noise << 1) | tap;
    }
}

fn start_voice(v: *Voice, index: usize) void {
    v.level = 0;
    v.divider = 0;
    v.phase = .attack;
    v.flags = 0;
    v.write_position = 0;
    v.read_position = 0;
    v.available = 0;
    v.start_delay = 4;
    block_end = block_end & ~voice_bit(index);
    v.old1 = 0;
    v.old2 = 0;
    v.fraction = 0;
    v.address = v.start & ~@as(u32, 0x7);
    v.ignore_loop = false;
}

fn run_voice(index: usize) i32 {
    const v = &voices[index];
    const bit = voice_bit(index);
    v.last_sample = 0;
    if (v.start_delay != 0) {
        v.ignore_loop = false;
    }
    run_decoder(v, index);
    var sample: i32 = 0;
    if (noise_mask & bit != 0) {
        sample = signed16(noise);
    } else {
        const at = v.read_position;
        const taps = &gauss[(v.fraction & 0xfff) >> 4];
        for (0..4) |i| {
            sample = sample + @as(i32, v.decoded[(at + i) & 0x1f]) * taps[i];
        }
        sample = sample >> 15;
    }
    sample = (sample * signed16(v.level)) >> 15;
    v.last_sample = sample;
    if (index == 1 or index == 3) {
        write_memory(@intCast(0x400 | ((index >> 1) * 0x200) | capture), low16(sample));
    }
    return sample;
}

fn finish_voice(index: usize) void {
    const v = &voices[index];
    const bit = voice_bit(index);
    if (v.start_delay == 0) {
        run_envelope(v);
        var step: u32 = v.pitch;
        if (modulation_mask & bit & ~@as(u32, 1) != 0) {
            const factor: i32 = signed16(v.pitch);
            step = step +% @as(u32, @bitCast((factor * voices[index - 1].last_sample) >> 15));
        }
        step = @min(step, 0x3fff);
        const total = v.fraction + step;
        const used = total >> 12;
        v.fraction = total & 0xfff;
        v.available = v.available -% used;
        v.read_position = (v.read_position + used) & 0x1f;
    } else {
        v.start_delay = v.start_delay - 1;
    }
    if (key_off & bit != 0 and v.phase != .release and v.start_delay < 3) {
        v.divider = 0;
        v.phase = .release;
    }
    if (key_on & bit != 0) {
        start_voice(v, index);
    }
    if (control & 0x8000 == 0) {
        v.phase = .release;
        v.level = 0;
    }
}

fn mix() void {
    var accumulated: [2]i32 = @splat(0);
    var wet: [2]i32 = @splat(0);
    for (0..24) |i| {
        const sample = run_voice(i);
        const v = &voices[i];
        for (0..2) |lr| {
            const value = (sample * v.sweep[lr].volume()) >> 15;
            accumulated[lr] = accumulated[lr] + value;
            if (reverb_mask & voice_bit(i) != 0) {
                wet[lr] = wet[lr] + value;
            }
            clock_sweep(&v.sweep[lr]);
        }
        finish_voice(i);
    }
    key_off = 0;
    key_on = 0;
    if (control & 0x4000 == 0) {
        accumulated = @splat(0);
        wet = @splat(0);
    }
    const disc = cdc.audio_sample();
    write_memory(capture, low16(disc[0]));
    write_memory(capture | 0x200, low16(disc[1]));
    if (control & 0x0001 != 0) {
        for (0..2) |lr| {
            const value = (disc[lr] * cd_volume[lr]) >> 15;
            accumulated[lr] = accumulated[lr] + value;
            if (control & 0x0004 != 0) {
                wet[lr] = wet[lr] + value;
            }
        }
    }
    capture = (capture + 1) & 0x1ff;
    run_noise();
    const reverb = run_reverb(.{ clamp(wet[0]), clamp(wet[1]) });
    for (0..2) |lr| {
        const sum = clamp(accumulated[lr] + ((reverb[lr] * reverb_volume[lr]) >> 15));
        if (output_frames < BUFFER) {
            const result = clamp((sum * global_sweep[lr].volume()) >> 15);
            output[output_frames * 2 + lr] = @intCast((result * 3 + 2) >> 2);
        }
        clock_sweep(&global_sweep[lr]);
    }
    if (output_frames < BUFFER) {
        output_frames = output_frames + 1;
    }
}

pub fn update(clocks: i32) i32 {
    var samples: u32 = 0;
    divider = divider - clocks;
    for (0..1 << 20) |_| {
        if (divider > 0) {
            break;
        }
        divider = divider + 768;
        samples = samples + 1;
    }
    for (0..samples) |_| {
        mix();
    }
    return divider;
}

fn advance_transfer() void {
    transfer_address = (transfer_address + 1) & 0x3ffff;
}

pub fn write_dma(value: u32) void {
    write_memory(transfer_address, @truncate(value));
    advance_transfer();
    write_memory(transfer_address, @truncate(value >> 16));
    advance_transfer();
    check_irq(transfer_address);
}

pub fn read_dma() u32 {
    var value: u32 = read_memory(transfer_address);
    advance_transfer();
    value = value | (@as(u32, read_memory(transfer_address)) << 16);
    advance_transfer();
    check_irq(transfer_address);
    return value;
}

fn set_low(target: *u32, value: u16) void {
    target.* = (target.* & 0xffff0000) | value;
}

fn set_high(target: *u32, value: u32) void {
    target.* = (target.* & 0x0000ffff) | (value << 16);
}

pub fn write(address: u32, value: u16) void {
    const a = address & 0x3ff;
    if (a >= 0x200) {
        if (a < 0x260) {
            voices[(a - 0x200) >> 2].sweep[(a & 2) >> 1].current = value;
        } else if (a < 0x280) {
            aux[(a & 0x1f) >> 1] = value;
        }
        return;
    }
    if (a < 0x180) {
        const v = &voices[a >> 4];
        switch (a & 0xf) {
            0x00, 0x02 => v.sweep[(a & 2) >> 1].control = value,
            0x04 => v.pitch = value,
            0x06 => v.start = (@as(u32, value) << 2) & 0x3ffff,
            0x08 => set_low(&v.envelope_control, value),
            0x0a => set_high(&v.envelope_control, value),
            0x0c => v.level = value,
            0x0e => {
                v.loop = (@as(u32, value) << 2) & 0x3ffff;
                v.ignore_loop = true;
            },
            else => {},
        }
    } else {
        switch (a & 0x7f) {
            0x00, 0x02 => global_sweep[(a & 2) >> 1].control = value,
            0x04 => reverb_volume[0] = signed16(value),
            0x06 => reverb_volume[1] = signed16(value),
            0x08 => set_low(&key_on, value),
            0x0a => set_high(&key_on, value & 0xff),
            0x0c => set_low(&key_off, value),
            0x0e => set_high(&key_off, value & 0xff),
            0x10 => set_low(&modulation_mask, value),
            0x12 => set_high(&modulation_mask, value & 0xff),
            0x14 => set_low(&noise_mask, value),
            0x16 => set_high(&noise_mask, value & 0xff),
            0x18 => set_low(&reverb_mask, value),
            0x1a => set_high(&reverb_mask, value & 0xff),
            0x1c => set_low(&block_end, value),
            0x1e => set_high(&block_end, value),
            0x22 => {
                reverb_base = (@as(u32, value) << 2) & 0x3ffff;
                reverb_current = reverb_base;
            },
            0x24 => {
                irq_address = (@as(u32, value) << 2) & 0x3ffff;
                check_irq(transfer_address);
            },
            0x26 => {
                transfer_address = (@as(u32, value) << 2) & 0x3ffff;
                check_irq(transfer_address);
            },
            0x28 => {
                write_memory(transfer_address, value);
                advance_transfer();
                check_irq(transfer_address);
            },
            0x2a => {
                control = value;
                if (value & 0x40 == 0) {
                    irq_asserted = false;
                    irq.set(irq.SPU, false);
                }
                check_irq(transfer_address);
            },
            0x30 => cd_volume[0] = signed16(value),
            0x32 => cd_volume[1] = signed16(value),
            0x38, 0x3a => global_sweep[(a & 2) >> 1].current = value,
            else => {},
        }
    }
    regs[(a & 0x1ff) >> 1] = value;
}

fn status() u16 {
    var value: u16 = control & 0x3f;
    if (irq_asserted) {
        value = value | 0x40;
    }
    if (regs[0xd6] == 0x4 and capture & 0x100 != 0) {
        value = value | 0x800;
    }
    return value;
}

pub fn read(address: u32) u16 {
    const a = address & 0x3ff;
    if (a >= 0x200) {
        if (a < 0x260) {
            return voices[(a - 0x200) >> 2].sweep[(a & 2) >> 1].current;
        }
        return if (a < 0x280) aux[(a & 0x1f) >> 1] else 0xffff;
    }
    if (a < 0x180) {
        const v = &voices[a >> 4];
        if (a & 0xf == 0x0c) {
            return v.level;
        }
        if (a & 0xf == 0x0e) {
            return @truncate(v.loop >> 2);
        }
    } else {
        switch (a & 0x7f) {
            0x1c => return @truncate(block_end),
            0x1e => return @truncate(block_end >> 16),
            0x28 => {
                const value = read_memory(transfer_address);
                advance_transfer();
                check_irq(transfer_address);
                return value;
            },
            0x2a => return control,
            0x2e => return status(),
            0x3c => return 0,
            0x38, 0x3a => return global_sweep[(a & 2) >> 1].current,
            else => {},
        }
    }
    return regs[(a & 0x1ff) >> 1];
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &output_frames,
        &voices,
        &noise_divider,
        &noise_counter,
        &noise,
        &modulation_mask,
        &noise_mask,
        &reverb_mask,
        &reverb_base,
        &global_sweep,
        &reverb_volume,
        &cd_volume,
        &irq_address,
        &transfer_address,
        &control,
        &key_on,
        &key_off,
        &block_end,
        &capture,
        &regs,
        &aux,
        &reverb_input,
        &reverb_output,
        &input_zeros,
        &output_zeros,
        &reverb_position,
        &reverb_current,
        &irq_asserted,
        &divider,
        &memory,
    });
}
