const std = @import("std");

const file = @embedFile("palette.json");

pub const background = read("background");
pub const text = read("text");
const red = read("red");
const green = read("green");
const yellow = read("yellow");
const blue = read("blue");
const magenta = read("magenta");

pub const ansi = [16]u32{
    background, red, green, yellow, blue, magenta, blue, text,
    text,       red, green, yellow, blue, magenta, blue, text,
};
const all = [_]u32{ background, text, red, green, yellow, blue, magenta };

const gray_spread = 24;
const gray_is_text = 64;

fn read(comptime name: []const u8) u32 {
    comptime {
        @setEvalBranchQuota(20_000);
        const at = std.mem.indexOf(u8, file, "\"" ++ name ++ "\"") orelse @compileError("palette.json has no " ++ name);
        const hash = std.mem.indexOfScalarPos(u8, file, at, '#') orelse @compileError("palette.json: no #rrggbb for " ++ name);
        return std.fmt.parseInt(u32, file[hash + 1 ..][0..6], 16) catch @compileError("palette.json: bad color " ++ name);
    }
}

fn channels(color: u32) [3]i32 {
    return .{ @intCast(color >> 16 & 255), @intCast(color >> 8 & 255), @intCast(color & 255) };
}

pub fn nearest(color: u32) u32 {
    const wanted = channels(color);
    const high = @max(wanted[0], wanted[1], wanted[2]);
    if (high - @min(wanted[0], wanted[1], wanted[2]) < gray_spread) return if (high > gray_is_text) text else background;
    var best: u32 = background;
    var best_distance: i32 = std.math.maxInt(i32);
    for (all) |candidate| {
        const distance = apart(channels(candidate), wanted);
        if (distance < best_distance) {
            best = candidate;
            best_distance = distance;
        }
    }
    return best;
}

// A background keeps its hue, however dark, so a diff does not turn into the window's color. A blue one is how programs
// mark a selection: it gets the one look of a highlight here, the light bar.
pub fn behind(color: u32) u32 {
    const wanted = bright(color) orelse return nearest(color);
    var best: u32 = red;
    var best_distance: i32 = std.math.maxInt(i32);
    for ([_]u32{ red, green, yellow, blue, magenta }) |candidate| {
        const distance = apart(bright(candidate).?, wanted);
        if (distance < best_distance) {
            best = candidate;
            best_distance = distance;
        }
    }
    return if (best == blue) text else best;
}

fn bright(color: u32) ?[3]i32 {
    var value = channels(color);
    const high = @max(value[0], value[1], value[2]);
    if (high - @min(value[0], value[1], value[2]) < gray_spread) return null;
    for (&value) |*channel| channel.* = @divTrunc(channel.* * 255, high);
    return value;
}

fn apart(a: [3]i32, b: [3]i32) i32 {
    var distance: i32 = 0;
    for (a, b) |x, y| distance += (x - y) * (x - y);
    return distance;
}

pub fn readable(foreground: u32, under: u32) u32 {
    if (under != background) return background;
    return if (foreground == background) text else foreground;
}

export fn palette_background(out: *[4]f32) void {
    for (channels(background), 0..) |value, i| out[i] = @as(f32, @floatFromInt(value)) / 255;
    out[3] = 1;
}

test "every color becomes one of the palette" {
    for (all) |color| try std.testing.expectEqual(color, nearest(color));
    try std.testing.expectEqual(text, nearest(0x999999));
    try std.testing.expectEqual(background, nearest(0x373737));
    try std.testing.expectEqual(red, nearest(0xff0000));
    try std.testing.expectEqual(text, readable(background, background));
    for ([_]u32{ background, text, red, green, yellow, magenta }) |color| try std.testing.expectEqual(color, behind(color));
    try std.testing.expectEqual(text, behind(blue));
    try std.testing.expectEqual(text, behind(0x264f78));
    try std.testing.expectEqual(green, behind(0x022800));
    try std.testing.expectEqual(red, behind(0x3d0100));
}
