const std = @import("std");
const matroska = @import("matroska");

extern fn opus_decoder_create(rate: i32, channels: c_int, err: *c_int) ?*anyopaque;
extern fn opus_decode_float(decoder: *anyopaque, data: [*]const u8, length: i32, pcm: [*]f32, frame_size: c_int, fec: c_int) c_int;
extern fn opus_decoder_destroy(decoder: *anyopaque) void;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = init.gpa;
    const data = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[1], allocator, .limited(1 << 32), .of(u8), 0);
    defer allocator.free(data);
    var movie: matroska.Movie = undefined;
    if (!matroska.open(data, &movie)) {
        std.debug.print("FAIL open\n", .{});
        return;
    }
    var selected: usize = 0;
    for (0..movie.track_count) |index| {
        if (movie.tracks[index].kind == matroska.kind_audio) {
            selected = index;
            break;
        }
    }
    const track = movie.tracks[selected];
    const channels: c_int = @intCast(track.channels);
    const skip: usize = std.mem.readInt(u16, track.config[10..12], .little);
    var err: c_int = 0;
    const decoder = opus_decoder_create(48000, channels, &err) orelse {
        std.debug.print("FAIL create {d}\n", .{err});
        return;
    };
    const out = try allocator.alloc(f32, 5760 * track.channels);
    var file = try std.Io.Dir.cwd().createFile(init.io, args[2], .{});
    defer file.close(init.io);
    var buffer: [1 << 16]u8 = undefined;
    var writer = file.writer(init.io, &buffer);
    var skipped: usize = 0;
    for (track.packets) |packet| {
        const bytes = matroska.packet_bytes(&movie, packet);
        const frames = opus_decode_float(decoder, bytes.ptr, @intCast(bytes.len), out.ptr, 5760, 0);
        if (frames < 0) {
            std.debug.print("FAIL decode {d}\n", .{frames});
            return;
        }
        var first: usize = 0;
        if (skipped < skip) {
            first = @min(skip - skipped, @as(usize, @intCast(frames)));
            skipped = skipped + first;
        }
        const count: usize = @intCast(frames);
        const samples = out[first * track.channels .. count * track.channels];
        try writer.interface.writeAll(std.mem.sliceAsBytes(samples));
    }
    try writer.interface.flush();
    opus_decoder_destroy(decoder);
    matroska.close(&movie);
}
