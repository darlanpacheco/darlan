const std = @import("std");
const mp4 = @import("mp4.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = init.gpa;
    for (1..args.len) |argument| {
        const data = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[argument], allocator, .limited(1 << 31), .of(u8), 0);
        defer allocator.free(data);
        var movie: mp4.Movie = undefined;
        if (!mp4.open(data, &movie)) {
            std.debug.print("FAIL {s}\n", .{args[argument]});
            continue;
        }
        std.debug.print("{s}\n", .{args[argument]});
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
                if (number > 0 and packet.decode < track.packets[number - 1].decode) {
                    ordered = false;
                }
            }
            std.debug.print("  track {d} kind {d} codec {s} {d}x{d} ch {d} rate {d} scale {d} dur {d} config {s} {d} bytes; packets {d} keys {d} bytes {d} ordered {}\n", .{
                track.id, track.kind, track.codec, track.width, track.height, track.channels, track.sample_rate, track.timescale, track.duration, track.config_kind, track.config.len, track.packets.len, keys, bytes, ordered,
            });
            if (track.packets.len > 0) {
                const last = track.packets[track.packets.len - 1];
                std.debug.print("    first pts {d} last dts {d} pts {d}\n", .{ track.packets[0].present, last.decode, last.present });
            }
        }
        mp4.close(&movie);
    }
}
