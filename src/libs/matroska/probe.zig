const std = @import("std");
const matroska = @import("matroska.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = init.gpa;
    for (1..args.len) |argument| {
        const data = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[argument], allocator, .limited(1 << 32), .of(u8), 0);
        defer allocator.free(data);
        var movie: matroska.Movie = undefined;
        if (!matroska.open(data, &movie)) {
            std.debug.print("FAIL {s}\n", .{args[argument]});
            continue;
        }
        std.debug.print("{s} duration {d} ms attachments {d}\n", .{ args[argument], movie.duration / 1000000, movie.attachment_count });
        for (0..movie.track_count) |index| {
            const track = movie.tracks[index];
            var bytes: u64 = 0;
            var keys: usize = 0;
            var ordered = true;
            for (track.packets, 0..) |packet, number| {
                bytes = bytes + packet.size;
                if (packet.key) {
                    keys = keys + 1;
                }
                if (number > 0 and packet.present < track.packets[number - 1].present and track.kind != matroska.kind_video) {
                    ordered = false;
                }
            }
            std.debug.print("  track {d} kind {d} {s} {s} {d}x{d} ch {d} rate {d} default {} private {d} strip {d}; packets {d} keys {d} bytes {d} ordered {}\n", .{
                track.number, track.kind, track.codec[0..track.codec_length], track.language, track.width, track.height, track.channels, track.sample_rate, track.default, track.config.len, track.strip.len, track.packets.len, keys, bytes, ordered,
            });
        }
        matroska.close(&movie);
    }
}
