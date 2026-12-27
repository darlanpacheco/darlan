const std = @import("std");
const tables = @import("qsound_tables.zig");
const rom = @import("rom.zig");

pub const SAMPLE_RATE: u32 = 24038;
pub const BUFFER_FRAMES: usize = 2048;

const STATE_INIT1: u16 = 0x288;
const STATE_INIT2: u16 = 0x61A;
const STATE_REFRESH1: u16 = 0x039;
const STATE_REFRESH2: u16 = 0x04F;
const STATE_NORMAL1: u16 = 0x314;
const STATE_NORMAL2: u16 = 0x6B2;

const Voice = struct {
    bank: u16,
    addr: i16,
    phase: u16,
    rate: u16,
    loop_len: i16,
    end_addr: i16,
    volume: i16,
    echo: i16,
};

const Adpcm = struct {
    start_addr: u16,
    end_addr: u16,
    bank: u16,
    volume: i16,
    flag: u16,
    cur_vol: i16,
    step_size: i16,
    cur_addr: u16,
};

const Fir = struct {
    tap_count: i32,
    delay_pos: i32,
    table_pos: i16,
    taps: [95]i16,
    delay_line: [95]i16,
};

const Delay = struct {
    delay: i16,
    volume: i16,
    write_pos: i16,
    read_pos: i16,
    delay_line: [51]i16,
};

const Echo = struct {
    end_pos: u16,
    feedback: i16,
    length: i16,
    last_sample: i16,
    delay_line: [1024]i16,
    delay_pos: i16,
};

const voice_zero = Voice{ .bank = 0, .addr = 0, .phase = 0, .rate = 0, .loop_len = 0, .end_addr = 0, .volume = 0, .echo = 0 };
const adpcm_zero = Adpcm{ .start_addr = 0, .end_addr = 0, .bank = 0, .volume = 0, .flag = 0, .cur_vol = 0, .step_size = 0, .cur_addr = 0 };
const fir_zero = Fir{ .tap_count = 0, .delay_pos = 0, .table_pos = 0, .taps = @splat(0), .delay_line = @splat(0) };
const delay_zero = Delay{ .delay = 0, .volume = 0, .write_pos = 0, .read_pos = 0, .delay_line = @splat(0) };
const echo_zero = Echo{ .end_pos = 0, .feedback = 0, .length = 0, .last_sample = 0, .delay_line = @splat(0), .delay_pos = 0 };

var out: [2]i16 = .{ 0, 0 };
var voice: [16]Voice = @splat(voice_zero);
var adpcm: [3]Adpcm = @splat(adpcm_zero);
var voice_pan: [19]u16 = @splat(0);
var voice_output: [19]i16 = @splat(0);
var echo_line: Echo = echo_zero;
var filter: [2]Fir = @splat(fir_zero);
var alt_filter: [2]Fir = @splat(fir_zero);
var wet: [2]Delay = @splat(delay_zero);
var dry: [2]Delay = @splat(delay_zero);
var state: u16 = 0;
var next_state: u16 = 0;
var delay_update_flag: u16 = 0;
var state_counter: i32 = 0;
pub var ready_flag: u32 = 0;

var pan_tables: [2][2][98]i16 = undefined;
var produced: u64 = 0;

pub var buffer: [BUFFER_FRAMES * 2]i16 = undefined;
pub var buffer_frames: usize = 0;

fn clamp32(value: i32, low: i32, high: i32) i32 {
    if (value > high) {
        return high;
    }
    if (value < low) {
        return low;
    }
    return value;
}

fn trunc16(value: i32) i16 {
    return @truncate(value);
}

pub fn reset() void {
    ready_flag = 0;
    out = .{ 0, 0 };
    state = 0;
    state_counter = 0;
    produced = 0;
    buffer_frames = 0;
    next_state = 0;
    delay_update_flag = 0;
    voice = @splat(voice_zero);
    adpcm = @splat(adpcm_zero);
    voice_pan = @splat(0);
    voice_output = @splat(0);
    echo_line = echo_zero;
    filter = @splat(fir_zero);
    alt_filter = @splat(fir_zero);
    wet = @splat(delay_zero);
    dry = @splat(delay_zero);
    for (0..33) |index| {
        pan_tables[0][0][index] = tables.dry_mix[index];
        pan_tables[1][0][index] = tables.dry_mix[32 - index];
        pan_tables[0][1][index] = tables.wet_mix[index];
        pan_tables[1][1][index] = tables.wet_mix[32 - index];
        pan_tables[0][0][index + 0x30] = tables.linear_mix[index];
        pan_tables[1][0][index + 0x30] = tables.linear_mix[32 - index];
    }
}

pub fn write_register(address: u32, value: u32) void {
    const word: u16 = @truncate(value);
    const signed: i16 = @bitCast(word);
    if (address < 0x80) {
        const index = address >> 3;
        switch (address & 7) {
            0 => voice[(index + 1) % 16].bank = word,
            1 => voice[index].addr = signed,
            2 => voice[index].rate = word,
            3 => voice[index].phase = word,
            4 => voice[index].loop_len = signed,
            5 => voice[index].end_addr = signed,
            6 => voice[index].volume = signed,
            else => {},
        }
        return;
    }
    if (address < 0x93) {
        voice_pan[address - 0x80] = word;
        return;
    }
    if (address >= 0xBA and address < 0xCA) {
        voice[address - 0xBA].echo = signed;
        return;
    }
    if (address >= 0xCA and address < 0xD6) {
        const index = (address - 0xCA) >> 2;
        switch ((address - 0xCA) & 3) {
            0 => adpcm[index].start_addr = word,
            1 => adpcm[index].end_addr = word,
            2 => adpcm[index].bank = word,
            else => adpcm[index].volume = signed,
        }
        return;
    }
    switch (address) {
        0x93 => echo_line.feedback = signed,
        0xD6, 0xD7, 0xD8 => adpcm[address - 0xD6].flag = word,
        0xD9 => echo_line.end_pos = word,
        0xDA => filter[0].table_pos = signed,
        0xDB => alt_filter[0].table_pos = signed,
        0xDC => filter[1].table_pos = signed,
        0xDD => alt_filter[1].table_pos = signed,
        0xDE => wet[0].delay = signed,
        0xDF => dry[0].delay = signed,
        0xE0 => wet[1].delay = signed,
        0xE1 => dry[1].delay = signed,
        0xE2 => delay_update_flag = word,
        0xE3 => next_state = word,
        0xE4 => wet[0].volume = signed,
        0xE5 => dry[0].volume = signed,
        0xE6 => wet[1].volume = signed,
        0xE7 => dry[1].volume = signed,
        else => return,
    }
}

fn get_sample(bank: u16, address: u16) i16 {
    if (rom.qsound_length == 0) {
        return 0;
    }
    if ((bank & 0x8000) == 0) {
        return 0;
    }
    const mask: u32 = @intCast(rom.qsound_length - 1);
    const rom_address = (@as(u32, bank & 0x7FFF) << 16) | address;
    const data: u16 = rom.qsound[rom_address & mask];
    return @bitCast(data << 8);
}

fn filter_table(offset: u16) ?[]const i16 {
    if (offset >= 0xF2E and offset < 0xFFF) {
        return tables.filter_data_second[offset - 0xF2E ..];
    }
    if (offset >= 0xD53) {
        const index = (offset - 0xD53) / 95;
        if (index < 5) {
            return tables.filter_data[index * 95 .. index * 95 + 95];
        }
    }
    return null;
}

fn load_taps(target: *Fir, count: usize) void {
    target.delay_pos = 0;
    target.tap_count = @intCast(count);
    const position: u16 = @bitCast(target.table_pos);
    if (filter_table(position)) |table| {
        for (0..count) |index| {
            if (index < table.len) {
                target.taps[index] = table[index];
            } else {
                target.taps[index] = 0;
            }
        }
    }
}

fn state_init() void {
    var mode: u32 = 0;
    if (state == STATE_INIT2) {
        mode = 1;
    }
    if (state_counter >= 2) {
        state_counter = 0;
        state = next_state;
        return;
    } else if (state_counter == 1) {
        state_counter = state_counter + 1;
        return;
    }
    voice = @splat(voice_zero);
    adpcm = @splat(adpcm_zero);
    filter = @splat(fir_zero);
    alt_filter = @splat(fir_zero);
    wet = @splat(delay_zero);
    dry = @splat(delay_zero);
    echo_line = echo_zero;
    for (0..19) |index| {
        voice_pan[index] = 0x120;
        voice_output[index] = 0;
    }
    for (0..16) |index| {
        voice[index].bank = 0x8000;
    }
    for (0..3) |index| {
        adpcm[index].bank = 0x8000;
    }
    if (mode == 0) {
        wet[0].delay = 0;
        dry[0].delay = 46;
        wet[1].delay = 0;
        dry[1].delay = 48;
        filter[0].table_pos = @bitCast(@as(u16, 0xDB2));
        filter[1].table_pos = @bitCast(@as(u16, 0xE11));
        echo_line.end_pos = 0x554 + 6;
        next_state = STATE_REFRESH1;
    } else {
        wet[0].delay = 1;
        dry[0].delay = 0;
        wet[1].delay = 0;
        dry[1].delay = 0;
        filter[0].table_pos = @bitCast(@as(u16, 0xF73));
        filter[1].table_pos = @bitCast(@as(u16, 0xFA4));
        alt_filter[0].table_pos = @bitCast(@as(u16, 0xF73));
        alt_filter[1].table_pos = @bitCast(@as(u16, 0xFA4));
        echo_line.end_pos = 0x53C + 6;
        next_state = STATE_REFRESH2;
    }
    wet[0].volume = 0x3FFF;
    dry[0].volume = 0x3FFF;
    wet[1].volume = 0x3FFF;
    dry[1].volume = 0x3FFF;
    delay_update_flag = 1;
    ready_flag = 0;
    state_counter = 1;
}

fn state_refresh_first() void {
    for (0..2) |channel| {
        load_taps(&filter[channel], 95);
    }
    state = STATE_NORMAL1;
    next_state = STATE_NORMAL1;
}

fn state_refresh_second() void {
    for (0..2) |channel| {
        load_taps(&filter[channel], 45);
        load_taps(&alt_filter[channel], 44);
    }
    state = STATE_NORMAL2;
    next_state = STATE_NORMAL2;
}

fn pcm_update(index: usize, echo_input: *i32) i16 {
    const v = &voice[index];
    const output = trunc16((@as(i32, v.volume) *% @as(i32, get_sample(v.bank, @bitCast(v.addr)))) >> 14);
    echo_input.* = echo_input.* +% ((@as(i32, output) *% @as(i32, v.echo)) << 2);
    const position: i32 = (@as(i32, v.addr) << 12) | @as(i32, v.phase >> 4);
    var new_phase: i32 = @as(i32, v.rate) +% position;
    if ((new_phase >> 12) >= @as(i32, v.end_addr)) {
        new_phase = new_phase -% (@as(i32, v.loop_len) << 12);
    }
    new_phase = clamp32(new_phase, -0x8000000, 0x7FFFFFF);
    v.addr = trunc16(new_phase >> 12);
    v.phase = @truncate(@as(u32, @bitCast(new_phase << 4)) & 0xFFFF);
    return output;
}

fn adpcm_update(index: usize, nibble: bool) void {
    const v = &adpcm[index];
    var step: i8 = 0;
    if (!nibble) {
        if (v.cur_addr == v.end_addr) {
            v.cur_vol = 0;
        }
        if (v.flag != 0) {
            voice_output[16 + index] = 0;
            v.flag = 0;
            v.step_size = 10;
            v.cur_vol = v.volume;
            v.cur_addr = v.start_addr;
        }
        step = @truncate(@as(i32, get_sample(v.bank, v.cur_addr)) >> 8);
    } else {
        const address = v.cur_addr;
        v.cur_addr = v.cur_addr +% 1;
        step = @truncate(@as(i32, get_sample(v.bank, address)) >> 4);
    }
    step = step >> 4;
    const step_wide: i32 = step;
    const magnitude: i32 = @intCast(@abs(step_wide << 1));
    var delta: i32 = ((1 + magnitude) * @as(i32, v.step_size)) >> 1;
    if (step <= 0) {
        delta = -delta;
    }
    delta = delta + voice_output[16 + index];
    delta = clamp32(delta, -32768, 32767);
    voice_output[16 + index] = trunc16((delta * @as(i32, v.cur_vol)) >> 16);
    const table_index: usize = @intCast(8 + step_wide);
    var next_step: i32 = (@as(i32, tables.adpcm_steps[table_index]) * @as(i32, v.step_size)) >> 6;
    next_step = clamp32(next_step, 1, 2000);
    v.step_size = trunc16(next_step);
}

fn echo(input: i32) i16 {
    const e = &echo_line;
    var old_sample: i32 = e.delay_line[@intCast(e.delay_pos)];
    const last_sample: i32 = e.last_sample;
    e.last_sample = trunc16(old_sample);
    old_sample = (old_sample + last_sample) >> 1;
    const new_sample: i32 = input +% ((old_sample *% @as(i32, e.feedback)) << 2);
    e.delay_line[@intCast(e.delay_pos)] = trunc16(new_sample >> 16);
    e.delay_pos = e.delay_pos + 1;
    if (e.delay_pos >= e.length) {
        e.delay_pos = 0;
    }
    return trunc16(old_sample);
}

fn fir(f: *Fir, input: i16) i32 {
    var output: i32 = 0;
    var last: i32 = f.tap_count - 1;
    if (last < 0) {
        last = 0;
    }
    var tap: usize = 0;
    for (0..@intCast(last)) |_| {
        output = output -% ((@as(i32, f.taps[tap]) *% @as(i32, f.delay_line[@intCast(f.delay_pos)])) << 2);
        f.delay_pos = f.delay_pos + 1;
        if (f.delay_pos >= last) {
            f.delay_pos = 0;
        }
        tap = tap + 1;
    }
    output = output -% ((@as(i32, f.taps[tap]) *% @as(i32, input)) << 2);
    f.delay_line[@intCast(f.delay_pos)] = input;
    f.delay_pos = f.delay_pos + 1;
    if (f.delay_pos >= last) {
        f.delay_pos = 0;
    }
    return output;
}

fn delay(d: *Delay, input: i32) i32 {
    d.delay_line[@intCast(d.write_pos)] = trunc16(input >> 16);
    d.write_pos = d.write_pos + 1;
    if (d.write_pos >= 51) {
        d.write_pos = 0;
    }
    const output = @as(i32, d.delay_line[@intCast(d.read_pos)]) *% @as(i32, d.volume);
    d.read_pos = d.read_pos + 1;
    if (d.read_pos >= 51) {
        d.read_pos = 0;
    }
    return output;
}

fn update_delay(d: *Delay) void {
    var position: i32 = @rem(@as(i32, d.write_pos) - @as(i32, d.delay), 51);
    if (position < 0) {
        position = position + 51;
    }
    d.read_pos = @intCast(position);
}

fn state_normal_update() void {
    ready_flag = 0x80;
    var length: i32 = 0;
    if (state == STATE_NORMAL2) {
        length = @as(i32, echo_line.end_pos) - 0x53C;
    } else {
        length = @as(i32, echo_line.end_pos) - 0x554;
    }
    echo_line.length = @intCast(clamp32(length, 0, 1024));
    var echo_input: i32 = 0;
    for (0..16) |index| {
        voice_output[index] = pcm_update(index, &echo_input);
    }
    const counter: usize = @intCast(state_counter);
    adpcm_update(counter % 3, (counter / 3) != 0);
    const echo_output = echo(echo_input);
    for (0..2) |channel| {
        var wet_sum: i32 = 0;
        var dry_sum: i32 = 0;
        if (channel == 1) {
            wet_sum = @as(i32, echo_output) << 14;
        } else {
            dry_sum = @as(i32, echo_output) << 14;
        }
        for (0..19) |index| {
            var pan_index: u16 = voice_pan[index] -% 0x110;
            if (pan_index > 97) {
                pan_index = 97;
            }
            dry_sum = dry_sum -% (@as(i32, voice_output[index]) *% @as(i32, pan_tables[channel][0][pan_index]));
            wet_sum = wet_sum -% (@as(i32, voice_output[index]) *% @as(i32, pan_tables[channel][1][pan_index]));
        }
        dry_sum = clamp32(dry_sum, -0x1FFFFFFF, 0x1FFFFFFF) << 2;
        wet_sum = clamp32(wet_sum, -0x1FFFFFFF, 0x1FFFFFFF) << 2;
        wet_sum = fir(&filter[channel], trunc16(wet_sum >> 16));
        if (state == STATE_NORMAL2) {
            dry_sum = fir(&alt_filter[channel], trunc16(dry_sum >> 16));
        }
        var output: i32 = delay(&wet[channel], wet_sum) +% delay(&dry[channel], dry_sum);
        output = ((output +% 0x2000) & ~@as(i32, 0x3FFF)) >> 14;
        out[channel] = @intCast(clamp32(output, -0x7FFF, 0x7FFF));
        if (delay_update_flag != 0) {
            update_delay(&wet[channel]);
            update_delay(&dry[channel]);
        }
    }
    delay_update_flag = 0;
    state_counter = state_counter + 1;
    if (state_counter > 5) {
        state_counter = 0;
        state = next_state;
    }
}

fn update_sample() void {
    switch (state) {
        STATE_REFRESH1 => state_refresh_first(),
        STATE_REFRESH2 => state_refresh_second(),
        STATE_NORMAL1, STATE_NORMAL2 => state_normal_update(),
        else => state_init(),
    }
}

fn clip(value: i32) i16 {
    return @intCast(clamp32(value, -32768, 32767));
}

pub fn update(target: u64) void {
    for (0..std.math.maxInt(usize)) |_| {
        if (produced >= target) {
            break;
        }
        update_sample();
        produced = produced + 1;
        if (buffer_frames < BUFFER_FRAMES) {
            buffer[buffer_frames * 2] = clip(@as(i32, out[0]));
            buffer[buffer_frames * 2 + 1] = clip(@as(i32, out[1]));
            buffer_frames = buffer_frames + 1;
        }
    }
}

pub fn take_samples() []const i16 {
    const count = buffer_frames * 2;
    buffer_frames = 0;
    return buffer[0..count];
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &out,
        &voice,
        &adpcm,
        &voice_pan,
        &voice_output,
        &echo_line,
        &filter,
        &alt_filter,
        &wet,
        &dry,
        &state,
        &next_state,
        &delay_update_flag,
        &state_counter,
        &ready_flag,
        &produced,
        &buffer,
        &buffer_frames,
    });
}
