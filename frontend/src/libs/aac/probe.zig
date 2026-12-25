const std = @import("std");
const mp4 = @import("mp4");
const aac = @import("aac.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = init.gpa;
    const data = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[1], allocator, .limited(1 << 31), .of(u8), 0);
    defer allocator.free(data);
    var movie: mp4.Movie = undefined;
    if (!mp4.open(data, &movie)) {
        std.debug.print("FAIL open\n", .{});
        return;
    }
    var selected: usize = movie.track_count;
    for (0..movie.track_count) |index| {
        if (movie.tracks[index].kind == mp4.kind_audio) {
            selected = index;
            break;
        }
    }
    if (selected == movie.track_count) {
        std.debug.print("no audio\n", .{});
        return;
    }
    const track = movie.tracks[selected];
    var decoder: aac.Decoder = undefined;
    if (!aac.open(track.config, &decoder)) {
        std.debug.print("FAIL aac open\n", .{});
        return;
    }
    var file = try std.Io.Dir.cwd().createFile(init.io, args[2], .{});
    defer file.close(init.io);
    var buffer: [1 << 16]u8 = undefined;
    var writer = file.writer(init.io, &buffer);
    var failures: usize = 0;
    for (track.packets) |packet| {
        const samples = aac.decode(&decoder, mp4.packet_bytes(&movie, packet));
        if (samples.len == 0) {
            failures = failures + 1;
        }
        try writer.interface.writeAll(std.mem.sliceAsBytes(samples));
    }
    try writer.interface.flush();
    std.debug.print("rate {d} channels {d} packets {d} failures {d}\n", .{ decoder.sample_rate, decoder.channels, track.packets.len, failures });
    aac.close(&decoder);
    mp4.close(&movie);
}
