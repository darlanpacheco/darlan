const std = @import("std");

const Configuration = extern struct {
    object_type: u8,
    sample_rate: c_ulong,
    output_format: u8,
    down_matrix: u8,
    old_adts: u8,
    keep_implicit_sbr: u8,
};

const FrameInfo = extern struct {
    consumed: c_ulong,
    samples: c_ulong,
    channels: u8,
    failure: u8,
    sample_rate: c_ulong,
    sbr: u8,
    object_type: u8,
    header_type: u8,
    front: u8,
    side: u8,
    back: u8,
    lfe: u8,
    positions: [64]u8,
    ps: u8,
};

extern fn NeAACDecOpen() ?*anyopaque;
extern fn NeAACDecGetCurrentConfiguration(handle: *anyopaque) *Configuration;
extern fn NeAACDecSetConfiguration(handle: *anyopaque, configuration: *Configuration) u8;
extern fn NeAACDecInit2(handle: *anyopaque, config: [*]const u8, size: c_ulong, sample_rate: *c_ulong, channels: *u8) i8;
extern fn NeAACDecDecode(handle: *anyopaque, info: *FrameInfo, data: [*]const u8, size: c_ulong) ?*anyopaque;
extern fn NeAACDecClose(handle: *anyopaque) void;

const format_float: u8 = 4;

pub const Decoder = struct {
    handle: ?*anyopaque,
    sample_rate: u32,
    channels: u32,
};

fn read_size(data: []const u8, position: *usize) usize {
    var size: usize = 0;
    for (0..4) |_| {
        if (position.* >= data.len) {
            return 0;
        }
        const byte = data[position.*];
        position.* = position.* + 1;
        size = (size << 7) | (byte & 0x7F);
        if (byte & 0x80 == 0) {
            break;
        }
    }
    return size;
}

pub fn audio_specific_config(esds: []const u8) []const u8 {
    var position: usize = 4;
    if (position >= esds.len or esds[position] != 0x03) {
        return &.{};
    }
    position = position + 1;
    _ = read_size(esds, &position);
    if (position + 3 > esds.len) {
        return &.{};
    }
    const flags = esds[position + 2];
    position = position + 3;
    if (flags & 0x80 != 0) {
        position = position + 2;
    }
    if (flags & 0x40 != 0 and position < esds.len) {
        position = position + 1 + esds[position];
    }
    if (flags & 0x20 != 0) {
        position = position + 2;
    }
    if (position >= esds.len or esds[position] != 0x04) {
        return &.{};
    }
    position = position + 1;
    _ = read_size(esds, &position);
    position = position + 13;
    if (position >= esds.len or esds[position] != 0x05) {
        return &.{};
    }
    position = position + 1;
    const size = read_size(esds, &position);
    if (position + size > esds.len) {
        return &.{};
    }
    return esds[position .. position + size];
}

pub fn open(esds: []const u8, decoder: *Decoder) bool {
    const config = audio_specific_config(esds);
    if (config.len == 0) {
        return false;
    }
    const handle = if (NeAACDecOpen()) |value| value else return false;
    const configuration = NeAACDecGetCurrentConfiguration(handle);
    configuration.output_format = format_float;
    configuration.down_matrix = 0;
    if (NeAACDecSetConfiguration(handle, configuration) == 0) {
        NeAACDecClose(handle);
        return false;
    }
    var rate: c_ulong = 0;
    var channels: u8 = 0;
    if (NeAACDecInit2(handle, config.ptr, config.len, &rate, &channels) < 0) {
        NeAACDecClose(handle);
        return false;
    }
    decoder.handle = handle;
    decoder.sample_rate = @intCast(rate);
    decoder.channels = channels;
    return true;
}

pub fn decode(decoder: *Decoder, packet: []const u8) []f32 {
    var info: FrameInfo = undefined;
    const handle = if (decoder.handle) |value| value else return &.{};
    const output = NeAACDecDecode(handle, &info, packet.ptr, packet.len);
    if (info.failure != 0 or info.samples == 0) {
        return &.{};
    }
    const pointer: [*]f32 = @ptrCast(@alignCast(if (output) |value| value else return &.{}));
    const samples: []f32 = pointer[0..info.samples];
    decoder.sample_rate = @intCast(info.sample_rate);
    decoder.channels = info.channels;
    return samples;
}

pub fn close(decoder: *Decoder) void {
    if (decoder.handle) |handle| {
        NeAACDecClose(handle);
    }
    decoder.handle = null;
}
