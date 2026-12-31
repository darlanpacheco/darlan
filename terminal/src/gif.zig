const std = @import("std");

extern fn gif_decode(data: [*]const u8, length: c_int, delays: *?[*]c_int, width: *c_int, height: *c_int, frames: *c_int) ?[*]u8;

pub const Animation = struct {
    width: u32,
    height: u32,
    pixels: []u8,
    delays: []u32,
};

const header_bytes = 13;
const delay_shortest = 20;
const delay_default = 100;

pub fn frameCount(data: []const u8) usize {
    if (data.len < header_bytes or !std.mem.startsWith(u8, data, "GIF8")) return 0;
    var at: usize = header_bytes + paletteBytes(data[10]);
    var count: usize = 0;
    while (at < data.len) {
        const block = data[at];
        if (block == 0x2c and at + 10 < data.len) {
            count += 1;
            at += 11 + paletteBytes(data[at + 9]);
        } else if (block == 0x21) {
            at += 2;
        } else return count;
        while (at < data.len and data[at] != 0) at += @as(usize, data[at]) + 1;
        at += 1;
    }
    return count;
}

fn paletteBytes(flags: u8) usize {
    return if (flags & 0x80 == 0) 0 else @as(usize, 3) << @intCast((flags & 7) + 1);
}

pub fn decode(gpa: std.mem.Allocator, data: []const u8, bytes_maximum: usize, side_maximum: u32) !?Animation {
    const counted = frameCount(data);
    if (counted < 2) return null;
    const screen_width = std.mem.readInt(u16, data[6..8], .little);
    const screen_height = std.mem.readInt(u16, data[8..10], .little);
    if (screen_width > side_maximum or screen_height > side_maximum) return null;
    if (@as(u64, screen_width) * screen_height * 4 * counted > bytes_maximum) return null;

    var raw_delays: ?[*]c_int = null;
    var width: c_int = 0;
    var height: c_int = 0;
    var frames: c_int = 0;
    const source = gif_decode(data.ptr, @intCast(data.len), &raw_delays, &width, &height, &frames) orelse return error.BadImage;
    defer std.c.free(source);
    defer std.c.free(raw_delays);
    if (width <= 0 or height <= 0 or frames < 1) return error.BadImage;

    const count: usize = @intCast(frames);
    const pixels = try gpa.alloc(u8, @as(usize, @intCast(width)) * @as(usize, @intCast(height)) * 4 * count);
    errdefer gpa.free(pixels);
    const delays = try gpa.alloc(u32, count);
    var i: usize = 0;
    while (i < pixels.len) : (i += 4) {
        const alpha: u32 = source[i + 3];
        pixels[i + 0] = @intCast(source[i + 2] * alpha / 255);
        pixels[i + 1] = @intCast(source[i + 1] * alpha / 255);
        pixels[i + 2] = @intCast(source[i + 0] * alpha / 255);
        pixels[i + 3] = @intCast(alpha);
    }
    for (delays, 0..) |*delay, frame| {
        const asked: c_int = if (raw_delays) |list| list[frame] else 0;
        delay.* = if (asked < delay_shortest) delay_default else @intCast(asked);
    }
    return .{ .width = @intCast(width), .height = @intCast(height), .pixels = pixels, .delays = delays };
}

pub const Frame = struct { index: usize, remaining: u64 };

pub fn frameAt(delays: []const u32, elapsed: u64) Frame {
    var total: u64 = 0;
    for (delays) |delay| total += delay;
    if (total == 0) return .{ .index = 0, .remaining = delay_default };
    var left = elapsed % total;
    for (delays, 0..) |delay, index| {
        if (left < delay) return .{ .index = index, .remaining = delay - left };
        left -= delay;
    }
    unreachable;
}

test "frames of an animation follow their delays and start over" {
    const delays = [_]u32{ 100, 300 };
    try std.testing.expectEqual(Frame{ .index = 0, .remaining = 100 }, frameAt(&delays, 0));
    try std.testing.expectEqual(Frame{ .index = 1, .remaining = 300 }, frameAt(&delays, 100));
    try std.testing.expectEqual(Frame{ .index = 0, .remaining = 50 }, frameAt(&delays, 450));
}

test "a two frame gif is decoded" {
    const header = "GIF89a" ++ "\x01\x00\x01\x00\x80\x00\x00" ++ "\xff\x00\x00\x00\x00\xff";
    const picture = "\x21\xf9\x04\x00\x1e\x00\x00\x00" ++ "\x2c\x00\x00\x00\x00\x01\x00\x01\x00\x00";
    const data = header ++ picture ++ "\x02\x02\x44\x01\x00" ++ picture ++ "\x02\x02\x4c\x01\x00" ++ "\x3b";
    try std.testing.expectEqual(2, frameCount(data));
    const animation = (try decode(std.testing.allocator, data, 1024, 16)).?;
    defer std.testing.allocator.free(animation.pixels);
    defer std.testing.allocator.free(animation.delays);
    try std.testing.expectEqualSlices(u32, &.{ 300, 300 }, animation.delays);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 255, 255, 255, 0, 0, 255 }, animation.pixels);
}
