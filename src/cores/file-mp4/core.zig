const std = @import("std");
const mp4 = @import("mp4");
const aac = @import("aac");
const player = @import("player");

export const core_player_version: u32 = player.version;

pub const name = "MP4 Player";
pub const extension = "mp4 m4v";

var movie: mp4.Movie = undefined;
var opened = false;
var video_packets: []player.Packet = &.{};
var audio_packets: []player.Packet = &.{};
var decoder: aac.Decoder = undefined;

fn convert_packets(track: mp4.Track) []player.Packet {
    const packets = if (std.heap.page_allocator.alloc(player.Packet, track.packets.len)) |value| value else |_| return &.{};
    const scale: i128 = @intCast(track.timescale);
    for (track.packets, 0..) |packet, index| {
        packets[index] = .{
            .offset = @intCast(packet.offset),
            .size = packet.size,
            .present = @intCast(@divTrunc(@as(i128, packet.present) * 1000000000, scale)),
            .key = packet.key,
        };
    }
    return packets;
}

pub fn open(data: []const u8, source: *player.Source) bool {
    if (!mp4.open(data, &movie)) {
        return false;
    }
    opened = true;
    var video: ?mp4.Track = null;
    var audio: ?mp4.Track = null;
    for (0..movie.track_count) |index| {
        const track = movie.tracks[index];
        const is_avc = std.mem.eql(u8, &track.codec, "avc1") or std.mem.eql(u8, &track.codec, "avc3");
        const is_hevc = std.mem.eql(u8, &track.codec, "hvc1") or std.mem.eql(u8, &track.codec, "hev1");
        if (track.kind == mp4.kind_video and video == null and (is_avc or is_hevc)) {
            video = track;
        }
        if (track.kind == mp4.kind_audio and audio == null and std.mem.eql(u8, &track.codec, "mp4a")) {
            audio = track;
        }
    }
    const video_track = if (video) |value| value else {
        close();
        return false;
    };
    video_packets = convert_packets(video_track);
    source.data = data;
    source.video_codec = if (std.mem.eql(u8, &video_track.codec, "hvc1") or std.mem.eql(u8, &video_track.codec, "hev1")) 1 else 0;
    source.video_config = video_track.config;
    source.video = video_packets;
    source.has_audio = false;
    if (audio) |audio_track| {
        audio_packets = convert_packets(audio_track);
        source.has_audio = true;
        source.audio_config = audio_track.config;
        source.audio = audio_packets;
        source.audio_channels = audio_track.channels;
        source.audio_rate = audio_track.sample_rate;
    }
    return true;
}

pub fn audio_open(source: *player.Source) bool {
    if (!aac.open(source.audio_config, &decoder)) {
        return false;
    }
    source.audio_channels = decoder.channels;
    source.audio_rate = decoder.sample_rate;
    return true;
}

pub fn audio_decode(packet: []const u8) []const f32 {
    return aac.decode(&decoder, packet);
}

pub fn audio_close() void {
    aac.close(&decoder);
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
        mp4.close(&movie);
        opened = false;
    }
}
