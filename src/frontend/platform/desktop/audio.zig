const std = @import("std");
const api = @import("platform");
const audio = api.global.audio;

const channels = 2;

var device: audio.ma_device = undefined;
var ring: audio.ma_pcm_rb = undefined;
var started = false;

pub fn start(sample_rate: u32) void {
    if (started) {
        stop();
    }

    if (audio.ma_pcm_rb_init(audio.ma_format_s16, channels, sample_rate / 4, null, null, &ring) != audio.MA_SUCCESS) {
        @panic("audio ring error");
    }

    var config = audio.ma_device_config_init(audio.ma_device_type_playback);
    config.playback.format = audio.ma_format_s16;
    config.playback.channels = channels;
    config.sampleRate = sample_rate;
    config.dataCallback = &on_data;

    if (audio.ma_device_init(null, &config, &device) != audio.MA_SUCCESS) {
        audio.ma_pcm_rb_uninit(&ring);
        @panic("audio device error");
    }

    if (audio.ma_device_start(&device) != audio.MA_SUCCESS) {
        @panic("audio start error");
    }

    started = true;
}
pub fn stop() void {
    if (!started) {
        return;
    }

    audio.ma_device_uninit(&device);
    audio.ma_pcm_rb_uninit(&ring);
    started = false;
}

pub fn write(samples: [*]const i16, frames: usize) void {
    if (!started) {
        return;
    }

    var written: usize = 0;

    for (0..2) |_| {
        if (written >= frames) {
            break;
        }

        var available: u32 = @intCast(frames - written);
        var buffer: ?*anyopaque = null;

        if (audio.ma_pcm_rb_acquire_write(&ring, &available, &buffer) != audio.MA_SUCCESS or available == 0) {
            break;
        }

        const target: [*]i16 = @ptrCast(@alignCast(buffer));
        const count = available * channels;
        @memcpy(target[0..count], samples[written * channels .. written * channels + count]);

        _ = audio.ma_pcm_rb_commit_write(&ring, available);
        written = written + available;
    }
}

fn on_data(_: [*c]audio.ma_device, output: ?*anyopaque, _: ?*const anyopaque, frames: u32) callconv(.c) void {
    const target: [*]i16 = @ptrCast(@alignCast(output));
    var filled: u32 = 0;

    for (0..2) |_| {
        if (filled >= frames) {
            break;
        }

        var available: u32 = frames - filled;
        var buffer: ?*anyopaque = null;

        if (audio.ma_pcm_rb_acquire_read(&ring, &available, &buffer) != audio.MA_SUCCESS or available == 0) {
            break;
        }

        const source: [*]const i16 = @ptrCast(@alignCast(buffer));
        const count = available * channels;
        @memcpy(target[filled * channels .. filled * channels + count], source[0..count]);

        _ = audio.ma_pcm_rb_commit_read(&ring, available);
        filled = filled + available;
    }

    @memset(target[filled * channels .. frames * channels], 0);
}
