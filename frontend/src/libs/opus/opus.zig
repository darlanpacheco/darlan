const std = @import("std");

extern fn opus_decoder_create(rate: i32, channels: c_int, err: *c_int) ?*anyopaque;
extern fn opus_decode_float(decoder: *anyopaque, data: [*]const u8, length: i32, pcm: [*]f32, frame_size: c_int, fec: c_int) c_int;
extern fn opus_decoder_destroy(decoder: *anyopaque) void;

pub const frame_maximum: usize = 5760;

pub const Decoder = struct {
    handle: ?*anyopaque,
    channels: u32,
    skip: usize,
    pcm: [frame_maximum * 2]f32,
};

pub fn open(head: []const u8, decoder: *Decoder) bool {
    decoder.handle = null;
    if (head.len < 19 or !std.mem.eql(u8, head[0..8], "OpusHead")) {
        return false;
    }
    const channels: u32 = head[9];
    if (channels < 1 or channels > 2 or head[18] != 0) {
        return false;
    }
    decoder.channels = channels;
    decoder.skip = std.mem.readInt(u16, head[10..12], .little);
    var failure: c_int = 0;
    decoder.handle = opus_decoder_create(48000, @intCast(channels), &failure);
    return decoder.handle != null;
}

pub fn decode(decoder: *Decoder, packet: []const u8) []const f32 {
    const handle = if (decoder.handle) |value| value else return decoder.pcm[0..0];
    const frames = opus_decode_float(handle, packet.ptr, @intCast(packet.len), &decoder.pcm, @intCast(frame_maximum), 0);
    if (frames <= 0) {
        return decoder.pcm[0..0];
    }
    const count: usize = @intCast(frames);
    const first = @min(decoder.skip, count);
    decoder.skip = decoder.skip - first;
    return decoder.pcm[first * decoder.channels .. count * decoder.channels];
}

pub fn close(decoder: *Decoder) void {
    if (decoder.handle) |handle| {
        opus_decoder_destroy(handle);
        decoder.handle = null;
    }
}
