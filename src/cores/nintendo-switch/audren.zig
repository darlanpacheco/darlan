const kernel = @import("kernel.zig");
const audio = @import("audio.zig");
const tables = @import("audren_tables.zig");

const RESULT_INVALID_UPDATE_INFO: u32 = 0x5299;
const CURRENT_REVISION: u32 = 15;
const MAX_CHANNELS: usize = 6;
const MAX_MIX_BUFFERS: usize = 24;
const MAX_WAVE_BUFFERS: u32 = 4;
const MAX_VOICES: usize = 512;
const MAX_MIXES: usize = 256;
const MAX_EFFECTS: usize = 256;
const MAX_SINKS: usize = 32;
const MAX_POOLS: usize = 3072;
const MAX_SAMPLES: usize = 960;
const MAX_BUFFERS: usize = 160;
const TEMP_BUFFER_SIZE: usize = 0x3F00;
const UNUSED_MIX: i32 = 0x7FFFFFFF;
const UNUSED_SPLITTER: i32 = -1;
const FINAL_MIX: i32 = 0;
const INVALID_DISTANCE: i32 = -2147483648;

const PLAY_STARTED: u8 = 0;
const PLAY_STOPPED: u8 = 1;
const PLAY_REQUEST_STOP: u8 = 2;
const PLAY_PAUSED: u8 = 3;

const FORMAT_PCM16: u8 = 2;
const FORMAT_FLOAT: u8 = 5;
const FORMAT_ADPCM: u8 = 6;

const EFFECT_MIX: u8 = 1;
const EFFECT_DELAY: u8 = 3;
const EFFECT_REVERB: u8 = 4;
const EFFECT_I3DL2: u8 = 5;
const EFFECT_BIQUAD: u8 = 6;
const EFFECT_LIMITER: u8 = 7;

const USAGE_INVALID: u8 = 0;
const USAGE_NEW: u8 = 1;
const USAGE_ENABLED: u8 = 2;
const USAGE_DISABLED: u8 = 3;

const SINK_INVALID: u8 = 0;
const SINK_DEVICE: u8 = 1;

const POOL_REQUEST_DETACH: u32 = 2;
const POOL_DETACHED: u32 = 3;
const POOL_REQUEST_ATTACH: u32 = 4;
const POOL_ATTACHED: u32 = 5;

const Biquad = struct {
    enabled: bool = false,
    b: [3]i16 = @splat(0),
    a: [2]i16 = @splat(0),
    fb: [3]f32 = @splat(0),
    fa: [2]f32 = @splat(0),
};

const BiquadState = struct {
    s: [4]i64 = @splat(0),
};

const WaveBuffer = struct {
    address: u64 = 0,
    size: u64 = 0,
    context: u64 = 0,
    context_size: u64 = 0,
    start_offset: u32 = 0,
    end_offset: u32 = 0,
    loop: bool = false,
    stream_ended: bool = false,
    sent_to_dsp: bool = true,
    loop_start: u32 = 0,
    loop_end: u32 = 0,
    loop_count: i32 = 0,
};

const VoiceState = struct {
    played_sample_count: u64 = 0,
    offset: u32 = 0,
    wave_buffer_index: u32 = 0,
    wave_buffer_valid: [MAX_WAVE_BUFFERS]bool = @splat(false),
    wave_buffers_consumed: u32 = 0,
    sample_history: [8]i16 = @splat(0),
    fraction: i64 = 0,
    adpcm_header: u16 = 0,
    adpcm_yn0: i16 = 0,
    adpcm_yn1: i16 = 0,
    biquads: [2]BiquadState = @splat(.{}),
    loop_count: i32 = 0,
    previous_samples: [MAX_MIX_BUFFERS]i32 = @splat(0),
};

const ChannelResource = struct {
    in_use: bool = false,
    mix_volumes: [MAX_MIX_BUFFERS]f32 = @splat(0),
    prev_mix_volumes: [MAX_MIX_BUFFERS]f32 = @splat(0),
};

const Voice = struct {
    in_use: bool = false,
    is_new: bool = false,
    id: u32 = 0,
    node_id: u32 = 0,
    play_state: u8 = PLAY_STOPPED,
    last_play_state: u8 = PLAY_STOPPED,
    src_quality: u8 = 0,
    priority: i32 = 0xFF,
    sort_order: i32 = 0,
    sample_format: u8 = 0,
    sample_rate: u32 = 0,
    channel_count: i32 = 0,
    wave_buffer_count: u32 = 0,
    wave_buffer_index: u32 = 0,
    pitch: f32 = 0,
    volume: f32 = 0,
    prev_volume: f32 = 0,
    mix_id: i32 = UNUSED_MIX,
    splitter_id: i32 = UNUSED_SPLITTER,
    biquads: [2]Biquad = @splat(.{}),
    biquad_initialized: [2]bool = @splat(false),
    use_float_biquads: bool = false,
    voice_dropped: bool = false,
    data_unmapped: bool = false,
    buffer_unmapped: bool = false,
    flush_buffer_count: u32 = 0,
    data_address: u64 = 0,
    data_size: u64 = 0,
    flags: u8 = 0,
    was_playing: bool = false,
    channel_resource_ids: [MAX_CHANNELS]u32 = @splat(0),
    wavebuffers: [MAX_WAVE_BUFFERS]WaveBuffer = @splat(.{}),
};

const Mix = struct {
    in_use: bool = false,
    volume: f32 = 0,
    sample_rate: u32 = 0,
    buffer_count: i32 = 0,
    mix_id: i32 = UNUSED_MIX,
    node_id: i32 = 0,
    mix_volumes: [MAX_MIX_BUFFERS][MAX_MIX_BUFFERS]f32 = @splat(@splat(0)),
    dst_mix_id: i32 = UNUSED_MIX,
    dst_splitter_id: i32 = UNUSED_SPLITTER,
    buffer_offset: i32 = 0,
    distance: i32 = INVALID_DISTANCE,
    effect_order: [MAX_EFFECTS]i32 = @splat(-1),
};

const Effect = struct {
    kind: u8 = 0,
    enabled: bool = false,
    mix_id: i32 = UNUSED_MIX,
    process_order: i32 = -1,
    usage: u8 = USAGE_INVALID,
    parameter: [0xA0]u8 = @splat(0),
    biquad_state: [MAX_CHANNELS]BiquadState = @splat(.{}),
};

const Sink = struct {
    kind: u8 = SINK_INVALID,
    in_use: bool = false,
    node_id: u32 = 0,
    input_count: u32 = 0,
    inputs: [MAX_CHANNELS]i8 = @splat(0),
    downmix_enabled: bool = false,
    downmix_coeff: [4]i32 = @splat(0),
};

const Pool = struct {
    address: u64 = 0,
    size: u64 = 0,
};

pub var sample_rate: u32 = 48000;
pub var sample_count: u32 = 240;
pub var mix_buffer_count: u32 = 0;
pub var sub_mix_count: u32 = 0;
pub var voice_count: u32 = 0;
pub var sink_count: u32 = 0;
pub var effect_count: u32 = 0;
pub var revision: u32 = 0;
pub var active: bool = false;

var user_revision: u32 = 0;
var force_mapping: bool = false;
var frames_elapsed: u64 = 0;
var cursor: u64 = 0;

var voices: [MAX_VOICES]Voice = @splat(.{});
var sorted_voices: [MAX_VOICES]u32 = @splat(0);
var voice_states: [MAX_VOICES]VoiceState = @splat(.{});
var channel_resources: [MAX_VOICES]ChannelResource = @splat(.{});
var mixes: [MAX_MIXES]Mix = @splat(.{});
var sorted_mixes: [MAX_MIXES]u32 = @splat(0);
var effects: [MAX_EFFECTS]Effect = @splat(.{});
var sinks: [MAX_SINKS]Sink = @splat(.{});
var pools: [MAX_POOLS]Pool = @splat(.{});
var depop: [MAX_BUFFERS]i32 = @splat(0);
var mix_buffers: [MAX_BUFFERS * MAX_SAMPLES]i32 = @splat(0);
var temp_buffer: [TEMP_BUFFER_SIZE + 16]i16 = @splat(0);
var out_left: [MAX_SAMPLES]i32 = @splat(0);
var out_right: [MAX_SAMPLES]i32 = @splat(0);

fn rd8(address: u64) u8 {
    return @truncate(kernel.memory.read(address, 1));
}

fn rd16(address: u64) u16 {
    return @truncate(kernel.memory.read(address, 2));
}

fn rd32(address: u64) u32 {
    return @truncate(kernel.memory.read(address, 4));
}

fn rd64(address: u64) u64 {
    return kernel.memory.read(address, 8);
}

fn rdf(address: u64) f32 {
    return @bitCast(rd32(address));
}

fn rds8(address: u64) i8 {
    return @bitCast(rd8(address));
}

fn rds16(address: u64) i16 {
    return @bitCast(rd16(address));
}

fn rds32(address: u64) i32 {
    return @bitCast(rd32(address));
}

fn zero_memory(address: u64, size: u64) void {
    var done: u64 = 0;
    for (0..size / 8 + 2) |_| {
        if (done + 8 > size) {
            break;
        }
        kernel.memory.write(address + done, 8, 0);
        done = done + 8;
    }
    for (done..size) |i| {
        kernel.memory.write(address + i, 1, 0);
    }
}

fn revision_number(value: u32) u32 {
    if (value >= 0x100) {
        return (value -% 0x30564552) >> 24;
    }
    return value;
}

fn magic_of(number: u32) u32 {
    return 0x00564552 | ((0x30 + number) << 24);
}

fn feature(minimum: u32) bool {
    return minimum <= user_revision;
}

fn f32_to_i64(value: f32) i64 {
    if (value != value) {
        return 0;
    }
    if (value >= 9.0e18) {
        return 9000000000000000000;
    }
    if (value <= -9.0e18) {
        return -9000000000000000000;
    }
    return @intFromFloat(value);
}

fn to_fixed(value: f32, q: u6) i64 {
    const one: f32 = @floatFromInt(@as(i64, 1) << q);
    return f32_to_i64(value * one);
}

fn fixed_to_int(data: i64, q: u6) i32 {
    const mask: i64 = (@as(i64, 1) << q) - 1;
    const rounded = data +% ((data & mask) >> 1);
    return @truncate(rounded >> q);
}

pub fn open(params: [13]u32) void {
    sample_rate = params[0];
    sample_count = params[1];
    mix_buffer_count = params[2];
    sub_mix_count = params[3];
    voice_count = @min(params[4], MAX_VOICES);
    sink_count = @min(params[5], MAX_SINKS);
    effect_count = @min(params[6], MAX_EFFECTS);
    revision = params[12];
    user_revision = revision_number(params[12]);
    sample_count = @min(sample_count, MAX_SAMPLES);
    mix_buffer_count = @min(mix_buffer_count, MAX_BUFFERS - MAX_CHANNELS);
    voices = @splat(.{});
    voice_states = @splat(.{});
    channel_resources = @splat(.{});
    mixes = @splat(.{});
    effects = @splat(.{});
    sinks = @splat(.{});
    pools = @splat(.{});
    depop = @splat(0);
    for (0..MAX_MIXES) |i| {
        sorted_mixes[i] = @intCast(i);
    }
    frames_elapsed = 0;
    cursor = 0;
    active = false;
    force_mapping = false;
}

pub fn start() void {
    frames_elapsed = 0;
    active = true;
}

pub fn stop() void {
    active = false;
}

pub fn frame_ticks() u64 {
    if (sample_rate == 0) {
        return 96000;
    }
    return @as(u64, sample_count) * 19200000 / sample_rate;
}

fn pool_count() u32 {
    return @min(effect_count + voice_count * MAX_WAVE_BUFFERS, MAX_POOLS);
}

fn try_attach(address: u64, size: u64) bool {
    if (address == 0) {
        return force_mapping;
    }
    for (0..pool_count()) |i| {
        if (pools[i].address <= address and address + size <= pools[i].address + pools[i].size) {
            return true;
        }
    }
    return force_mapping;
}

fn update_pools(ip: u64, op: u64, count: u32) void {
    for (0..count) |i| {
        const entry = ip + i * 0x20;
        const address = rd64(entry);
        const size = rd64(entry + 8);
        const state = rd32(entry + 0x10);
        if (state != POOL_REQUEST_ATTACH and state != POOL_REQUEST_DETACH) {
            continue;
        }
        if (address == 0 or size == 0 or (address & 0xFFF) != 0 or (size & 0xFFF) != 0) {
            continue;
        }
        if (state == POOL_REQUEST_ATTACH) {
            pools[i] = .{ .address = address, .size = size };
            kernel.memory.write(op + i * 0x10, 4, POOL_ATTACHED);
        } else if (pools[i].address == address and pools[i].size == size) {
            pools[i] = .{};
            kernel.memory.write(op + i * 0x10, 4, POOL_DETACHED);
        }
    }
}

fn read_wave_buffer(address: u64) WaveBuffer {
    return .{
        .address = rd64(address),
        .size = rd64(address + 8),
        .start_offset = rd32(address + 0x10),
        .end_offset = rd32(address + 0x14),
        .loop = rd8(address + 0x18) != 0,
        .stream_ended = rd8(address + 0x19) != 0,
        .sent_to_dsp = rd8(address + 0x1A) != 0,
        .loop_count = rds32(address + 0x1C),
        .context = rd64(address + 0x20),
        .context_size = rd64(address + 0x28),
        .loop_start = rd32(address + 0x30),
        .loop_end = rd32(address + 0x34),
    };
}

fn adpcm_valid(wave: WaveBuffer) bool {
    const start_frame = wave.start_offset / 14;
    const start_rest = wave.start_offset % 14;
    const start_extra: u64 = if (start_rest == 0) 0 else start_rest / 2 + 1 + start_rest % 2;
    const end_frame = wave.end_offset / 14;
    const end_rest = wave.end_offset % 14;
    const end_extra: u64 = if (end_rest == 0) 0 else end_rest / 2 + 1 + end_rest % 2;
    const first = @as(u64, start_frame) * 8 + start_extra;
    const end = @as(u64, end_frame) * 8 + end_extra;
    return first <= wave.size and end <= wave.size;
}

fn update_wave_buffer(voice: *Voice, index: usize, wave: WaveBuffer, valid: bool) void {
    const target = &voice.wavebuffers[index];
    if (!valid and target.sent_to_dsp and target.address != 0) {
        target.address = 0;
        target.size = 0;
    }
    if (!(!wave.sent_to_dsp or voice.buffer_unmapped)) {
        return;
    }
    const start_signed: i32 = @bitCast(wave.start_offset);
    const end_signed: i32 = @bitCast(wave.end_offset);
    if (voice.sample_format == FORMAT_PCM16) {
        if (@as(u64, wave.start_offset) * 2 > wave.size or @as(u64, wave.end_offset) * 2 > wave.size) {
            return;
        }
    } else if (voice.sample_format == FORMAT_FLOAT) {
        if (@as(u64, wave.start_offset) * 4 > wave.size or @as(u64, wave.end_offset) * 4 > wave.size) {
            return;
        }
    } else if (voice.sample_format == FORMAT_ADPCM) {
        if (!adpcm_valid(wave)) {
            return;
        }
    }
    if (start_signed < 0 or end_signed < 0) {
        return;
    }
    target.start_offset = wave.start_offset;
    target.end_offset = wave.end_offset;
    target.loop = wave.loop;
    target.stream_ended = wave.stream_ended;
    target.sent_to_dsp = false;
    target.loop_start = wave.loop_start;
    target.loop_end = wave.loop_end;
    target.loop_count = wave.loop_count;
    target.address = wave.address;
    target.size = wave.size;
    voice.buffer_unmapped = !try_attach(wave.address, wave.size);
    if (voice.sample_format == FORMAT_ADPCM and feature(2) and wave.context != 0) {
        target.context = wave.context;
        target.context_size = wave.context_size;
        voice.buffer_unmapped = !try_attach(wave.context, wave.context_size) or voice.data_unmapped;
    } else {
        target.context = 0;
        target.context_size = 0;
    }
}

fn clamp_q14(value: f32) i16 {
    const scaled = value * 16384.0;
    if (scaled != scaled) {
        return 0;
    }
    return @intFromFloat(@max(-32768.0, @min(32767.0, scaled)));
}

fn update_voices(ip: u64, op: u64) u64 {
    for (0..voice_count) |i| {
        voices[i].in_use = false;
    }
    const v2 = feature(15);
    const stride: u64 = if (v2) 0x188 else 0x170;
    for (0..voice_count) |i| {
        const entry = ip + i * stride;
        const in_use = rd8(entry + 9) != 0;
        if (!in_use) {
            continue;
        }
        const id = rd32(entry);
        if (id >= voice_count) {
            continue;
        }
        const is_new = rd8(entry + 8) != 0;
        const channel_count = rd32(entry + 0x18);
        const resource_base: u64 = if (v2) 0x158 else 0x140;
        const wave_base: u64 = if (v2) 0x78 else 0x60;
        var resource_ids: [MAX_CHANNELS]u32 = @splat(0);
        for (0..MAX_CHANNELS) |c| {
            resource_ids[c] = rd32(entry + resource_base + c * 4);
        }
        const voice = &voices[id];
        const channels: usize = @min(channel_count, MAX_CHANNELS);
        if (is_new) {
            voice.* = .{};
            for (0..channels) |c| {
                if (resource_ids[c] < MAX_VOICES) {
                    voice_states[resource_ids[c]] = .{};
                }
            }
        }
        voice.in_use = true;
        voice.id = id;
        voice.node_id = rd32(entry + 4);
        const play_state = rd8(entry + 0xA);
        voice.last_play_state = voice.play_state;
        if (play_state == 0) {
            voice.play_state = PLAY_STARTED;
        } else if (play_state == 1) {
            if (voice.play_state != PLAY_STOPPED) {
                voice.play_state = PLAY_REQUEST_STOP;
            }
        } else if (play_state == 2) {
            voice.play_state = PLAY_PAUSED;
        }
        const quality: u8 = rd8(entry + (if (v2) @as(u64, 0x176) else 0x15E));
        if (quality <= 2) {
            voice.src_quality = quality;
        }
        voice.priority = rds32(entry + 0x10);
        voice.sort_order = rds32(entry + 0x14);
        voice.sample_rate = rd32(entry + 0xC);
        voice.sample_format = rd8(entry + 0xB);
        voice.channel_count = @intCast(channels);
        voice.pitch = rdf(entry + 0x1C);
        voice.volume = rdf(entry + 0x20);
        for (0..2) |f| {
            if (v2) {
                const base = entry + 0x24 + f * 0x18;
                voice.biquads[f].enabled = rd8(base) != 0;
                for (0..3) |k| {
                    voice.biquads[f].fb[k] = rdf(base + 4 + k * 4);
                    voice.biquads[f].b[k] = clamp_q14(voice.biquads[f].fb[k]);
                }
                for (0..2) |k| {
                    voice.biquads[f].fa[k] = rdf(base + 0x10 + k * 4);
                    voice.biquads[f].a[k] = clamp_q14(voice.biquads[f].fa[k]);
                }
            } else {
                const base = entry + 0x24 + f * 0xC;
                voice.biquads[f].enabled = rd8(base) != 0;
                for (0..3) |k| {
                    voice.biquads[f].b[k] = rds16(base + 2 + k * 2);
                }
                for (0..2) |k| {
                    voice.biquads[f].a[k] = rds16(base + 8 + k * 2);
                }
            }
        }
        voice.use_float_biquads = v2;
        voice.wave_buffer_count = rd32(entry + (if (v2) @as(u64, 0x54) else 0x3C));
        voice.wave_buffer_index = if (v2) rd32(entry + 0x58) else rd16(entry + 0x40);
        const src_address = rd64(entry + (if (v2) @as(u64, 0x60) else 0x48));
        const src_size = rd64(entry + (if (v2) @as(u64, 0x68) else 0x50));
        if (feature(5)) {
            voice.flush_buffer_count = voice.flush_buffer_count + rd8(entry + (if (v2) @as(u64, 0x171) else 0x159));
        }
        voice.mix_id = rds32(entry + (if (v2) @as(u64, 0x70) else 0x58));
        voice.splitter_id = if (feature(2)) rds32(entry + (if (v2) @as(u64, 0x74) else 0x5C)) else UNUSED_SPLITTER;
        voice.channel_resource_ids = resource_ids;
        const flags_in = rd8(entry + (if (v2) @as(u64, 0x174) else 0x15C));
        voice.flags = 0;
        if (feature(5)) {
            voice.flags = flags_in & 3;
        }
        if (rd8(entry + (if (v2) @as(u64, 0x170) else 0x158)) != 0) {
            voice.voice_dropped = false;
        }
        if (voice.data_address != src_address or voice.data_size != src_size or voice.data_unmapped) {
            voice.data_unmapped = !try_attach(src_address, src_size);
            voice.data_address = src_address;
            voice.data_size = src_size;
        }
        if (is_new) {
            for (0..MAX_WAVE_BUFFERS) |w| {
                voice.wavebuffers[w] = .{};
            }
            for (0..channels) |c| {
                if (resource_ids[c] < MAX_VOICES) {
                    voice_states[resource_ids[c]].wave_buffer_valid = @splat(false);
                }
            }
        }
        for (0..MAX_WAVE_BUFFERS) |w| {
            const valid = resource_ids[0] < MAX_VOICES and voice_states[resource_ids[0]].wave_buffer_valid[w];
            update_wave_buffer(voice, w, read_wave_buffer(entry + wave_base + w * 0x38), valid);
        }
        const out = op + i * 0x10;
        if (is_new) {
            voice.is_new = true;
        }
        if (is_new or voice.is_new) {
            kernel.memory.write(out, 8, 0);
            kernel.memory.write(out + 8, 4, 0);
            kernel.memory.write(out + 0xC, 1, 0);
        } else {
            const state = voice_states[resource_ids[0] % MAX_VOICES];
            kernel.memory.write(out, 8, state.played_sample_count);
            kernel.memory.write(out + 8, 4, state.wave_buffers_consumed);
            kernel.memory.write(out + 0xC, 1, if (voice.voice_dropped) 1 else 0);
        }
    }
    return stride * voice_count;
}

fn update_effects(ip: u64, op: u64, renderer_active: bool) u64 {
    const v2 = feature(9);
    const out_stride: u64 = if (v2) 0x90 else 0x10;
    for (0..effect_count) |i| {
        const entry = ip + i * 0xC0;
        const kind = rd8(entry);
        const effect = &effects[i];
        if (effect.kind != kind) {
            effect.* = .{};
            effect.kind = kind;
        }
        const is_new = rd8(entry + 1) != 0;
        effect.enabled = rd8(entry + 2) != 0;
        effect.mix_id = rds32(entry + 4);
        effect.process_order = rds32(entry + 0x18);
        for (0..0xA0) |b| {
            effect.parameter[b] = rd8(entry + 0x20 + b);
        }
        if (is_new and (kind == EFFECT_DELAY or kind == EFFECT_REVERB or kind == EFFECT_I3DL2 or kind == EFFECT_LIMITER)) {
            effect.usage = USAGE_NEW;
        }
        var state: u8 = 4;
        if (renderer_active) {
            if (effect.usage != USAGE_DISABLED) {
                state = 3;
            }
        } else if (effect.usage == USAGE_NEW) {
            state = 3;
        }
        kernel.memory.write(op + i * out_stride, 1, state);
    }
    return out_stride * effect_count;
}

fn calculate_distances(count: u32) void {
    for (0..count) |i| {
        mixes[i].distance = INVALID_DISTANCE;
    }
    for (0..count) |i| {
        sorted_mixes[i] = @intCast(i);
        if (!mixes[i].in_use) {
            continue;
        }
        var mix_id = mixes[i].mix_id;
        var distance: i32 = FINAL_MIX;
        for (0..count + 1) |_| {
            if (distance >= @as(i32, @intCast(count))) {
                break;
            }
            if (mix_id == FINAL_MIX) {
                break;
            }
            if (mix_id == UNUSED_MIX or mix_id < 0 or mix_id >= @as(i32, @intCast(count))) {
                distance = INVALID_DISTANCE;
                break;
            }
            const known = mixes[@intCast(mix_id)].distance;
            if (known != INVALID_DISTANCE) {
                distance = known + 1;
                break;
            }
            distance = distance + 1;
            mix_id = mixes[@intCast(mix_id)].dst_mix_id;
        }
        if (distance >= @as(i32, @intCast(count))) {
            distance = INVALID_DISTANCE;
        }
        mixes[i].distance = distance;
    }
}

fn sort_mixes(count: u32) void {
    calculate_distances(count);
    for (1..count) |i| {
        const key = sorted_mixes[i];
        var j = i;
        for (0..count) |_| {
            if (j == 0) {
                break;
            }
            if (mixes[sorted_mixes[j - 1]].distance >= mixes[key].distance) {
                break;
            }
            sorted_mixes[j] = sorted_mixes[j - 1];
            j = j - 1;
        }
        sorted_mixes[j] = key;
    }
    var offset: i32 = 0;
    for (0..count) |i| {
        const mix = &mixes[sorted_mixes[i]];
        if (mix.in_use) {
            mix.buffer_offset = offset;
            offset = offset + mix.buffer_count;
        }
    }
}

fn update_mixes(ip: u64) ?u64 {
    var count: i32 = @intCast(sub_mix_count + 1);
    var consumed: u64 = 0;
    var base = ip;
    const dirty_only = feature(7);
    if (dirty_only) {
        count = rds32(ip + 4);
        if (count < 0 or count > 0x100) {
            return null;
        }
        consumed = 0x20;
        base = ip + 0x20;
    }
    const mix_count: u32 = @intCast(count);
    consumed = consumed + @as(u64, mix_count) * 0x930;
    if (mix_buffer_count == 0) {
        return null;
    }
    var total_buffers: u32 = 0;
    for (0..mix_count) |i| {
        const entry = base + i * 0x930;
        if (rd8(entry + 0xC) != 0) {
            total_buffers = total_buffers + rd32(entry + 8);
            const dest = rds32(entry + 0x924);
            if (dest > count and dest != UNUSED_MIX and rds32(entry + 0x10) != FINAL_MIX) {
                return null;
            }
        }
    }
    if (total_buffers > mix_buffer_count) {
        return null;
    }
    var dirty = false;
    for (0..mix_count) |i| {
        const entry = base + i * 0x930;
        const in_use = rd8(entry + 0xC) != 0;
        var index: usize = i;
        if (dirty_only) {
            const id = rds32(entry + 0x10);
            if (id < 0 or id >= count) {
                continue;
            }
            index = @intCast(id);
        }
        const mix = &mixes[index];
        if (mix.in_use != in_use) {
            mix.in_use = in_use;
            if (!in_use) {
                mix.effect_order = @splat(-1);
            }
            dirty = true;
        }
        if (!in_use) {
            continue;
        }
        mix.volume = rdf(entry);
        mix.sample_rate = rd32(entry + 4);
        mix.buffer_count = @intCast(@min(rd32(entry + 8), MAX_MIX_BUFFERS));
        mix.mix_id = rds32(entry + 0x10);
        mix.node_id = rds32(entry + 0x18);
        for (0..MAX_MIX_BUFFERS) |a| {
            for (0..MAX_MIX_BUFFERS) |b| {
                mix.mix_volumes[a][b] = rdf(entry + 0x24 + (a * MAX_MIX_BUFFERS + b) * 4);
            }
        }
        const dest_mix = rds32(entry + 0x924);
        const dest_splitter = rds32(entry + 0x928);
        if (feature(2)) {
            if (mix.dst_mix_id != dest_mix or mix.dst_splitter_id != dest_splitter) {
                mix.dst_mix_id = dest_mix;
                mix.dst_splitter_id = dest_splitter;
                dirty = true;
            }
        } else {
            if (mix.dst_mix_id != dest_mix) {
                mix.dst_mix_id = dest_mix;
                dirty = true;
            }
            mix.dst_splitter_id = UNUSED_SPLITTER;
        }
        mix.effect_order = @splat(-1);
        for (0..effect_count) |e| {
            if (mix.mix_id == effects[e].mix_id) {
                const order = effects[e].process_order;
                if (order > @as(i32, @intCast(effect_count))) {
                    break;
                }
                if (order >= 0 and order < MAX_EFFECTS) {
                    mix.effect_order[@intCast(order)] = @intCast(e);
                }
            }
        }
    }
    if (dirty) {
        sort_mixes(mix_count);
    }
    return consumed;
}

fn update_sinks(ip: u64) u64 {
    for (0..sink_count) |i| {
        const entry = ip + i * 0x140;
        const kind = rd8(entry);
        const sink = &sinks[i];
        if (sink.kind != kind) {
            sink.* = .{};
            if (kind == SINK_DEVICE) {
                sink.kind = SINK_DEVICE;
            }
        }
        if (sink.kind == SINK_DEVICE) {
            const in_use = rd8(entry + 1) != 0;
            const parameters = entry + 0x20;
            if (sink.in_use == in_use) {
                sink.downmix_enabled = rd8(parameters + 0x10B) != 0;
            } else {
                sink.kind = kind;
                sink.in_use = in_use;
                sink.node_id = rd32(entry + 4);
                sink.input_count = @min(rd32(parameters + 0x100), MAX_CHANNELS);
                for (0..MAX_CHANNELS) |c| {
                    sink.inputs[c] = rds8(parameters + 0x104 + c);
                }
                sink.downmix_enabled = rd8(parameters + 0x10B) != 0;
            }
            for (0..4) |c| {
                sink.downmix_coeff[c] = @truncate(to_fixed(rdf(parameters + 0x10C + c * 4), 16));
            }
        }
    }
    return 0x140 * @as(u64, sink_count);
}

pub fn update(input: u64, input_size: u64, output: u64, output_size: u64) u32 {
    zero_memory(output, output_size);
    const behavior_size = rd32(input + 4);
    const pool_size = rd32(input + 8);
    const voices_size = rd32(input + 0xC);
    const resources_size = rd32(input + 0x10);
    const effects_size = rd32(input + 0x14);
    const mix_size = rd32(input + 0x18);
    const sinks_size = rd32(input + 0x1C);
    const performance_size = rd32(input + 0x20);
    const splitter_size = rd32(input + 0x24);
    var ip = input + 0x40;
    var op = output + 0x40;
    var out_size: u32 = 0x40;
    kernel.memory.write(output, 4, magic_of(CURRENT_REVISION));
    const in_revision = rd32(ip);
    if (revision_number(in_revision) > CURRENT_REVISION or in_revision != magic_of(user_revision)) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    force_mapping = (rd64(ip + 8) & 1) != 0;
    if (behavior_size != 0x10) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    ip = ip + 0x10;
    const pools_count = pool_count();
    update_pools(ip, op, pools_count);
    if (pools_count * 0x20 != pool_size) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    ip = ip + pools_count * 0x20;
    op = op + pools_count * 0x10;
    kernel.memory.write(output + 8, 4, pools_count * 0x10);
    out_size = out_size + pools_count * 0x10;
    for (0..voice_count) |i| {
        const entry = ip + i * 0x70;
        channel_resources[i].in_use = rd8(entry + 0x64) != 0;
        if (channel_resources[i].in_use) {
            for (0..MAX_MIX_BUFFERS) |b| {
                channel_resources[i].mix_volumes[b] = rdf(entry + 4 + b * 4);
            }
        }
    }
    if (voice_count * 0x70 != resources_size) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    ip = ip + voice_count * 0x70;
    const voice_in = update_voices(ip, op);
    if (voice_in != voices_size) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    ip = ip + voice_in;
    op = op + voice_count * 0x10;
    kernel.memory.write(output + 0xC, 4, voice_count * 0x10);
    out_size = out_size + voice_count * 0x10;
    const effect_in = update_effects(ip, op, active);
    const effect_in_size: u64 = effect_count * 0xC0;
    if (effect_in_size != effects_size) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    ip = ip + effect_in_size;
    op = op + effect_in;
    kernel.memory.write(output + 0x14, 4, effect_in);
    out_size = out_size + @as(u32, @intCast(effect_in));
    if (feature(2)) {
        ip = ip + splitter_size;
    }
    const mix_consumed = if (update_mixes(ip)) |value| value else return RESULT_INVALID_UPDATE_INFO;
    if (mix_consumed != mix_size) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    ip = ip + mix_consumed;
    const sink_in = update_sinks(ip);
    if (sink_in != sinks_size) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    ip = ip + sink_in;
    op = op + sink_count * 0x20;
    kernel.memory.write(output + 0x1C, 4, sink_count * 0x20);
    out_size = out_size + sink_count * 0x20;
    if (performance_size != 0x10) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    ip = ip + 0x10;
    op = op + 0x10;
    kernel.memory.write(output + 0x20, 4, 0x10);
    out_size = out_size + 0x10;
    op = op + 0xB0;
    kernel.memory.write(output + 4, 4, 0xB0);
    out_size = out_size + 0xB0;
    if (feature(5)) {
        kernel.memory.write(op, 8, frames_elapsed);
        op = op + 0x10;
        kernel.memory.write(output + 0x28, 4, 0x10);
        out_size = out_size + 0x10;
    }
    kernel.memory.write(output + 0x3C, 4, out_size);
    if (ip - input != input_size or op - output != output_size) {
        return RESULT_INVALID_UPDATE_INFO;
    }
    if (active) {
        render_frame();
        frames_elapsed = frames_elapsed + 1;
    }
    return 0;
}

fn buffer_slice(index: usize) []i32 {
    return mix_buffers[index * sample_count .. (index + 1) * sample_count];
}

fn mix_ramp(out_index: usize, in_index: usize, volume: f32, prev_volume: f32, previous: *i32, q: u6) void {
    if (volume == 0.0 and prev_volume == 0.0) {
        return;
    }
    const ramp = (volume - prev_volume) / @as(f32, @floatFromInt(sample_count));
    if (prev_volume == 0.0 and ramp == 0.0) {
        previous.* = 0;
        return;
    }
    const output = buffer_slice(out_index);
    const input = buffer_slice(in_index);
    var vol = to_fixed(prev_volume, q);
    const step = to_fixed(ramp, q);
    var sample: i64 = 0;
    for (0..sample_count) |i| {
        sample = @as(i64, input[i]) *% vol;
        output[i] = fixed_to_int((@as(i64, output[i]) << q) +% sample, q);
        vol = vol +% step;
    }
    previous.* = fixed_to_int(sample, q);
}

fn mix_plain(out_index: usize, in_index: usize, volume: f32, q: u6) void {
    if (volume == 0.0) {
        return;
    }
    const output = buffer_slice(out_index);
    const input = buffer_slice(in_index);
    const gain = to_fixed(volume, q);
    for (0..sample_count) |i| {
        output[i] = fixed_to_int((@as(i64, output[i]) << q) +% (@as(i64, input[i]) *% gain), q);
    }
}

fn volume_ramp(index: usize, prev_volume: f32, volume: f32, q: u6) void {
    const ramp = (volume - prev_volume) / @as(f32, @floatFromInt(sample_count));
    if (prev_volume == 1.0 and ramp == 0.0) {
        return;
    }
    const buffer = buffer_slice(index);
    if (prev_volume == 0.0 and ramp == 0.0) {
        @memset(buffer, 0);
        return;
    }
    var gain = to_fixed(prev_volume, q);
    const step = to_fixed(ramp, q);
    for (0..sample_count) |i| {
        buffer[i] = fixed_to_int(@as(i64, buffer[i]) *% gain, q);
        gain = gain +% step;
    }
}

fn volume_plain(index: usize, volume: f32, q: u6) void {
    if (volume == 1.0) {
        return;
    }
    const buffer = buffer_slice(index);
    const gain = to_fixed(volume, q);
    for (0..sample_count) |i| {
        buffer[i] = fixed_to_int(@as(i64, buffer[i]) *% gain, q);
    }
}

fn biquad_float(buffer: []i32, b: [3]f64, a: [2]f64, state: *BiquadState) void {
    var s: [4]f64 = .{ @bitCast(state.s[0]), @bitCast(state.s[1]), @bitCast(state.s[2]), @bitCast(state.s[3]) };
    for (0..sample_count) |i| {
        const input: f64 = @floatFromInt(buffer[i]);
        const sample = input * b[0] + s[0] * b[1] + s[1] * b[2] + s[2] * a[0] + s[3] * a[1];
        buffer[i] = @intFromFloat(@max(-2147483648.0, @min(2147483647.0, sample)));
        s[1] = s[0];
        s[0] = input;
        s[3] = s[2];
        s[2] = sample;
    }
    state.s = .{ @bitCast(s[0]), @bitCast(s[1]), @bitCast(s[2]), @bitCast(s[3]) };
}

fn q14_double(value: i16) f64 {
    return @as(f64, @floatFromInt(value)) / 16384.0;
}

fn biquad_apply_voice(buffer: []i32, filter: Biquad, state: *BiquadState, use_float: bool, use_float_coefficients: bool) void {
    if (use_float) {
        if (use_float_coefficients) {
            biquad_float(buffer, .{ filter.fb[0], filter.fb[1], filter.fb[2] }, .{ filter.fa[0], filter.fa[1] }, state);
        } else {
            biquad_float(buffer, .{ q14_double(filter.b[0]), q14_double(filter.b[1]), q14_double(filter.b[2]) }, .{ q14_double(filter.a[0]), q14_double(filter.a[1]) }, state);
        }
        return;
    }
    for (0..sample_count) |i| {
        const input: i64 = buffer[i];
        const sample = input * filter.b[0] + state.s[0];
        const out_sample = @max(-2147483648, @min(2147483647, (sample + (1 << 13)) >> 14));
        buffer[i] = @intCast(out_sample);
        state.s[0] = state.s[1] + @as(i64, filter.b[1]) * input + @as(i64, filter.a[0]) * out_sample;
        state.s[1] = @as(i64, filter.b[2]) * input + @as(i64, filter.a[1]) * out_sample;
    }
}

fn ratio_less_raw(ratio: i64, limit: f32) bool {
    return ratio < to_fixed(limit, 15);
}

fn resample(output: []i32, input: []const i16, ratio: i64, fraction: *i64, count: u32, quality: u8) void {
    var read_index: usize = 0;
    if (quality == 2) {
        for (0..count) |i| {
            const half: usize = if (fraction.* >= 16384) 1 else 0;
            output[i] = input[read_index + half];
            fraction.* = fraction.* +% ratio;
            read_index = read_index + @as(usize, @intCast(fraction.* >> 15));
            fraction.* = fraction.* & 0x7FFF;
        }
        return;
    }
    const high = quality == 1;
    const taps: usize = if (high) 8 else 4;
    const lut: []const f32 = if (high) (if (ratio <= 32768) &tables.high2 else if (ratio_less_raw(ratio, 1.3)) &tables.high1 else &tables.high0) else (if (ratio <= 32768) &tables.normal2 else if (ratio_less_raw(ratio, 1.3)) &tables.normal1 else &tables.normal0);
    const lut_mask: i64 = if (high) 1023 else 511;
    const lut_shift: u6 = if (high) 3 else 2;
    for (0..count) |i| {
        const frac: i64 = fraction.* & 0x7FFF;
        const lut_index: usize = @intCast(((frac >> 8) << lut_shift) & lut_mask);
        var sum: i64 = 0;
        for (0..taps) |k| {
            const product: f32 = @as(f32, @floatFromInt(input[read_index + k])) * lut[lut_index + k];
            sum = sum +% f32_to_i64(product * 256.0);
        }
        output[i] = @truncate(sum >> 8);
        fraction.* = fraction.* +% ratio;
        read_index = read_index + @as(usize, @intCast(fraction.* >> 15));
        fraction.* = fraction.* & 0x7FFF;
    }
}

fn decode_pcm(format: u8, wave: WaveBuffer, start_offset: u32, end_offset: u32, channel_count: u32, channel: u32, offset: u32, to_read: u32, out: []i16) u32 {
    if (wave.address == 0 or wave.size == 0) {
        return 0;
    }
    if (start_offset >= end_offset) {
        return 0;
    }
    const available = end_offset - start_offset -% offset;
    const count = @min(to_read, available);
    if (channel_count == 1 and channel != 0) {
        return 0;
    }
    const width: u64 = if (format == FORMAT_FLOAT) 4 else 2;
    const stride: u64 = if (channel_count == 0) 1 else channel_count;
    const base = wave.address + (@as(u64, start_offset) + offset) * stride * width;
    for (0..count) |i| {
        const address = base + (i * stride + channel) * width;
        if (format == FORMAT_FLOAT) {
            const value = rdf(address);
            const scaled: i32 = @intFromFloat(@max(-2147483648.0, @min(2147483647.0, value * 32767.0)));
            out[i] = @intCast(@max(-32768, @min(32767, scaled)));
        } else {
            out[i] = rds16(address);
        }
    }
    return count;
}

fn adpcm_step(index: u32) i32 {
    const table: u64 = 0x1234567876543210;
    const sign: u64 = 0b1111111100000000;
    const r: i32 = @intCast((table >> @intCast(index * 4)) & 0xF);
    return if (((sign >> @intCast(index)) & 1) == 0) -r else r;
}

fn decode_adpcm(voice: *const Voice, state: *VoiceState, wave: WaveBuffer, start_offset: u32, end_offset: u32, offset: u32, to_read: u32, out: []i16) u32 {
    if (wave.address == 0 or wave.size == 0) {
        return 0;
    }
    if (end_offset < start_offset) {
        return 0;
    }
    var end: u64 = @as(u64, end_offset % 14) + 16 * @as(u64, end_offset / 14);
    end = end + (if (end_offset % 14 != 0) @as(u64, 3) else 1);
    if (wave.size < end / 2) {
        return 0;
    }
    const start_pos = start_offset + offset;
    const process = @min(end_offset -% start_pos, to_read);
    if (process == 0 or end_offset < start_pos) {
        return 0;
    }
    var coefficients: [16]i16 = @splat(0);
    for (0..16) |i| {
        coefficients[i] = rds16(voice.data_address + i * 2);
    }
    var samples_to_read = process;
    const in_frame = start_pos % 14;
    var position = (start_pos / 14) * 16 + in_frame;
    if (in_frame != 0) {
        position = position + 2;
    }
    const source = wave.address;
    var header: u16 = state.adpcm_header;
    var scale: u5 = @intCast(header & 0xF);
    var coeff_index: u32 = (header >> 4) & 7;
    var coeff0: i32 = coefficients[coeff_index * 2];
    var coeff1: i32 = coefficients[coeff_index * 2 + 1];
    var yn0: i32 = state.adpcm_yn0;
    var yn1: i32 = state.adpcm_yn1;
    var write_index: usize = 0;
    for (0..out.len + 8) |_| {
        if (samples_to_read == 0 or write_index >= out.len) {
            break;
        }
        if (position % 16 == 0) {
            header = rd8(source + position / 2);
            scale = @intCast(header & 0xF);
            coeff_index = (header >> 4) & 7;
            coeff0 = coefficients[coeff_index * 2];
            coeff1 = coefficients[coeff_index * 2 + 1];
            position = position + 2;
            if (samples_to_read >= 14) {
                for (0..7) |k| {
                    const byte = rd8(source + position / 2 + k);
                    const codes = [2]i32{ adpcm_step((byte >> 4) & 0xF), adpcm_step(byte & 0xF) };
                    for (codes) |code| {
                        const xn = code *% (@as(i32, 1) << scale);
                        const prediction = coeff0 *% yn0 +% coeff1 *% yn1;
                        const sample = ((xn << 11) +% 0x400 +% prediction) >> 11;
                        const saturated = @max(-0x8000, @min(0x7FFF, sample));
                        yn1 = yn0;
                        yn0 = saturated;
                        out[write_index] = @intCast(saturated);
                        write_index = write_index + 1;
                    }
                }
                position = position + 14;
                samples_to_read = samples_to_read - 14;
                continue;
            }
        }
        var byte = rd8(source + position / 2);
        if (position & 1 != 0) {
            byte = byte & 0xF;
        } else {
            byte = byte >> 4;
        }
        const code = adpcm_step(byte);
        const xn = code *% (@as(i32, 1) << scale);
        const prediction = coeff0 *% yn0 +% coeff1 *% yn1;
        const sample = ((xn << 11) +% 0x400 +% prediction) >> 11;
        const saturated = @max(-0x8000, @min(0x7FFF, sample));
        yn1 = yn0;
        yn0 = saturated;
        out[write_index] = @intCast(saturated);
        write_index = write_index + 1;
        position = position + 1;
        samples_to_read = samples_to_read - 1;
    }
    state.adpcm_header = header;
    state.adpcm_yn0 = @intCast(yn0);
    state.adpcm_yn1 = @intCast(yn1);
    return process;
}

fn end_wave_buffer(state: *VoiceState, wave: WaveBuffer, index: *u32, played: *u64, consumed: *u32) void {
    state.wave_buffer_valid[index.*] = false;
    state.loop_count = 0;
    if (wave.stream_ended) {
        played.* = 0;
    }
    index.* = (index.* + 1) % MAX_WAVE_BUFFERS;
    consumed.* = consumed.* + 1;
}

fn decode_voice(voice: *Voice, state: *VoiceState, channel: u32, output: []i32) void {
    const skip_src = (voice.flags & 2) != 0;
    const wave_v2 = feature(8);
    const target_rate: f32 = @floatFromInt(sample_rate);
    const source_rate: f32 = @floatFromInt(voice.sample_rate);
    const ratio_value: f32 = source_rate / target_rate * voice.pitch;
    const ratio = f32_to_i64(ratio_value * 32768.0);
    var fraction = state.fraction;
    var remaining: u32 = sample_count;
    const size_required = fraction +% @as(i64, remaining) *% ratio;
    if (size_required < 0 or ratio <= 0) {
        return;
    }
    const pitch_taps: u32 = @intCast((@as(u32, 0x040804) >> @intCast(@as(u32, voice.src_quality) * 8)) & 0xFF);
    if (@as(u64, pitch_taps) + @as(u64, @intCast(size_required >> 15)) > TEMP_BUFFER_SIZE) {
        return;
    }
    const room: i64 = @as(i64, TEMP_BUFFER_SIZE << 15) - fraction;
    const max_remaining_raw: i64 = @intCast(@divTrunc(@as(i128, room) << 15, @as(i128, ratio)));
    var max_remaining: u32 = @intCast(@max(0, max_remaining_raw >> 15));
    max_remaining = @min(max_remaining, remaining);
    if (max_remaining == 0) {
        return;
    }
    var consumed = state.wave_buffers_consumed;
    var wave_index = state.wave_buffer_index;
    var played = state.played_sample_count;
    var starved = false;
    var offset = state.offset;
    var out_position: usize = 0;
    @memset(&temp_buffer, 0);
    for (0..64) |_| {
        if (remaining == 0) {
            break;
        }
        const to_write = @min(remaining, max_remaining);
        const to_read: u32 = @intCast((fraction +% @as(i64, to_write) *% ratio) >> 15);
        var temp_position: usize = 0;
        if (!skip_src) {
            for (0..pitch_taps) |k| {
                temp_buffer[k] = state.sample_history[k];
            }
            temp_position = pitch_taps;
        }
        var samples_read: u32 = 0;
        for (0..0x4000) |_| {
            if (samples_read >= to_read) {
                break;
            }
            if (wave_index >= MAX_WAVE_BUFFERS) {
                wave_index = 0;
                consumed = MAX_WAVE_BUFFERS;
                state.wave_buffer_valid = @splat(false);
            }
            if (!state.wave_buffer_valid[wave_index]) {
                starved = true;
                break;
            }
            var wave = voice.wavebuffers[wave_index];
            if (!wave_v2) {
                wave.loop_start = wave.start_offset;
                wave.loop_end = wave.end_offset;
                wave.loop_count = if (wave.loop) -1 else 0;
            }
            if (offset == 0 and voice.sample_format == FORMAT_ADPCM and wave.context != 0) {
                state.adpcm_header = rd16(wave.context);
                state.adpcm_yn0 = rds16(wave.context + 2);
                state.adpcm_yn1 = rds16(wave.context + 4);
            }
            var start_offset = wave.start_offset;
            var end_offset = wave.end_offset;
            if (wave.loop and state.loop_count > 0 and wave.loop_start <= wave.loop_end) {
                start_offset = wave.loop_start;
                end_offset = wave.loop_end;
            }
            const window = temp_buffer[temp_position .. TEMP_BUFFER_SIZE];
            var decoded: u32 = 0;
            if (voice.sample_format == FORMAT_PCM16 or voice.sample_format == FORMAT_FLOAT) {
                decoded = decode_pcm(voice.sample_format, wave, start_offset, end_offset, @intCast(voice.channel_count), channel, offset, to_read - samples_read, window);
            } else if (voice.sample_format == FORMAT_ADPCM) {
                decoded = decode_adpcm(voice, state, wave, start_offset, end_offset, offset, to_read - samples_read, window);
            }
            played = played +% decoded;
            samples_read = samples_read + decoded;
            temp_position = temp_position + decoded;
            offset = offset + decoded;
            if (decoded != 0 and offset < end_offset -% start_offset) {
                continue;
            }
            offset = 0;
            if (wave.loop) {
                state.loop_count = state.loop_count + 1;
                if (wave.loop_count >= 0 and (state.loop_count > wave.loop_count or decoded == 0)) {
                    end_wave_buffer(state, wave, &wave_index, &played, &consumed);
                }
                if (decoded == 0) {
                    starved = true;
                    break;
                }
                if ((voice.flags & 1) != 0) {
                    played = 0;
                }
            } else {
                end_wave_buffer(state, wave, &wave_index, &played, &consumed);
            }
        }
        if (skip_src) {
            for (0..samples_read) |i| {
                if (out_position + i < output.len) {
                    output[out_position + i] = temp_buffer[i];
                }
            }
        } else {
            if (temp_position < TEMP_BUFFER_SIZE) {
                const fill_end = @min(TEMP_BUFFER_SIZE, temp_position + (to_read - samples_read));
                @memset(temp_buffer[temp_position..fill_end], 0);
            }
            resample(output[out_position..], &temp_buffer, ratio, &fraction, to_write, voice.src_quality);
            for (0..pitch_taps) |k| {
                state.sample_history[k] = temp_buffer[to_read + k];
            }
        }
        remaining = remaining - to_write;
        if (remaining != 0 and starved) {
            break;
        }
        out_position = out_position + to_write;
    }
    state.wave_buffers_consumed = consumed;
    state.played_sample_count = played;
    state.wave_buffer_index = wave_index;
    state.offset = offset;
    state.fraction = fraction;
}

fn flush_wave_buffers(voice: *Voice, count: u32) void {
    var index = voice.wave_buffer_index;
    for (0..count) |_| {
        voice.wavebuffers[index % MAX_WAVE_BUFFERS].sent_to_dsp = true;
        for (0..@as(usize, @intCast(voice.channel_count))) |c| {
            const state = &voice_states[voice.channel_resource_ids[c] % MAX_VOICES];
            if (state.wave_buffer_index == index) {
                state.wave_buffer_index = (state.wave_buffer_index + 1) % MAX_WAVE_BUFFERS;
                state.wave_buffers_consumed = state.wave_buffers_consumed + 1;
            }
            state.wave_buffer_valid[index % MAX_WAVE_BUFFERS] = false;
        }
        index = (index + 1) % MAX_WAVE_BUFFERS;
    }
}

fn update_for_generation(voice: *Voice) bool {
    if (voice.is_new) {
        for (0..@as(usize, @intCast(voice.channel_count))) |c| {
            const id = voice.channel_resource_ids[c] % MAX_VOICES;
            voice_states[id] = .{};
            channel_resources[id].prev_mix_volumes = channel_resources[id].mix_volumes;
        }
        voice.prev_volume = voice.volume;
        voice.is_new = false;
    }
    const channels: usize = @intCast(voice.channel_count);
    if (channels == 0) {
        return false;
    }
    const first = &voice_states[voice.channel_resource_ids[0] % MAX_VOICES];
    if (voice.flush_buffer_count > 0) {
        flush_wave_buffers(voice, voice.flush_buffer_count);
        voice.flush_buffer_count = 0;
    }
    if (voice.play_state == PLAY_STARTED) {
        for (0..MAX_WAVE_BUFFERS) |i| {
            if (!voice.wavebuffers[i].sent_to_dsp) {
                for (0..channels) |c| {
                    voice_states[voice.channel_resource_ids[c] % MAX_VOICES].wave_buffer_valid[i] = true;
                }
                voice.wavebuffers[i].sent_to_dsp = true;
            }
        }
        voice.was_playing = false;
        for (0..MAX_WAVE_BUFFERS) |i| {
            if (first.wave_buffer_valid[i]) {
                return true;
            }
        }
    } else if (voice.play_state == PLAY_STOPPED or voice.play_state == PLAY_PAUSED) {
        voice.was_playing = voice.last_play_state == PLAY_STARTED;
    } else if (voice.play_state == PLAY_REQUEST_STOP) {
        for (0..MAX_WAVE_BUFFERS) |i| {
            voice.wavebuffers[i].sent_to_dsp = true;
            for (0..channels) |c| {
                const state = &voice_states[voice.channel_resource_ids[c] % MAX_VOICES];
                if (state.wave_buffer_valid[i]) {
                    state.wave_buffer_index = (state.wave_buffer_index + 1) % MAX_WAVE_BUFFERS;
                    state.wave_buffers_consumed = state.wave_buffers_consumed + 1;
                }
                state.wave_buffer_valid[i] = false;
            }
        }
        for (0..channels) |c| {
            const state = &voice_states[voice.channel_resource_ids[c] % MAX_VOICES];
            state.offset = 0;
            state.played_sample_count = 0;
            state.adpcm_header = 0;
            state.adpcm_yn0 = 0;
            state.adpcm_yn1 = 0;
            state.sample_history = @splat(0);
            state.fraction = 0;
        }
        voice.play_state = PLAY_STOPPED;
        voice.was_playing = voice.last_play_state == PLAY_STARTED;
    }
    return voice.was_playing;
}

fn should_skip(voice: *const Voice) bool {
    return !voice.in_use or voice.wave_buffer_count == 0 or voice.data_unmapped or voice.buffer_unmapped or voice.voice_dropped;
}

fn depop_prepare(state: *VoiceState, buffer_offset: i32, count: usize) void {
    for (0..count) |i| {
        if (state.previous_samples[i] != 0) {
            const index: usize = @intCast(buffer_offset + @as(i32, @intCast(i)));
            if (index < MAX_BUFFERS) {
                depop[index] = depop[index] +% state.previous_samples[i];
            }
            state.previous_samples[i] = 0;
        }
    }
}

fn generate_voice(voice: *Voice) void {
    const precision: u6 = if (feature(7)) 23 else 15;
    const channels: usize = @intCast(voice.channel_count);
    for (0..channels) |channel| {
        const resource_id = voice.channel_resource_ids[channel] % MAX_VOICES;
        const state = &voice_states[resource_id];
        const resource = &channel_resources[resource_id];
        if (voice.mix_id != UNUSED_MIX and voice.mix_id >= 0 and voice.mix_id < MAX_MIXES) {
            const dest = &mixes[@intCast(voice.mix_id)];
            depop_prepare(state, dest.buffer_offset, @intCast(dest.buffer_count));
        }
        const buffer_index = mix_buffer_count + channel;
        if (!voice.was_playing) {
            decode_voice(voice, state, @intCast(channel), buffer_slice(buffer_index));
        }
        if (voice.was_playing) {
            voice.prev_volume = 0.0;
            continue;
        }
        if (voice.mix_id == UNUSED_MIX and voice.splitter_id == UNUSED_SPLITTER) {
            continue;
        }
        const both = voice.biquads[0].enabled and voice.biquads[1].enabled;
        const use_float = feature(7);
        if (both and feature(10) and use_float) {
            for (0..2) |f| {
                if (!voice.biquad_initialized[f]) {
                    state.biquads[f] = .{};
                }
                biquad_apply_voice(buffer_slice(buffer_index), voice.biquads[f], &state.biquads[f], true, voice.use_float_biquads);
            }
        } else {
            for (0..2) |f| {
                if (voice.biquads[f].enabled) {
                    if (!voice.biquad_initialized[f]) {
                        state.biquads[f] = .{};
                    }
                    biquad_apply_voice(buffer_slice(buffer_index), voice.biquads[f], &state.biquads[f], use_float, voice.use_float_biquads);
                }
            }
        }
        volume_ramp(buffer_index, voice.prev_volume, voice.volume, precision);
        voice.prev_volume = voice.volume;
        if (voice.mix_id != UNUSED_MIX) {
            if (voice.mix_id >= 0 and voice.mix_id < MAX_MIXES) {
                const dest = &mixes[@intCast(voice.mix_id)];
                const count: usize = @intCast(dest.buffer_count);
                for (0..count) |i| {
                    const out_index: usize = @intCast(dest.buffer_offset + @as(i32, @intCast(i)));
                    if (out_index < mix_buffer_count) {
                        mix_ramp(out_index, buffer_index, resource.mix_volumes[i], resource.prev_mix_volumes[i], &state.previous_samples[i], precision);
                    }
                }
            }
            resource.prev_mix_volumes = resource.mix_volumes;
        }
        voice.biquad_initialized[0] = voice.biquads[0].enabled;
        voice.biquad_initialized[1] = voice.biquads[1].enabled;
    }
}

fn depop_for_mix(mix: *const Mix) void {
    const decay: i64 = if (mix.sample_rate == 48000) to_fixed(0.96218872, 15) else to_fixed(0.94369507, 15);
    const end: usize = @min(@as(usize, mix_buffer_count + MAX_CHANNELS), @as(usize, @intCast(mix.buffer_offset + mix.buffer_count)));
    var index: usize = @intCast(mix.buffer_offset);
    for (0..MAX_MIX_BUFFERS) |_| {
        if (index >= end) {
            break;
        }
        const depop_sample = depop[index];
        if (depop_sample != 0) {
            const buffer = buffer_slice(index);
            var sample: i32 = if (depop_sample < 0) -depop_sample else depop_sample;
            for (0..sample_count) |i| {
                sample = @truncate((@as(i64, sample) *% decay) >> 15);
                if (depop_sample <= 0) {
                    buffer[i] = buffer[i] -% sample;
                } else {
                    buffer[i] = buffer[i] +% sample;
                }
            }
            depop[index] = if (depop_sample <= 0) -sample else sample;
        }
        index = index + 1;
    }
}

fn run_effects(mix: *const Mix) void {
    for (0..effect_count) |i| {
        const order = mix.effect_order[i];
        if (order < 0) {
            break;
        }
        const effect = &effects[@intCast(order)];
        if (effect.kind == EFFECT_MIX and effect.enabled) {
            const count = rd32Local(&effect.parameter, 0x90);
            const precision: u6 = if (feature(7)) 23 else 15;
            for (0..@min(count, MAX_MIX_BUFFERS)) |k| {
                const volume: f32 = @bitCast(rd32Local(&effect.parameter, 0x30 + k * 4));
                if (volume != 0.0) {
                    const input: i32 = mix.buffer_offset + @as(i32, @as(i8, @bitCast(effect.parameter[k])));
                    const output: i32 = mix.buffer_offset + @as(i32, @as(i8, @bitCast(effect.parameter[0x18 + k])));
                    if (input >= 0 and output >= 0 and input < MAX_BUFFERS and output < MAX_BUFFERS) {
                        mix_plain(@intCast(output), @intCast(input), volume, precision);
                    }
                }
            }
        } else if (effect.kind == EFFECT_BIQUAD and effect.enabled) {
            const v2 = feature(9);
            const channels: usize = @intCast(@as(i8, @bitCast(effect.parameter[if (v2) 0x24 else 0x16])));
            for (0..@min(channels, MAX_CHANNELS)) |c| {
                const input: i32 = mix.buffer_offset + @as(i32, @as(i8, @bitCast(effect.parameter[c])));
                const output: i32 = mix.buffer_offset + @as(i32, @as(i8, @bitCast(effect.parameter[6 + c])));
                if (input < 0 or output < 0 or input >= MAX_BUFFERS or output >= MAX_BUFFERS) {
                    continue;
                }
                const source = buffer_slice(@intCast(input));
                const target = buffer_slice(@intCast(output));
                @memcpy(target, source);
                var filter: Biquad = .{ .enabled = true };
                if (v2) {
                    for (0..3) |k| {
                        filter.fb[k] = @bitCast(rd32Local(&effect.parameter, 0x10 + k * 4));
                    }
                    for (0..2) |k| {
                        filter.fa[k] = @bitCast(rd32Local(&effect.parameter, 0x1C + k * 4));
                    }
                } else {
                    for (0..3) |k| {
                        filter.b[k] = @bitCast(rd16Local(&effect.parameter, 0x0C + k * 2));
                    }
                    for (0..2) |k| {
                        filter.a[k] = @bitCast(rd16Local(&effect.parameter, 0x12 + k * 2));
                    }
                }
                biquad_apply_voice(target, filter, &effects[@intCast(order)].biquad_state[c], feature(7), v2);
            }
        }
        effects[@intCast(order)].usage = if (effect.enabled) USAGE_ENABLED else USAGE_DISABLED;
    }
}

fn rd32Local(blob: *const [0xA0]u8, offset: usize) u32 {
    return @as(u32, blob[offset]) | (@as(u32, blob[offset + 1]) << 8) | (@as(u32, blob[offset + 2]) << 16) | (@as(u32, blob[offset + 3]) << 24);
}

fn rd16Local(blob: *const [0xA0]u8, offset: usize) u16 {
    return @as(u16, blob[offset]) | (@as(u16, blob[offset + 1]) << 8);
}

fn generate_mix(mix: *const Mix) void {
    if (mix.dst_mix_id == UNUSED_MIX) {
        return;
    }
    if (mix.dst_mix_id < 0 or mix.dst_mix_id >= MAX_MIXES) {
        return;
    }
    const precision: u6 = if (feature(7)) 23 else 15;
    const dest = &mixes[@intCast(mix.dst_mix_id)];
    for (0..@as(usize, @intCast(mix.buffer_count))) |i| {
        for (0..@as(usize, @intCast(dest.buffer_count))) |j| {
            const volume = mix.volume * mix.mix_volumes[i][j];
            const input: usize = @intCast(mix.buffer_offset + @as(i32, @intCast(i)));
            const output: usize = @intCast(dest.buffer_offset + @as(i32, @intCast(j)));
            if (volume != 0.0 and input < MAX_BUFFERS and output < MAX_BUFFERS) {
                mix_plain(output, input, volume, precision);
            }
        }
    }
}

fn downmix_term(value: i32, coeff: i32) i32 {
    const scaled: i32 = @truncate(@as(i64, value) << 16);
    return @truncate((@as(i64, scaled) *% coeff) >> 16);
}

fn downmix_sum(a: i32, b: i32, c: i32, d: i32, coeff: [4]i32) i32 {
    const raw = downmix_term(a, coeff[0]) +% downmix_term(b, coeff[1]) +% downmix_term(c, coeff[2]) +% downmix_term(d, coeff[3]);
    return fixed_to_int(raw, 16);
}

fn sink_device(sink: *const Sink, buffer_offset: i32) void {
    const count: usize = sink.input_count;
    if (count == 0) {
        return;
    }
    var inputs: [MAX_CHANNELS]usize = @splat(0);
    for (0..count) |i| {
        const index = buffer_offset + sink.inputs[i];
        inputs[i] = if (index >= 0 and index < MAX_BUFFERS) @intCast(index) else 0;
    }
    if (count == MAX_CHANNELS and sink.downmix_enabled) {
        for (0..sample_count) |i| {
            const fl = buffer_slice(inputs[0])[i];
            const fr = buffer_slice(inputs[1])[i];
            const c = buffer_slice(inputs[2])[i];
            const lfe = buffer_slice(inputs[3])[i];
            const bl = buffer_slice(inputs[4])[i];
            const br = buffer_slice(inputs[5])[i];
            const left = downmix_sum(fl, c, lfe, bl, sink.downmix_coeff);
            const right = downmix_sum(fr, c, lfe, br, sink.downmix_coeff);
            buffer_slice(inputs[0])[i] = left;
            buffer_slice(inputs[1])[i] = right;
            buffer_slice(inputs[2])[i] = 0;
            buffer_slice(inputs[3])[i] = 0;
            buffer_slice(inputs[4])[i] = 0;
            buffer_slice(inputs[5])[i] = 0;
        }
    }
    for (0..sample_count) |i| {
        var channels: [MAX_CHANNELS]f32 = @splat(0);
        for (0..count) |c| {
            const value = buffer_slice(inputs[c])[i];
            channels[c] = @floatFromInt(@max(-32768, @min(32767, value)));
        }
        var left: f32 = channels[0];
        var right: f32 = if (count > 1) channels[1] else 0;
        if (count == MAX_CHANNELS) {
            left = channels[0] * 1.0 + channels[2] * 0.596 + channels[3] * 0.354 + channels[4] * 0.707;
            right = channels[1] * 1.0 + channels[2] * 0.596 + channels[3] * 0.354 + channels[5] * 0.707;
        }
        out_left[i] = @intFromFloat(@max(-32768.0, @min(32767.0, left)));
        out_right[i] = @intFromFloat(@max(-32768.0, @min(32767.0, right)));
    }
}

fn push_output() void {
    const now = audio.now_sample();
    const begin = @max(cursor, now);
    var frames: u64 = sample_count;
    if (sample_rate != 48000 and sample_rate != 0) {
        frames = @as(u64, sample_count) * 48000 / sample_rate;
    }
    for (0..frames) |i| {
        var left: i32 = 0;
        var right: i32 = 0;
        if (frames == sample_count) {
            left = out_left[i];
            right = out_right[i];
        } else {
            const position = @as(u64, i) * sample_rate;
            const index: usize = @intCast(position / 48000);
            const fraction: i64 = @intCast(position % 48000);
            const next: usize = @min(index + 1, sample_count - 1);
            left = @intCast(@divTrunc(@as(i64, out_left[index]) * (48000 - fraction) + @as(i64, out_left[next]) * fraction, 48000));
            right = @intCast(@divTrunc(@as(i64, out_right[index]) * (48000 - fraction) + @as(i64, out_right[next]) * fraction, 48000));
        }
        audio.add_frame(begin + i, left, right);
    }
    cursor = begin + frames;
}

fn sort_voices() void {
    for (0..voice_count) |i| {
        sorted_voices[i] = @intCast(i);
    }
    for (1..voice_count) |i| {
        const key = sorted_voices[i];
        var j = i;
        for (0..voice_count) |_| {
            if (j == 0) {
                break;
            }
            const other = voices[sorted_voices[j - 1]];
            const mine = voices[key];
            const other_first = if (other.priority != mine.priority) other.priority > mine.priority else other.sort_order > mine.sort_order;
            if (other_first) {
                break;
            }
            sorted_voices[j] = sorted_voices[j - 1];
            j = j - 1;
        }
        sorted_voices[j] = key;
    }
}

fn render_frame() void {
    const total_buffers = MAX_CHANNELS + mix_buffer_count;
    @memset(mix_buffers[0 .. total_buffers * sample_count], 0);
    sort_voices();
    for (0..voice_count) |i| {
        const voice = &voices[sorted_voices[i]];
        if (should_skip(voice) or !update_for_generation(voice)) {
            continue;
        }
        generate_voice(voice);
    }
    const mix_total = sub_mix_count + 1;
    for (0..mix_total) |i| {
        const mix = &mixes[sorted_mixes[i]];
        if (!mix.in_use or mix.mix_id == FINAL_MIX) {
            continue;
        }
        depop_for_mix(mix);
        run_effects(mix);
        generate_mix(mix);
    }
    const final = &mixes[0];
    if (final.in_use) {
        depop_for_mix(final);
        run_effects(final);
        const precision: u6 = if (feature(7)) 23 else 15;
        for (0..@as(usize, @intCast(final.buffer_count))) |i| {
            const index: usize = @intCast(final.buffer_offset + @as(i32, @intCast(i)));
            if (index < MAX_BUFFERS) {
                volume_plain(index, final.volume, precision);
            }
        }
        for (0..sink_count) |i| {
            if (sinks[i].in_use and sinks[i].kind == SINK_DEVICE) {
                sink_device(&sinks[i], final.buffer_offset);
                push_output();
                break;
            }
        }
    }
}
