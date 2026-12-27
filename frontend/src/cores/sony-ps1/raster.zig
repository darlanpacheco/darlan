const upscale = @import("upscale.zig");

pub var vram: [512][1024]u16 = @splat(@splat(0));
pub var clut: [256]u16 = @splat(0);
pub var clut_tag: u32 = 0xffffffff;
pub var clip_x0: i32 = 0;
pub var clip_y0: i32 = 0;
pub var clip_x1: i32 = 0;
pub var clip_y1: i32 = 0;
pub var offset_x: i32 = 0;
pub var offset_y: i32 = 0;
pub var mask_set: u16 = 0;
pub var mask_eval: u16 = 0;
pub var dithering = false;
pub var draw_to_display = false;
pub var page_x: u32 = 0;
pub var page_y: u32 = 0;
pub var sprite_flip: u32 = 0;
pub var texture_mode: u32 = 0;
pub var window_and_x: u32 = 0;
pub var window_add_x: u32 = 0;
pub var window_and_y: u32 = 0;
pub var window_add_y: u32 = 0;
pub var time: i32 = 0;
pub var skip_line: u32 = 2;

pub const Style = struct {
    gouraud: bool,
    textured: bool,
    blend: i32,
    modulate: bool,
};

pub const Vertex = struct {
    x: i32 = 0,
    y: i32 = 0,
    u: i32 = 0,
    v: i32 = 0,
    r: i32 = 0,
    g: i32 = 0,
    b: i32 = 0,
};

pub const Point = struct {
    x: i32 = 0,
    y: i32 = 0,
    r: i32 = 0,
    g: i32 = 0,
    b: i32 = 0,
};

const Cache = struct { tag: u32 = 0xffffffff, data: [4]u16 = @splat(0) };

var cache: [256]Cache = @splat(.{});
var dither_lut: [4][4][512]u8 = @splat(@splat(@splat(0)));

const dither_table = [4][4]i32{
    .{ -4, 0, -3, 1 },
    .{ 2, -2, 3, -1 },
    .{ -3, 1, -4, 0 },
    .{ 3, -1, 2, -2 },
};

pub fn power() void {
    for (0..4) |y| {
        for (0..4) |x| {
            for (0..512) |v| {
                const value = (@as(i32, @intCast(v)) + dither_table[y][x]) >> 3;
                dither_lut[y][x][v] = @intCast(@max(0, @min(31, value)));
            }
        }
    }
    vram = @splat(@splat(0));
    upscale.clear();
    clut = @splat(0);
    invalidate();
}

pub fn invalidate_texture() void {
    for (&cache) |*entry| {
        entry.tag = 0xffffffff;
    }
}

pub fn invalidate() void {
    clut_tag = 0xffffffff;
    invalidate_texture();
}

pub fn skips(y: i32) bool {
    return skip_line < 2 and !draw_to_display and @as(u32, @bitCast(y & 1)) == skip_line;
}

pub fn load_clut(raw: u32, mode: u32) void {
    if (mode >= 2) {
        return;
    }
    const tag = (raw & 0x7fff) | (mode << 16);
    if (clut_tag == tag) {
        return;
    }
    const row = &vram[(raw >> 6) & 0x1ff];
    const base = (raw & 0x3f) << 4;
    const count: u32 = if (mode == 1) 256 else 16;
    time = time - @as(i32, @intCast(count));
    for (0..count) |i| {
        clut[i] = row[(base + i) & 0x3ff];
    }
    clut_tag = tag;
}

fn texel(u: u32, v: u32) u16 {
    const mode = @min(texture_mode, 2);
    const extended = (u & window_and_x) +% window_add_x;
    const x = (extended >> @intCast(2 - mode)) & 1023;
    const y = ((v & window_and_y) +% window_add_y) & 511;
    const offset = y * 1024 + x;
    const index = if (mode == 0) ((offset >> 2) & 0x3) | ((offset >> 8) & 0xfc) else ((offset >> 2) & 0x7) | ((offset >> 7) & 0xf8);
    const entry = &cache[index];
    if (entry.tag != (offset & ~@as(u32, 3))) {
        time = time - 4;
        const first = x & ~@as(u32, 3);
        entry.data = vram[y][first..][0..4].*;
        entry.tag = offset & ~@as(u32, 3);
    }
    var value = entry.data[offset & 0x3];
    if (mode == 0) {
        value = clut[(value >> @intCast((extended & 3) * 4)) & 0xf];
    } else if (mode == 1) {
        value = clut[(value >> @intCast((extended & 1) * 8)) & 0xff];
    }
    return value;
}

pub fn modulate(value: u16, r: u32, g: u32, b: u32, dx: u32, dy: u32) u16 {
    const lut = &dither_lut[dy][dx];
    var result: u16 = value & 0x8000;
    result = result | lut[((value & 0x1f) * r) >> 4];
    result = result | (@as(u16, lut[((value & 0x3e0) * g) >> 9]) << 5);
    result = result | (@as(u16, lut[((value & 0x7c00) * b) >> 14]) << 10);
    return result;
}

pub fn pack(r: u32, g: u32, b: u32) u16 {
    return @truncate(0x8000 | (r >> 3) | ((g >> 3) << 5) | ((b >> 3) << 10));
}

pub fn dithered(x: i32, y: i32, r: u32, g: u32, b: u32) u16 {
    const lut = &dither_lut[@intCast(y & 3)][@intCast(x & 3)];
    return 0x8000 | @as(u16, lut[r]) | (@as(u16, lut[g]) << 5) | (@as(u16, lut[b]) << 10);
}

pub fn blend_pixels(mode: i32, fore_value: u32, back_value: u32) u32 {
    var fore = fore_value;
    var back = back_value;
    if (mode == 0) {
        back = back | 0x8000;
        return ((fore + back) - ((fore ^ back) & 0x0421)) >> 1;
    }
    if (mode == 2) {
        back = back | 0x8000;
        fore = fore & ~@as(u32, 0x8000);
        const difference = back -% fore +% 0x108420;
        const borrow = (difference -% ((back ^ fore) & 0x108420)) & 0x108420;
        return (difference -% borrow) & (borrow -% (borrow >> 5));
    }
    back = back & ~@as(u32, 0x8000);
    if (mode == 3) {
        fore = ((fore >> 2) & 0x1ce7) | 0x8000;
    }
    const sum = fore + back;
    const carry = (sum - ((fore ^ back) & 0x8421)) & 0x8420;
    return (sum - carry) | (carry - (carry >> 5));
}

fn plot(x: i32, y: i32, color: u16, mode: i32, textured: bool) void {
    if (upscale.scale > 1 and upscale.mirror) {
        upscale.plot(x, y, color, mode, textured);
    }
    const pixel = &vram[@intCast(y & 511)][@intCast(x & 1023)];
    const back = pixel.*;
    if (back & mask_eval != 0) {
        return;
    }
    var result: u32 = color;
    if (mode >= 0 and color & 0x8000 != 0) {
        result = blend_pixels(mode, color, back);
    }
    if (!textured) {
        result = result & 0x7fff;
    }
    pixel.* = @as(u16, @truncate(result)) | mask_set;
}

const Attributes = struct {
    u: u32 = 0,
    v: u32 = 0,
    r: u32 = 0,
    g: u32 = 0,
    b: u32 = 0,

    fn add(a: *Attributes, d: Attributes, count: i32) void {
        const n: u32 = @bitCast(count);
        a.u = a.u +% d.u *% n;
        a.v = a.v +% d.v *% n;
        a.r = a.r +% d.r *% n;
        a.g = a.g +% d.g *% n;
        a.b = a.b +% d.b *% n;
    }

    fn step(a: *Attributes, d: Attributes) void {
        a.u = a.u +% d.u;
        a.v = a.v +% d.v;
        a.r = a.r +% d.r;
        a.g = a.g +% d.g;
        a.b = a.b +% d.b;
    }
};

const Deltas = struct { x: Attributes = .{}, y: Attributes = .{} };

fn sign11(value: i32) i32 {
    return @as(i11, @truncate(value));
}

fn cross(p: [3]i32, q: [3]i32) i32 {
    return (p[1] -% p[0]) *% (q[2] -% q[1]) -% (p[2] -% p[1]) *% (q[1] -% q[0]);
}

fn slope(p: [3]i32, q: [3]i32, denominator: i32) u32 {
    const value = @divTrunc(cross(p, q) *% 4096, denominator);
    return @as(u32, @bitCast(value)) << 12;
}

fn edge(x: i32) i64 {
    return (@as(i64, x) << 32) +% ((1 << 32) - (1 << 11));
}

fn edge_step(dx: i32, dy: i32) i64 {
    var value = @as(i64, dx) << 32;
    if (value < 0) {
        value = value - (dy - 1);
    }
    if (value > 0) {
        value = value + (dy - 1);
    }
    return @divTrunc(value, dy);
}

fn start_value(value: i32) u32 {
    return @as(u32, @bitCast((value << 12) + (1 << 11))) << 12;
}

fn span(style: Style, y: i32, x_start: i32, x_bound: i32, base: Attributes, d: Deltas) void {
    if (skips(y)) {
        return;
    }
    var adjust = x_start;
    var width = x_bound - x_start;
    var x = sign11(x_start);
    if (x < clip_x0) {
        const delta = clip_x0 - x;
        adjust = adjust + delta;
        x = x + delta;
        width = width - delta;
    }
    if (x + width > clip_x1 + 1) {
        width = clip_x1 + 1 - x;
    }
    if (width <= 0) {
        return;
    }
    var a = base;
    a.add(d.x, adjust);
    a.add(d.y, y);
    if (style.gouraud or style.textured) {
        time = time - width * 2;
    } else if (style.blend >= 0 or mask_eval != 0) {
        time = time - (width + ((width + 1) >> 1));
    } else {
        time = time - width;
    }
    for (0..@intCast(width)) |_| {
        const r = a.r >> 24;
        const g = a.g >> 24;
        const b = a.b >> 24;
        if (style.textured) {
            var color = texel(a.u >> 24, a.v >> 24);
            if (color != 0) {
                if (style.modulate) {
                    var dx: u32 = 3;
                    var dy: u32 = 2;
                    if (dithering) {
                        dx = @intCast(x & 3);
                        dy = @intCast(y & 3);
                    }
                    color = modulate(color, r, g, b, dx, dy);
                }
                plot(x, y, color, style.blend, true);
            }
        } else if (style.gouraud and dithering) {
            plot(x, y, dithered(x, y, r, g, b), style.blend, false);
        } else {
            plot(x, y, pack(r, g, b), style.blend, false);
        }
        x = x + 1;
        a.step(d.x);
    }
}

const Part = struct {
    left: i64 = 0,
    right: i64 = 0,
    left_step: i64 = 0,
    right_step: i64 = 0,
    y: i32 = 0,
    bound: i32 = 0,
    downward: bool = false,
};

fn swap(vertices: *[3]Vertex, a: usize, b: usize) void {
    const temporary = vertices[a];
    vertices[a] = vertices[b];
    vertices[b] = temporary;
}

pub fn triangle(style: Style, source: [3]Vertex) void {
    if (upscale.scale > 1) {
        upscale.triangle(style, source);
        upscale.mirror = false;
    }
    native_triangle(style, source);
    upscale.mirror = true;
}

fn native_triangle(style: Style, source: [3]Vertex) void {
    var p = source;
    var core: u32 = 0;
    if (p[1].x <= p[0].x) {
        core = if (p[2].x <= p[1].x) 4 else 2;
    } else if (p[2].x < p[0].x) {
        core = 4;
    } else {
        core = 1;
    }
    if (p[2].y < p[1].y) {
        swap(&p, 2, 1);
        core = ((core >> 1) & 0x2) | ((core << 1) & 0x4) | (core & 0x1);
    }
    if (p[1].y < p[0].y) {
        swap(&p, 1, 0);
        core = ((core >> 1) & 0x1) | ((core << 1) & 0x2) | (core & 0x4);
    }
    if (p[2].y < p[1].y) {
        swap(&p, 2, 1);
        core = ((core >> 1) & 0x2) | ((core << 1) & 0x4) | (core & 0x1);
    }
    core = core >> 1;
    if (p[0].y == p[2].y or p[2].y - p[0].y >= 512) {
        return;
    }
    if (@abs(p[2].x - p[0].x) >= 1024 or @abs(p[2].x - p[1].x) >= 1024 or @abs(p[1].x - p[0].x) >= 1024) {
        return;
    }
    const xs = [3]i32{ p[0].x, p[1].x, p[2].x };
    const ys = [3]i32{ p[0].y, p[1].y, p[2].y };
    const denominator = cross(xs, ys);
    if (denominator == 0) {
        return;
    }
    var d = Deltas{};
    if (style.gouraud) {
        const rs = [3]i32{ p[0].r, p[1].r, p[2].r };
        const gs = [3]i32{ p[0].g, p[1].g, p[2].g };
        const bs = [3]i32{ p[0].b, p[1].b, p[2].b };
        d.x.r = slope(rs, ys, denominator);
        d.y.r = slope(xs, rs, denominator);
        d.x.g = slope(gs, ys, denominator);
        d.y.g = slope(xs, gs, denominator);
        d.x.b = slope(bs, ys, denominator);
        d.y.b = slope(xs, bs, denominator);
    }
    var base = Attributes{};
    const at = p[core];
    if (style.textured) {
        const us = [3]i32{ p[0].u, p[1].u, p[2].u };
        const vs = [3]i32{ p[0].v, p[1].v, p[2].v };
        d.x.u = slope(us, ys, denominator);
        d.y.u = slope(xs, us, denominator);
        d.x.v = slope(vs, ys, denominator);
        d.y.v = slope(xs, vs, denominator);
        base.u = start_value(at.u);
        base.v = start_value(at.v);
    }
    base.r = start_value(at.r);
    base.g = start_value(at.g);
    base.b = start_value(at.b);
    base.add(d.x, -at.x);
    base.add(d.y, -at.y);

    const long_start = edge(p[0].x);
    const long_step = edge_step(p[2].x - p[0].x, p[2].y - p[0].y);
    var upper: i64 = 0;
    var lower: i64 = 0;
    var right_facing = p[1].x > p[0].x;
    if (p[1].y != p[0].y) {
        upper = edge_step(p[1].x - p[0].x, p[1].y - p[0].y);
        right_facing = upper > long_step;
    }
    if (p[2].y != p[1].y) {
        lower = edge_step(p[2].x - p[1].x, p[2].y - p[1].y);
    }

    var parts: [2]Part = @splat(.{});
    const flip: usize = if (core != 0) 1 else 0;
    const turn: usize = if (core == 2) 3 else 0;
    {
        const part = &parts[flip];
        part.y = p[flip].y;
        part.bound = p[1 ^ flip].y;
        const short = edge(p[flip].x);
        const long = long_start +% (p[flip].y - p[0].y) *% long_step;
        part.left = if (right_facing) long else short;
        part.right = if (right_facing) short else long;
        part.left_step = if (right_facing) long_step else upper;
        part.right_step = if (right_facing) upper else long_step;
        part.downward = flip != 0;
    }
    {
        const part = &parts[flip ^ 1];
        part.y = p[1 ^ turn].y;
        part.bound = p[2 ^ turn].y;
        const short = edge(p[1 ^ turn].x);
        const long = long_start +% (p[1 ^ turn].y - p[0].y) *% long_step;
        part.left = if (right_facing) long else short;
        part.right = if (right_facing) short else long;
        part.left_step = if (right_facing) long_step else lower;
        part.right_step = if (right_facing) lower else long_step;
        part.downward = turn != 0;
    }

    for (&parts) |*part| {
        var yi = part.y;
        var left = part.left;
        var right = part.right;
        if (part.downward) {
            for (0..1024) |_| {
                if (yi <= part.bound) {
                    break;
                }
                yi = yi - 1;
                left = left -% part.left_step;
                right = right -% part.right_step;
                const y = sign11(yi);
                if (y < clip_y0) {
                    break;
                }
                if (y > clip_y1) {
                    time = time - 2;
                    continue;
                }
                span(style, yi, @truncate(left >> 32), @truncate(right >> 32), base, d);
            }
        } else {
            for (0..1024) |_| {
                if (yi >= part.bound) {
                    break;
                }
                const y = sign11(yi);
                if (y > clip_y1) {
                    break;
                }
                if (y < clip_y0) {
                    time = time - 2;
                } else {
                    span(style, yi, @truncate(left >> 32), @truncate(right >> 32), base, d);
                }
                yi = yi + 1;
                left = left +% part.left_step;
                right = right +% part.right_step;
            }
        }
    }
}

pub fn sprite(style: Style, x_at: i32, y_at: i32, width: i32, height: i32, u_at: u32, v_at: u32, color: u32) void {
    const r = color & 0xff;
    const g = (color >> 8) & 0xff;
    const b = (color >> 16) & 0xff;
    const fill = pack(r, g, b);
    var x_start = x_at;
    var y_start = y_at;
    var u: u8 = @truncate(u_at);
    var v: u8 = @truncate(v_at);
    var u_step: u8 = 1;
    var v_step: u8 = 1;
    if (style.textured) {
        if (sprite_flip & 0x1000 != 0) {
            u_step = 255;
            u = u | 1;
        }
        if (sprite_flip & 0x2000 != 0) {
            v_step = 255;
        }
    }
    if (x_start < clip_x0) {
        u = u +% @as(u8, @truncate(@as(u32, @bitCast(clip_x0 - x_start)))) *% u_step;
        x_start = clip_x0;
    }
    if (y_start < clip_y0) {
        v = v +% @as(u8, @truncate(@as(u32, @bitCast(clip_y0 - y_start)))) *% v_step;
        y_start = clip_y0;
    }
    const x_bound = @min(x_at + width, clip_x1 + 1);
    const y_bound = @min(y_at + height, clip_y1 + 1);
    if (y_bound <= y_start) {
        return;
    }
    for (0..@intCast(y_bound - y_start)) |row| {
        const y = y_start + @as(i32, @intCast(row));
        var line_u = u;
        if (!skips(y) and x_bound > x_start) {
            var cost = x_bound - x_start;
            if (style.blend >= 0 or mask_eval != 0) {
                cost = cost + ((((x_bound + 1) & ~@as(i32, 1)) - (x_start & ~@as(i32, 1))) >> 1);
            }
            time = time - cost;
            for (0..@intCast(x_bound - x_start)) |column| {
                const x = x_start + @as(i32, @intCast(column));
                if (style.textured) {
                    var value = texel(line_u, v);
                    if (value != 0) {
                        if (style.modulate) {
                            value = modulate(value, r, g, b, 3, 2);
                        }
                        plot(x, y, value, style.blend, true);
                    }
                    line_u = line_u +% u_step;
                } else {
                    plot(x, y, fill, style.blend, false);
                }
            }
        }
        v = v +% v_step;
    }
}

fn line_step(delta: i32, count: i32) i64 {
    return edge_step(delta, count);
}

pub fn line(style: Style, from: Point, to: Point) void {
    var p0 = from;
    var p1 = to;
    const dx = @abs(p1.x - p0.x);
    const dy = @abs(p1.y - p0.y);
    const count: i32 = @intCast(@max(dx, dy));
    if (dx >= 1024 or dy >= 512) {
        return;
    }
    if (p0.x >= p1.x and count != 0) {
        p0 = to;
        p1 = from;
    }
    time = time - count * 2;
    var x_step: i64 = 0;
    var y_step: i64 = 0;
    var r_step: i32 = 0;
    var g_step: i32 = 0;
    var b_step: i32 = 0;
    if (count != 0) {
        x_step = line_step(p1.x - p0.x, count);
        y_step = line_step(p1.y - p0.y, count);
        if (style.gouraud) {
            r_step = @divTrunc((p1.r - p0.r) * 4096, count);
            g_step = @divTrunc((p1.g - p0.g) * 4096, count);
            b_step = @divTrunc((p1.b - p0.b) * 4096, count);
        }
    }
    var x_at = ((@as(i64, p0.x) << 32) | (1 << 31)) - 1024;
    var y_at = (@as(i64, p0.y) << 32) | (1 << 31);
    if (y_step < 0) {
        y_at = y_at - 1024;
    }
    var r_at = (p0.r << 12) | (1 << 11);
    var g_at = (p0.g << 12) | (1 << 11);
    var b_at = (p0.b << 12) | (1 << 11);
    for (0..@intCast(count + 1)) |_| {
        const x: i32 = @intCast((x_at >> 32) & 2047);
        const y: i32 = @intCast((y_at >> 32) & 2047);
        if (!skips(y)) {
            const r: u32 = @intCast((r_at >> 12) & 0xff);
            const g: u32 = @intCast((g_at >> 12) & 0xff);
            const b: u32 = @intCast((b_at >> 12) & 0xff);
            const value = if (dithering) dithered(x, y, r, g, b) else pack(r, g, b);
            if (x >= clip_x0 and x <= clip_x1 and y >= clip_y0 and y <= clip_y1) {
                plot(x, y, value, style.blend, false);
            }
        }
        x_at = x_at + x_step;
        y_at = y_at + y_step;
        r_at = r_at + r_step;
        g_at = g_at + g_step;
        b_at = b_at + b_step;
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &vram,
        &clut,
        &clut_tag,
        &clip_x0,
        &clip_y0,
        &clip_x1,
        &clip_y1,
        &offset_x,
        &offset_y,
        &mask_set,
        &mask_eval,
        &dithering,
        &draw_to_display,
        &page_x,
        &page_y,
        &sprite_flip,
        &texture_mode,
        &window_and_x,
        &window_add_x,
        &window_and_y,
        &window_add_y,
        &time,
        &skip_line,
        &cache,
    });
}
