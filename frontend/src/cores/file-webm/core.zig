const std = @import("std");
const matroska = @import("matroska");
const opus = @import("opus");
const vorbis = @import("vorbis");
const player = @import("player");

export const core_player_version: u32 = player.version;

pub const name = "WebM Player";
pub const extension = "webm";

var movie: matroska.Movie = undefined;
var opened = false;
var video_packets: []player.Packet = &.{};
var audio_packets: []player.Packet = &.{};
var opus_decoder: opus.Decoder = undefined;
var vorbis_decoder: vorbis.Decoder = undefined;
var use_vorbis = false;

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
        if (track.kind == matroska.kind_video and video == null and is_codec(track, "V_VP9")) {
            video = track;
        }
        if (track.kind == matroska.kind_audio and (is_codec(track, "A_OPUS") or is_codec(track, "A_VORBIS"))) {
            if (audio == null or (track.default and !audio.?.default)) {
                audio = track;
            }
        }
    }
    const video_track = if (video) |value| value else {
        close();
        return false;
    };
    if (video_track.packets.len == 0) {
        close();
        return false;
    }
    video_packets = convert_packets(video_track);
    source.data = data;
    source.video_codec = 2;
    source.video_config = data[video_packets[0].offset..][0..video_packets[0].size];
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
        source.audio_rate = if (audio_track.sample_rate > 0) audio_track.sample_rate else 48000;
        use_vorbis = is_codec(audio_track, "A_VORBIS");
    }
    return true;
}

pub fn audio_open(source: *player.Source) bool {
    if (use_vorbis) {
        if (!vorbis.open(source.audio_config, &vorbis_decoder)) {
            return false;
        }
        source.audio_channels = vorbis_decoder.channels;
        source.audio_rate = vorbis_decoder.rate;
        return true;
    }
    if (!opus.open(source.audio_config, &opus_decoder)) {
        return false;
    }
    source.audio_channels = opus_decoder.channels;
    source.audio_rate = 48000;
    return true;
}

pub fn audio_decode(packet: []const u8) []const f32 {
    if (use_vorbis) {
        return vorbis.decode(&vorbis_decoder, packet);
    }
    return opus.decode(&opus_decoder, packet);
}

pub fn audio_close() void {
    if (use_vorbis) {
        vorbis.close(&vorbis_decoder);
        return;
    }
    opus.close(&opus_decoder);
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
