const std = @import("std");

const Packet = extern struct {
    packet: [*]const u8,
    bytes: c_long,
    begin_of_stream: c_long,
    end_of_stream: c_long,
    granule_position: i64,
    packet_number: i64,
};

extern fn vorbis_info_init(info: *anyopaque) void;
extern fn vorbis_info_clear(info: *anyopaque) void;
extern fn vorbis_comment_init(comment: *anyopaque) void;
extern fn vorbis_comment_clear(comment: *anyopaque) void;
extern fn vorbis_synthesis_headerin(info: *anyopaque, comment: *anyopaque, packet: *Packet) c_int;
extern fn vorbis_synthesis_init(dsp: *anyopaque, info: *anyopaque) c_int;
extern fn vorbis_block_init(dsp: *anyopaque, block: *anyopaque) c_int;
extern fn vorbis_block_clear(block: *anyopaque) c_int;
extern fn vorbis_dsp_clear(dsp: *anyopaque) void;
extern fn vorbis_synthesis(block: *anyopaque, packet: *Packet) c_int;
extern fn vorbis_synthesis_blockin(dsp: *anyopaque, block: *anyopaque) c_int;
extern fn vorbis_synthesis_pcmout(dsp: *anyopaque, pcm: *?[*][*]f32) c_int;
extern fn vorbis_synthesis_read(dsp: *anyopaque, samples: c_int) c_int;

pub const frames_maximum: usize = 8192;

pub const Decoder = struct {
    info: [512]u8 align(16),
    comment: [512]u8 align(16),
    dsp: [2048]u8 align(16),
    block: [2048]u8 align(16),
    ready: bool,
    channels: u32,
    rate: u32,
    counter: i64,
    pcm: [frames_maximum * 8]f32,
};

fn xiph_length(data: []const u8, position: *usize) usize {
    var total: usize = 0;
    for (0..64) |_| {
        if (position.* >= data.len) {
            return 0;
        }
        const byte = data[position.*];
        position.* = position.* + 1;
        total = total + byte;
        if (byte != 255) {
            break;
        }
    }
    return total;
}

pub fn open(config: []const u8, decoder: *Decoder) bool {
    decoder.ready = false;
    if (config.len < 3 or config[0] != 2) {
        return false;
    }
    var position: usize = 1;
    const first = xiph_length(config, &position);
    const second = xiph_length(config, &position);
    if (first == 0 or second == 0 or position + first + second >= config.len) {
        return false;
    }
    const sizes = [3]usize{ first, second, config.len - position - first - second };
    vorbis_info_init(&decoder.info);
    vorbis_comment_init(&decoder.comment);
    var offset = position;
    for (0..3) |index| {
        var packet = Packet{
            .packet = config[offset..].ptr,
            .bytes = @intCast(sizes[index]),
            .begin_of_stream = if (index == 0) 1 else 0,
            .end_of_stream = 0,
            .granule_position = 0,
            .packet_number = @intCast(index),
        };
        if (vorbis_synthesis_headerin(&decoder.info, &decoder.comment, &packet) != 0) {
            vorbis_comment_clear(&decoder.comment);
            vorbis_info_clear(&decoder.info);
            return false;
        }
        offset = offset + sizes[index];
    }
    const channels: u32 = std.mem.readInt(u32, decoder.info[4..8], .little);
    const rate: u64 = std.mem.readInt(u64, decoder.info[8..16], .little);
    if (channels < 1 or channels > 8 or rate == 0 or rate > 192000) {
        vorbis_comment_clear(&decoder.comment);
        vorbis_info_clear(&decoder.info);
        return false;
    }
    if (vorbis_synthesis_init(&decoder.dsp, &decoder.info) != 0) {
        vorbis_comment_clear(&decoder.comment);
        vorbis_info_clear(&decoder.info);
        return false;
    }
    _ = vorbis_block_init(&decoder.dsp, &decoder.block);
    decoder.channels = channels;
    decoder.rate = @intCast(rate);
    decoder.counter = 3;
    decoder.ready = true;
    return true;
}

pub fn decode(decoder: *Decoder, packet_bytes: []const u8) []const f32 {
    if (!decoder.ready) {
        return decoder.pcm[0..0];
    }
    var packet = Packet{
        .packet = packet_bytes.ptr,
        .bytes = @intCast(packet_bytes.len),
        .begin_of_stream = 0,
        .end_of_stream = 0,
        .granule_position = -1,
        .packet_number = decoder.counter,
    };
    decoder.counter = decoder.counter + 1;
    if (vorbis_synthesis(&decoder.block, &packet) != 0) {
        return decoder.pcm[0..0];
    }
    _ = vorbis_synthesis_blockin(&decoder.dsp, &decoder.block);
    const channels: usize = decoder.channels;
    var total: usize = 0;
    for (0..8) |_| {
        var planes: ?[*][*]f32 = null;
        const count_signed = vorbis_synthesis_pcmout(&decoder.dsp, &planes);
        if (count_signed <= 0) {
            break;
        }
        const planes_value = if (planes) |value| value else break;
        const count: usize = @min(@as(usize, @intCast(count_signed)), frames_maximum - total);
        const order = if (channels == 6) [6]usize{ 0, 2, 1, 5, 3, 4 } else [6]usize{ 0, 1, 2, 3, 4, 5 };
        for (0..count) |frame| {
            for (0..channels) |channel| {
                const source = if (channels == 6) order[channel] else channel;
                decoder.pcm[(total + frame) * channels + channel] = planes_value[source][frame];
            }
        }
        total = total + count;
        _ = vorbis_synthesis_read(&decoder.dsp, count_signed);
    }
    return decoder.pcm[0 .. total * channels];
}

pub fn close(decoder: *Decoder) void {
    if (!decoder.ready) {
        return;
    }
    _ = vorbis_block_clear(&decoder.block);
    vorbis_dsp_clear(&decoder.dsp);
    vorbis_comment_clear(&decoder.comment);
    vorbis_info_clear(&decoder.info);
    decoder.ready = false;
}
