const std = @import("std");
const matroska = @import("matroska");
const opus = @import("opus");
const player = @import("player");

export const core_player_version: u32 = player.version;

pub const name = "MKV Player";
pub const extension = "mkv";

var movie: matroska.Movie = undefined;
var opened = false;
var video_packets: []player.Packet = &.{};
var audio_packets: []player.Packet = &.{};
var decoder: opus.Decoder = undefined;

fn convert_packets(track: matroska.Track) []player.Packet {
    const packets = if (std.heap.page_allocator.alloc(player.Packet, track.packets.len)) |value| value else |_| return &.{};
    for (track.packets, 0..) |packet, index| {
        packets[index] = .{
            .offset = @intCast(packet.offset),
            .size = packet.size,
            .present = packet.present,
            .key = packet.key,
        };
    }
    return packets;
}

fn is_codec(track: matroska.Track, wanted: []const u8) bool {
    return std.mem.eql(u8, track.codec[0..track.codec_length], wanted);
}

pub fn open(data: []const u8, source: *player.Source) bool {
    if (!matroska.open(data, &movie)) {
        return false;
    }
    opened = true;
    var video: ?matroska.Track = null;
    var audio: ?matroska.Track = null;
    for (0..movie.track_count) |index| {
        const track = movie.tracks[index];
        if (track.kind == matroska.kind_video and video == null and is_codec(track, "V_MPEGH/ISO/HEVC")) {
            video = track;
        }
        if (track.kind == matroska.kind_audio and is_codec(track, "A_OPUS")) {
            if (audio == null or (track.default and !audio.?.default)) {
                audio = track;
            }
        }
    }
    const video_track = if (video) |value| value else {
        close();
        return false;
    };
    video_packets = convert_packets(video_track);
    source.data = data;
    source.video_codec = 1;
    source.video_config = video_track.config;
    source.video = video_packets;
    source.video_strip = video_track.strip;
    source.has_audio = false;
    if (audio) |audio_track| {
        audio_packets = convert_packets(audio_track);
        source.has_audio = true;
        source.audio_config = audio_track.config;
        source.audio = audio_packets;
        source.audio_strip = audio_track.strip;
        source.audio_channels = audio_track.channels;
        source.audio_rate = 48000;
    }
    return true;
}

pub fn audio_open(source: *player.Source) bool {
    if (!opus.open(source.audio_config, &decoder)) {
        return false;
    }
    source.audio_channels = decoder.channels;
    source.audio_rate = 48000;
    return true;
}

pub fn audio_decode(packet: []const u8) []const f32 {
    return opus.decode(&decoder, packet);
}

pub fn audio_close() void {
    opus.close(&decoder);
}

pub fn close() void {
    if (video_packets.len > 0) {
        std.heap.page_allocator.free(video_packets);
        video_packets = &.{};
    }
    if (audio_packets.len > 0) {
        std.heap.page_allocator.free(audio_packets);
        audio_packets = &.{};
    }
    if (opened) {
        matroska.close(&movie);
        opened = false;
    }
}
