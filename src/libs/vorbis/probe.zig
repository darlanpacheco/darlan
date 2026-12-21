const std = @import("std");
const matroska = @import("matroska");
const vorbis = @import("vorbis.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = init.gpa;
    const data = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[1], allocator, .limited(1 << 31), .of(u8), 0);
    defer allocator.free(data);
    const movie = try allocator.create(matroska.Movie);
    if (!matroska.open(data, movie)) {
        std.debug.print("FAIL open\n", .{});
        return;
    }
    var selected: usize = movie.track_count;
    for (0..movie.track_count) |index| {
        if (movie.tracks[index].kind == matroska.kind_audio) {
            selected = index;
            break;
        }
    }
    const track = movie.tracks[selected];
    const decoder = try allocator.create(vorbis.Decoder);
    if (!vorbis.open(track.config, decoder)) {
        std.debug.print("FAIL vorbis open\n", .{});
        return;
    }
    var file = try std.Io.Dir.cwd().createFile(init.io, args[2], .{});
    defer file.close(init.io);
    var buffer: [1 << 16]u8 = undefined;
    var writer = file.writer(init.io, &buffer);
    for (track.packets) |packet| {
        const samples = vorbis.decode(decoder, matroska.packet_bytes(movie, packet));
        try writer.interface.writeAll(std.mem.sliceAsBytes(samples));
    }
    try writer.interface.flush();
    std.debug.print("rate {d} channels {d} packets {d}\n", .{ decoder.rate, decoder.channels, track.packets.len });
    vorbis.close(decoder);
}
