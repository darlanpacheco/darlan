const std = @import("std");
const matroska = @import("matroska");
const h265 = @import("h265.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = init.gpa;
    const data = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[1], allocator, .limited(1 << 32), .of(u8), 0);
    defer allocator.free(data);
    var movie: matroska.Movie = undefined;
    if (!matroska.open(data, &movie)) {
        return;
    }
    var selected: usize = 0;
    for (0..movie.track_count) |index| {
        if (movie.tracks[index].kind == matroska.kind_video) {
            selected = index;
            break;
        }
    }
    const track = movie.tracks[selected];
    const parameters = try allocator.create(h265.Parameters);
    parameters.* = std.mem.zeroes(h265.Parameters);
    const config = track.config;
    const arrays = config[22];
    var position: usize = 23;
    for (0..arrays) |_| {
        const kind = config[position] & 63;
        const count = std.mem.readInt(u16, config[position + 1 ..][0..2], .big);
        position = position + 3;
        for (0..count) |_| {
            const length = std.mem.readInt(u16, config[position..][0..2], .big);
            const nal = config[position + 2 ..][0..length];
            position = position + 2 + length;
            var ok = false;
            if (kind == 32) {
                ok = h265.parse_vps(parameters, nal);
            } else if (kind == 33) {
                ok = h265.parse_sps(parameters, nal);
            } else if (kind == 34) {
                ok = h265.parse_pps(parameters, nal);
            }
            std.debug.print("param {d} ok {}\n", .{ kind, ok });
        }
    }
    const sps = &parameters.sps[0];
    std.debug.print("{d}x{d} coded {d}x{d} slots {d} sets {d} lt {d} full {}\n", .{ sps.width, sps.height, sps.coded_width, sps.coded_height, sps.slots, sps.sets_count, sps.long_term_count, sps.full_range });
    var state: h265.State = undefined;
    h265.reset(&state, sps.slots + 1);
    const limit: usize = if (args.len > 2) try std.fmt.parseInt(usize, args[2], 10) else 40;
    var bad: usize = 0;
    for (track.packets[0..@min(limit, track.packets.len)], 0..) |packet, number| {
        const bytes = matroska.packet_bytes(&movie, packet);
        var offset: usize = 0;
        var first = true;
        var slice: h265.Slice = undefined;
        var picture: h265.Picture = undefined;
        var result: h265.Result = .fail;
        for (0..64) |_| {
            if (offset + 4 > bytes.len) {
                break;
            }
            const length = std.mem.readInt(u32, bytes[offset..][0..4], .big);
            const nal = bytes[offset + 4 ..][0..length];
            offset = offset + 4 + length;
            const kind = (nal[0] >> 1) & 63;
            if (kind == 32) {
                _ = h265.parse_vps(parameters, nal);
            } else if (kind == 33) {
                _ = h265.parse_sps(parameters, nal);
            } else if (kind == 34) {
                _ = h265.parse_pps(parameters, nal);
            } else if (kind < 32 and first) {
                first = false;
                if (!h265.parse_slice(parameters, nal, &slice)) {
                    bad = bad + 1;
                    break;
                }
                result = h265.begin_picture(&state, parameters, &slice, &picture);
            }
        }
        if (first) {
            continue;
        }
        if (result == .decode) {
            if (number < 30) {
                std.debug.print("pkt {d} nal {d} tid {d} type {d} poc {d} slot {d} pts {d} before {any} after {any}\n", .{ number, slice.nal_type, slice.temporal_id, slice.slice_type, picture.poc, picture.slot, packet.present, picture.info.ref_pic_set_st_curr_before[0..3], picture.info.ref_pic_set_st_curr_after[0..3] });
            }
            h265.end_picture(&state);
        } else {
            bad = bad + 1;
        }
    }
    std.debug.print("bad {d}\n", .{bad});
}
