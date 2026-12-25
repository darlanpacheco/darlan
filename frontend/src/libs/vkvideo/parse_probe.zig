const std = @import("std");
const mp4 = @import("mp4");
const h264 = @import("h264.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = init.gpa;
    for (1..args.len) |argument| {
        const data = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[argument], allocator, .limited(1 << 31), .of(u8), 0);
        defer allocator.free(data);
        var movie: mp4.Movie = undefined;
        if (!mp4.open(data, &movie)) {
            continue;
        }
        var selected: usize = movie.track_count;
        for (0..movie.track_count) |index| {
            if (movie.tracks[index].kind == mp4.kind_video) {
                selected = index;
                break;
            }
        }
        const track = movie.tracks[selected];
        const parameters = try allocator.create(h264.Parameters);
        parameters.* = std.mem.zeroes(h264.Parameters);
        const config = track.config;
        const sps_count = config[5] & 31;
        var position: usize = 6;
        for (0..sps_count) |_| {
            const length = std.mem.readInt(u16, config[position..][0..2], .big);
            const ok = h264.parse_sps(parameters, config[position + 2 ..][0..length]);
            std.debug.print("sps ok {}\n", .{ok});
            position = position + 2 + length;
        }
        const pps_count = config[position];
        position = position + 1;
        for (0..pps_count) |_| {
            const length = std.mem.readInt(u16, config[position..][0..2], .big);
            const ok = h264.parse_pps(parameters, config[position + 2 ..][0..length]);
            std.debug.print("pps ok {}\n", .{ok});
            position = position + 2 + length;
        }
        const sps = &parameters.sps[0];
        std.debug.print("{d}x{d} coded {d}x{d} refs {d} poc type {d} full {} profile {d} slots\n", .{ sps.width, sps.height, sps.coded_width, sps.coded_height, sps.std.max_num_ref_frames, sps.std.pic_order_cnt_type, sps.full_range, sps.profile });

        var state: h264.State = undefined;
        h264.reset(&state, sps.std.max_num_ref_frames + 1);
        var bad: usize = 0;
        var previous_poc: i32 = -1;
        var mismatches: usize = 0;
        var output: [64]struct { poc: i32, present: i64 } = undefined;
        _ = &output;
        var types_seen = std.mem.zeroes([6]usize);
        for (track.packets, 0..) |packet, number| {
            const bytes = mp4.packet_bytes(&movie, packet);
            var offset: usize = 0;
            var first = true;
            var slice: h264.Slice = undefined;
            var picture: h264.Picture = undefined;
            for (0..64) |_| {
                if (offset + 4 > bytes.len) {
                    break;
                }
                const length = std.mem.readInt(u32, bytes[offset..][0..4], .big);
                const nal = bytes[offset + 4 ..][0..length];
                offset = offset + 4 + length;
                const kind = nal[0] & 31;
                if (kind == 7) {
                    _ = h264.parse_sps(parameters, nal);
                } else if (kind == 8) {
                    _ = h264.parse_pps(parameters, nal);
                } else if (kind == 1 or kind == 5) {
                    if (first) {
                        first = false;
                        if (!h264.parse_slice(parameters, nal, &slice) or !h264.begin_picture(&state, parameters, &slice, &picture)) {
                            bad = bad + 1;
                            break;
                        }
                    }
                }
            }
            if (first) {
                continue;
            }
            types_seen[slice.slice_type] = types_seen[slice.slice_type] + 1;
            if (slice.idr) {
                previous_poc = -1;
            }
            _ = &previous_poc;
            if (number < 24) {
                std.debug.print("pkt {d} type {d} idr {} ref {d} fn {d} poc {d} slot {d} pts {d}\n", .{ number, slice.slice_type, slice.idr, slice.nal_ref_idc, slice.frame_num, picture.poc, picture.slot, packet.present });
            }
            h264.end_picture(&state, parameters, &slice);
        }
        _ = &mismatches;
        std.debug.print("bad {d} types P {d} B {d} I {d}\n", .{ bad, types_seen[0], types_seen[1], types_seen[2] });
        mp4.close(&movie);
    }
}
