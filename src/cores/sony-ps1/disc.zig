const std = @import("std");
const chd = @import("chd.zig");

pub const Track = struct {
    lba: i32 = 0,
    gap: i32 = 0,
    stored_gap: i32 = 0,
    sectors: i32 = 0,
    frame: u32 = 0,
    audio: bool = false,
};

pub var tracks: [101]Track = @splat(.{});
pub var last_track: u32 = 0;
pub var leadout: i32 = 0;
pub var present = false;
pub var region: [4]u8 = @splat(0);
pub var playstation = false;

fn field(text: []const u8, name: []const u8) []const u8 {
    var parts = std.mem.tokenizeAny(u8, text, " \x00");
    for (0..16) |_| {
        const part = if (parts.next()) |value| value else break;
        if (std.mem.startsWith(u8, part, name)) {
            return part[name.len..];
        }
    }
    return "";
}

fn integer(text: []const u8) i32 {
    var value: i32 = 0;
    for (text) |digit| {
        if (digit < '0' or digit > '9' or value > 10_000_000) {
            break;
        }
        value = value * 10 + (digit - '0');
    }
    return value;
}

pub fn close() void {
    present = false;
    playstation = false;
    chd.close();
}

pub fn open(data: []const u8) bool {
    close();
    if (!chd.open(data)) {
        return false;
    }
    tracks = @splat(.{});
    last_track = 0;
    var position: u64 = 0;
    var lba: i32 = -150;
    var frame: u32 = 0;
    for (0..1024) |_| {
        const entry = if (chd.metadata(&position)) |found| found else break;
        if (entry.name != std.mem.readInt(u32, "CHT2", .big) and entry.name != std.mem.readInt(u32, "CHTR", .big)) {
            continue;
        }
        const number = integer(field(entry.data, "TRACK:"));
        const frames = integer(field(entry.data, "FRAMES:"));
        const pregap = integer(field(entry.data, "PREGAP:"));
        const stored = std.mem.startsWith(u8, field(entry.data, "PGTYPE:"), "V");
        const kind = field(entry.data, "TYPE:");
        if (number != last_track + 1 or number > 99 or frames <= 0) {
            return false;
        }
        const audio = std.mem.eql(u8, kind, "AUDIO");
        if (!audio and !std.mem.endsWith(u8, kind, "_RAW")) {
            return false;
        }
        const stored_gap = if (stored) @min(pregap, frames) else 0;
        const gap: i32 = if (number == 1) 150 else if (stored) 0 else pregap;
        lba = lba + gap + stored_gap;
        tracks[@intCast(number)] = .{
            .lba = lba,
            .gap = gap,
            .stored_gap = stored_gap,
            .sectors = frames - stored_gap,
            .frame = frame + @as(u32, @intCast(stored_gap)),
            .audio = audio,
        };
        lba = lba + integer(field(entry.data, "POSTGAP:")) + frames - stored_gap;
        frame = frame + @as(u32, @intCast((frames + 3) & ~@as(i32, 3)));
        last_track = @intCast(number);
    }
    if (last_track == 0) {
        return false;
    }
    leadout = lba;
    tracks[100] = .{ .lba = lba, .audio = tracks[last_track].audio };
    present = true;
    identify();
    return true;
}

fn identify() void {
    var sector: [2352]u8 = undefined;
    var subchannel: [12]u8 = undefined;
    read(4, &sector, &subchannel);
    const text = sector[24..][0..2048];
    const licensed = std.mem.find(u8, text, "Licensed  by") != null;
    region = "SCEA".*;
    if (licensed and std.mem.find(u8, text[0..128], "Euro") != null) {
        region = "SCEE".*;
    } else if (licensed and std.mem.find(u8, text[0..128], "Inc.") != null) {
        region = "SCEI".*;
    }
    read(16, &sector, &subchannel);
    playstation = licensed or std.mem.eql(u8, sector[32..][0..11], "PLAYSTATION");
}

pub fn bcd(value: i32) u8 {
    const v: u32 = @intCast(@mod(value, 100));
    return @intCast((v / 10) * 16 + v % 10);
}

fn msf(target: []u8, value: i32) void {
    const frames = @max(value, 0);
    target[0] = bcd(@divTrunc(frames, 75 * 60));
    target[1] = bcd(@mod(@divTrunc(frames, 75), 60));
    target[2] = bcd(@mod(frames, 75));
}

fn find(lba: i32) u32 {
    var number: u32 = 1;
    for (2..last_track + 1) |i| {
        if (lba >= tracks[i].lba - tracks[i].gap - tracks[i].stored_gap) {
            number = @intCast(i);
        }
    }
    return number;
}

pub fn read(lba: i32, sector: *[2352]u8, subchannel: *[12]u8) void {
    const out = lba >= leadout;
    const number = find(lba);
    const track = &tracks[number];
    var filled = false;
    if (!out and lba >= track.lba - track.stored_gap and lba < track.lba + track.sectors) {
        const frame: i64 = @as(i64, track.frame) + (lba - track.lba);
        filled = frame >= 0 and chd.read(@intCast(frame), sector);
    }
    if (!filled) {
        sector.* = @splat(0);
    } else if (track.audio) {
        var i: usize = 0;
        for (0..2352 / 2) |_| {
            const high = sector[i];
            sector[i] = sector[i + 1];
            sector[i + 1] = high;
            i = i + 2;
        }
    }
    const before = lba < track.lba;
    subchannel.* = @splat(0);
    subchannel[0] = if (track.audio) 0x01 else 0x41;
    subchannel[1] = if (out) 0xaa else bcd(@intCast(number));
    subchannel[2] = if (before and !out) 0x00 else 0x01;
    const relative = if (out) lba - leadout else if (before) track.lba - 1 - lba else lba - track.lba;
    msf(subchannel[3..6], relative);
    msf(subchannel[7..10], lba + 150);
}
