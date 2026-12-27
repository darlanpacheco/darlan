const std = @import("std");
const raster = @import("raster.zig");

const WIDTH = 1024;
const LINES = 512;
const MAXIMUM = 8;
const OUTPUT_WIDTH = 700;
const OUTPUT_HEIGHT = 480;

pub var scale: u32 = 1;
pub var mirror = true;
pub var pixels: []u32 = &.{};
pub var vram: []u16 = &.{};

pub fn set_height(height: u32) void {
    const wanted = std.math.clamp((height + 239) / 240, 1, MAXIMUM);
    if (wanted == scale) {
        return;
    }
    if (scale > 1) {
        std.heap.page_allocator.free(vram);
        std.heap.page_allocator.free(pixels);
    }
    scale = wanted;
    if (scale == 1) {
        return;
    }
    vram = std.heap.page_allocator.alloc(u16, @as(usize, WIDTH) * LINES * scale * scale) catch @panic("upscale memory error");
    pixels = std.heap.page_allocator.alloc(u32, @as(usize, OUTPUT_WIDTH) * OUTPUT_HEIGHT * scale * scale) catch @panic("upscale memory error");
    clear();
}

pub fn clear() void {
    if (scale > 1) {
        @memset(vram, 0);
        @memset(pixels, 0);
    }
}

fn row(y: usize) []u16 {
    const length = @as(usize, WIDTH) * scale;
    return vram[y * length ..][0..length];
}

pub fn block(x: u32, y: u32, value: u16) void {
    if (scale == 1) {
        return;
    }
    const left = @as(usize, x & (WIDTH - 1)) * scale;
    const top = @as(usize, y & (LINES - 1)) * scale;
    for (0..scale) |dy| {
        @memset(row(top + dy)[left..][0..scale], value);
    }
}

pub fn copy(source_x: u32, source_y: u32, target_x: u32, target_y: u32) void {
    if (scale == 1) {
        return;
    }
    const from_x = @as(usize, source_x & (WIDTH - 1)) * scale;
    const from_y = @as(usize, source_y & (LINES - 1)) * scale;
    const to_x = @as(usize, target_x & (WIDTH - 1)) * scale;
    const to_y = @as(usize, target_y & (LINES - 1)) * scale;
    for (0..scale) |dy| {
        const source = row(from_y + dy);
        const target = row(to_y + dy);
        for (0..scale) |dx| {
            target[to_x + dx] = source[from_x + dx] | raster.mask_set;
        }
    }
}

fn put(pixel: *u16, color: u16, mode: i32, textured: bool) void {
    const back = pixel.*;
    if (back & raster.mask_eval != 0) {
        return;
    }
    var result: u32 = color;
    if (mode >= 0 and color & 0x8000 != 0) {
        result = raster.blend_pixels(mode, color, back);
    }
    if (!textured) {
        result = result & 0x7fff;
    }
    pixel.* = @as(u16, @truncate(result)) | raster.mask_set;
}

pub fn plot(x: i32, y: i32, color: u16, mode: i32, textured: bool) void {
    const left = @as(usize, @intCast(x & (WIDTH - 1))) * scale;
    const top = @as(usize, @intCast(y & (LINES - 1))) * scale;
    for (0..scale) |dy| {
        for (row(top + dy)[left..][0..scale]) |*pixel| {
            put(pixel, color, mode, textured);
        }
    }
}

fn texel(u: u32, v: u32) u16 {
    const mode = @min(raster.texture_mode, 2);
    const extended = (u & raster.window_and_x) +% raster.window_add_x;
    const x = (extended >> @intCast(2 - mode)) & 1023;
    const y = ((v & raster.window_and_y) +% raster.window_add_y) & 511;
    const value = raster.vram[y][x];
    if (mode == 0) {
        return raster.clut[(value >> @intCast((extended & 3) * 4)) & 0xf];
    }
    if (mode == 1) {
        return raster.clut[(value >> @intCast((extended & 1) * 8)) & 0xff];
    }
    return value;
}

const Plane = struct {
    origin: i64 = 0,
    x: i64 = 0,
    y: i64 = 0,

    fn at(self: Plane, x: i64, y: i64) u32 {
        const value = (self.origin + self.x * x + self.y * y) >> 16;
        return @intCast(std.math.clamp(value, 0, 255));
    }
};

fn plane(values: [3]i32, xs: [3]i32, ys: [3]i32, denominator: i64) Plane {
    return .{
        .origin = (@as(i64, values[0]) << 16) + (1 << 15),
        .x = @divTrunc(cross(values, ys) * 65536, denominator * scale),
        .y = @divTrunc(cross(xs, values) * 65536, denominator * scale),
    };
}

fn cross(p: [3]i32, q: [3]i32) i64 {
    return @as(i64, p[1] - p[0]) * (q[2] - q[1]) - @as(i64, p[2] - p[1]) * (q[1] - q[0]);
}

fn edge(from: [2]i64, to: [2]i64, y: i64) i64 {
    return from[0] - @divFloor(-((to[0] - from[0]) * (y - from[1])), to[1] - from[1]);
}

pub fn triangle(style: raster.Style, source: [3]raster.Vertex) void {
    var p = source;
    for ([_]usize{ 0, 1, 0 }) |i| {
        if (p[i + 1].y < p[i].y) {
            std.mem.swap(raster.Vertex, &p[i], &p[i + 1]);
        }
    }
    if (p[2].y - p[0].y >= 512 or @abs(p[2].x - p[0].x) >= 1024 or @abs(p[2].x - p[1].x) >= 1024 or @abs(p[1].x - p[0].x) >= 1024) {
        return;
    }
    const xs = [3]i32{ p[0].x, p[1].x, p[2].x };
    const ys = [3]i32{ p[0].y, p[1].y, p[2].y };
    const denominator = cross(xs, ys);
    if (denominator == 0) {
        return;
    }
    const factor: i64 = scale;
    var corner: [3][2]i64 = undefined;
    for (&corner, p) |*point, vertex| {
        point.* = .{ vertex.x * factor, vertex.y * factor };
    }
    const r = plane(.{ p[0].r, p[1].r, p[2].r }, xs, ys, denominator);
    const g = plane(.{ p[0].g, p[1].g, p[2].g }, xs, ys, denominator);
    const b = plane(.{ p[0].b, p[1].b, p[2].b }, xs, ys, denominator);
    const u = plane(.{ p[0].u, p[1].u, p[2].u }, xs, ys, denominator);
    const v = plane(.{ p[0].v, p[1].v, p[2].v }, xs, ys, denominator);

    var y = @max(corner[0][1], raster.clip_y0 * factor);
    const bottom = @min(corner[2][1], (@as(i64, raster.clip_y1) + 1) * factor);
    while (y < bottom) : (y += 1) {
        if (raster.skips(@intCast(@divFloor(y, factor)))) {
            continue;
        }
        const long = edge(corner[0], corner[2], y);
        const short = if (y < corner[1][1]) edge(corner[0], corner[1], y) else edge(corner[1], corner[2], y);
        var x = @max(@min(long, short), raster.clip_x0 * factor);
        const right = @min(@max(long, short), (@as(i64, raster.clip_x1) + 1) * factor);
        const line = row(@intCast(@mod(y, LINES * factor)));
        while (x < right) : (x += 1) {
            const dx = x - corner[0][0];
            const dy = y - corner[0][1];
            const pixel = &line[@intCast(@mod(x, WIDTH * factor))];
            const column: i32 = @intCast(x & 3);
            const dithered_line: i32 = @intCast(y & 3);
            if (style.textured) {
                var color = texel(u.at(dx, dy), v.at(dx, dy));
                if (color == 0) {
                    continue;
                }
                if (style.modulate) {
                    const at_x: u32 = if (raster.dithering) @intCast(column) else 3;
                    const at_y: u32 = if (raster.dithering) @intCast(dithered_line) else 2;
                    color = raster.modulate(color, r.at(dx, dy), g.at(dx, dy), b.at(dx, dy), at_x, at_y);
                }
                put(pixel, color, style.blend, true);
            } else if (style.gouraud and raster.dithering) {
                put(pixel, raster.dithered(column, dithered_line, r.at(dx, dy), g.at(dx, dy), b.at(dx, dy)), style.blend, false);
            } else {
                put(pixel, raster.pack(r.at(dx, dy), g.at(dx, dy), b.at(dx, dy)), style.blend, false);
            }
        }
    }
}

pub fn scanout(output_row: u32, native: []const u32, first: u32, last: u32, line_width: u32, start: u32, source_line: u32, deep: bool) void {
    const pitch = @as(usize, OUTPUT_WIDTH) * scale;
    for (0..scale) |dy| {
        const target = pixels[(output_row * scale + dy) * pitch ..][0..pitch];
        const source = row(@as(usize, source_line) * scale + dy);
        @memset(target[0 .. first * scale], 0);
        var at = start;
        for (first..last) |x| {
            const out = target[x * scale ..][0..scale];
            if (deep) {
                @memset(out, native[x]);
                continue;
            }
            const half = @as(usize, (at >> 1) & 1023) * scale;
            for (out, source[half..][0..scale]) |*pixel, value| {
                pixel.* = ((@as(u32, value) & 0x1f) << 19) | ((@as(u32, value) & 0x3e0) << 6) | ((@as(u32, value) & 0x7c00) >> 7);
            }
            at = (at + 2) & 0x7ff;
        }
        @memset(target[last * scale .. line_width * scale], 0);
    }
}
