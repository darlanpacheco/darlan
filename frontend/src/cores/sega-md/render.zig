const vdp = @import("vdp.zig");

pub const WIDTH: u32 = 320;
pub const HEIGHT: u32 = 480;
const BUFFER: usize = 0x400;
const MARGIN: usize = 0x20;

const Window = struct {
    left: u32 = 0,
    right: u32 = 0,
    enabled: bool = false,
};

const Sprite = struct {
    y: u32 = 0,
    x: u32 = 0,
    attribute: u32 = 0,
    size: u32 = 0,
};

pub var video: [WIDTH * HEIGHT]u32 = @splat(0);
pub var view_width: u32 = 320;

var colors: [256]u32 = @splat(0);
var clip_a: Window = .{};
var clip_window: Window = .{};
var sprites: [20]Sprite = @splat(.{});
var sprite_count: usize = 0;

var lut_background: [0x10000]u8 = undefined;
var lut_object: [0x10000]u8 = undefined;
var lut_background_shadow: [0x10000]u8 = undefined;
var lut_object_shadow: [0x10000]u8 = undefined;
var lut_merge_shadow: [0x10000]u8 = undefined;
var tables_ready = false;

fn strip(color: u32) u8 {
    if ((color & 0x0F) == 0) {
        return @truncate(color & 0xC0);
    }
    return @truncate(color);
}

fn make_background(bx: u32, ax: u32) u8 {
    const bf = bx & 0x7F;
    const bp = (bx & 0x40) != 0;
    const b = bx & 0x0F;
    const af = ax & 0x7F;
    const ap = (ax & 0x40) != 0;
    const a = ax & 0x0F;
    const b_first = if (b != 0) bf else if (a != 0) af else 0;
    const a_first = if (a != 0) af else if (b != 0) bf else 0;
    const color = if (ap) a_first else if (bp) b_first else a_first;
    return strip(color);
}

fn make_object(bx: u32, sx: u32) u8 {
    const bf = bx & 0x3F;
    const marked = (bx & 0x80) != 0;
    const bp = (bx & 0x40) != 0;
    const b = bx & 0x0F;
    const sf = sx & 0x3F;
    const sp = (sx & 0x40) != 0;
    const s = sx & 0x0F;
    if (s == 0) {
        return @truncate(bx);
    }
    var color = sf;
    if (marked) {
        color = bf;
    } else if (!sp and bp and b != 0) {
        color = bf;
    }
    return strip(color) | 0x80;
}

fn make_background_shadow(bx: u32, ax: u32) u8 {
    const bf = bx & 0x7F;
    const bp = (bx & 0x40) != 0;
    const b = bx & 0x0F;
    const af = ax & 0x7F;
    const ap = (ax & 0x40) != 0;
    const a = ax & 0x0F;
    const b_first = if (b != 0) bf else if (a != 0) af else 0;
    const a_first = if (a != 0) af else if (b != 0) bf else 0;
    var color = if (ap) a_first else if (bp) b_first else a_first;
    if (ap or bp) {
        color = color | 0x80;
    }
    return strip(color);
}

fn make_object_shadow(bx: u32, sx: u32) u8 {
    if ((sx & 0x0F) == 0) {
        return @truncate(bx);
    }
    const color = if ((bx & 0x80) != 0) bx & 0x7F else sx & 0x7F;
    return strip(color) | 0x80;
}

fn sprite_shade(bx: u32, sf: u32, si: u32) u32 {
    const bf = bx & 0x3F;
    if ((sf & 0x3E) == 0x3E) {
        if ((sf & 1) != 0) {
            return bf;
        }
        return if ((bx & 0x80) != 0) bf | 0x80 else bf | 0x40;
    }
    if (sf == 0x0E or sf == 0x1E or sf == 0x2E) {
        return sf | 0x40;
    }
    return sf | si;
}

fn make_merge_shadow(bx: u32, sx: u32) u8 {
    const bf = bx & 0x3F;
    const bp = (bx & 0x40) != 0;
    const bi: u32 = if ((bx & 0x80) != 0) 0x40 else 0;
    const b = bx & 0x0F;
    const sf = sx & 0x3F;
    const sp = (sx & 0x40) != 0;
    const si = (sx & 0x40) | bi;
    const s = sx & 0x0F;
    var color = bf | bi;
    if (s != 0 and (sp or !bp or b == 0)) {
        color = sprite_shade(bx, sf, si);
    }
    return strip(color);
}

fn build_tables() void {
    for (0..256) |bx_index| {
        for (0..256) |ax_index| {
            const bx: u32 = @intCast(bx_index);
            const ax: u32 = @intCast(ax_index);
            const at = (bx << 8) | ax;
            lut_background[at] = make_background(bx, ax);
            lut_object[at] = make_object(bx, ax);
            lut_background_shadow[at] = make_background_shadow(bx, ax);
            lut_object_shadow[at] = make_object_shadow(bx, ax);
            lut_merge_shadow[at] = make_merge_shadow(bx, ax);
        }
    }
    tables_ready = true;
}

fn rgb(r: u32, g: u32, b: u32) u32 {
    return ((r * 17) << 16) | ((g * 17) << 8) | (b * 17);
}

pub fn update_color(index: u32, data: u32) void {
    const r = (data >> 6) & 7;
    const g = (data >> 3) & 7;
    const b = data & 7;
    const normal = rgb(r << 1, g << 1, b << 1);
    if ((vdp.reg[12] & 8) != 0) {
        colors[index] = rgb(r, g, b);
        colors[0x40 | index] = normal;
        colors[0x80 | index] = rgb(r | 8, g | 8, b | 8);
    } else {
        colors[index] = normal;
        colors[0x40 | index] = normal;
        colors[0x80 | index] = normal;
    }
}

pub fn sync_colors() void {
    for (0..0x40) |index| {
        update_color(@intCast(index), vdp.cram[index]);
    }
    update_color(0x00, vdp.cram[vdp.border]);
    update_color(0x40, vdp.cram[vdp.border]);
    update_color(0x80, vdp.cram[vdp.border]);
}

pub fn reset() void {
    if (!tables_ready) {
        build_tables();
    }
    video = @splat(0);
    colors = @splat(0);
    sprites = @splat(.{});
    sprite_count = 0;
    view_width = 320;
    sync_colors();
}

fn vram_word(at: u32) u32 {
    const index = at & 0xFFFE;
    return @as(u32, vdp.vram[index]) | (@as(u32, vdp.vram[index + 1]) << 8);
}

fn vram_long(at: u32) u32 {
    return vram_word(at) | (vram_word(at + 2) << 16);
}

fn decode(pattern: u32, row: u32, flip_x: bool) [8]u8 {
    const bits = vram_long((pattern & 0x7FF) * 32 + row * 4);
    var out: [8]u8 = undefined;
    for (0..8) |x| {
        const column: u32 = if (flip_x) 7 - @as(u32, @intCast(x)) else @intCast(x);
        out[x] = @truncate((bits >> @as(u5, @intCast((column ^ 3) * 4))) & 0x0F);
    }
    return out;
}

fn tile_row(attribute: u32, row: u32) [8]u8 {
    const flipped: u32 = if ((attribute & 0x1000) != 0) row ^ 7 else row;
    return decode(attribute & 0x7FF, flipped, (attribute & 0x800) != 0);
}

fn tile_row_interlaced(number: u32, attribute: u32, row: u32) [8]u8 {
    var half = row >> 3;
    var line_row = row & 7;
    if ((attribute & 0x1000) != 0) {
        half = half ^ 1;
        line_row = line_row ^ 7;
    }
    return decode(number * 2 + half, line_row, (attribute & 0x800) != 0);
}

fn draw_column(buffer: *[BUFFER]u8, at: usize, attributes: u32, row: u32) void {
    var attribute = attributes;
    var offset = at;
    for (0..2) |_| {
        const extra: u8 = @intCast(((attribute >> 13) & 7) << 4);
        const pixels = if (vdp.im2)
            tile_row_interlaced(attribute & 0x3FF, attribute, row)
        else
            tile_row(attribute, row);
        for (0..8) |x| {
            buffer[offset + x] = pixels[x] | extra;
        }
        offset = offset + 8;
        attribute = attribute >> 16;
    }
}

const Scroll = struct { a: u32, b: u32 };

fn horizontal_scroll(line_number: u32) Scroll {
    const offset: u32 = switch (vdp.reg[11] & 3) {
        0 => 0,
        1 => (line_number & 7) << 2,
        2 => (line_number & ~@as(u32, 7)) << 2,
        else => line_number << 2,
    };
    return .{
        .a = vram_word(vdp.hscroll_base + offset) & 0x3FF,
        .b = vram_word(vdp.hscroll_base + offset + 2) & 0x3FF,
    };
}

fn field_bit() u32 {
    return (vdp.status >> 4) & 1;
}

fn name_row(table: u32, y: u32) u32 {
    return table + (((y >> 3) << vdp.playfield_shift) & vdp.y_mask);
}

fn draw_plane(plane: u32, line_number: u32, buffer: *[BUFFER]u8) void {
    const table = if (plane != 0) vdp.name_b else vdp.name_a;
    const scroll = horizontal_scroll(line_number);
    const xscroll = if (plane != 0) scroll.b else scroll.a;
    const name_mask = vdp.column_mask >> 1;
    const shift = xscroll & 0x0F;
    var index = ((vdp.column_mask + 1) >> 1) -% ((xscroll >> 4) & name_mask);
    var start: u32 = 0;
    var end: u32 = if ((vdp.reg[12] & 1) != 0) 20 else 16;
    if (plane == 0) {
        if (!clip_a.enabled) {
            return;
        }
        start = clip_a.left;
        end = clip_a.right;
        index = (index +% clip_a.left) & name_mask;
    }
    const per_column = !vdp.im2 and (vdp.reg[11] & 4) != 0;
    if (per_column) {
        end = if ((vdp.reg[12] & 1) != 0) 20 else 16;
    }
    var y: u32 = 0;
    if (vdp.im2) {
        y = (line_number + ((vdp.vsram[plane] >> 1) & 0x3FF)) & vdp.row_mask;
    } else if (per_column) {
        y = line_number & vdp.row_mask;
    } else {
        y = (line_number + (vdp.vsram[plane] & 0x3FF)) & vdp.row_mask;
    }
    if (shift != 0) {
        const row = if (vdp.im2) (y & 7) * 2 + field_bit() else y & 7;
        const attributes = vram_long(name_row(table, y) + (((index -% 1) & name_mask) << 2));
        draw_column(buffer, MARGIN - (0x10 - shift), attributes, row);
    }
    const base = MARGIN + shift;
    var column = start;
    for (0..20) |_| {
        if (column >= end) {
            break;
        }
        if (per_column) {
            y = (line_number + (vdp.vsram[((column << 1) + plane) & 0x3F] & 0x3FF)) & vdp.row_mask;
        }
        const row = if (vdp.im2) (y & 7) * 2 + field_bit() else y & 7;
        const attributes = vram_long(name_row(table, y) + ((index & name_mask) << 2));
        draw_column(buffer, base + (column << 4), attributes, row);
        column = column + 1;
        index = index +% 1;
    }
}

fn draw_window(line_number: u32, buffer: *[BUFFER]u8) void {
    const row = if (vdp.im2) (line_number & 7) * 2 + field_bit() else line_number & 7;
    const width: u5 = if ((vdp.reg[12] & 1) != 0) 7 else 6;
    const table = vdp.name_window | ((line_number >> 3) << width);
    var column = clip_window.left;
    for (0..20) |_| {
        if (column >= clip_window.right) {
            break;
        }
        draw_column(buffer, MARGIN + (column << 4), vram_long(table + column * 4), row);
        column = column + 1;
    }
}

fn set_window(line_number: u32) void {
    const hp = vdp.reg[17] & 0x1F;
    const horizontal_flip = (vdp.reg[17] & 0x80) != 0;
    const vp = (vdp.reg[18] & 0x1F) << 3;
    const vertical_flip = (vdp.reg[18] & 0x80) != 0;
    const width: u32 = if ((vdp.reg[12] & 1) != 0) 20 else 16;
    clip_a = .{};
    clip_window = .{};
    if (vertical_flip == (line_number >= vp)) {
        clip_window = .{ .left = 0, .right = width, .enabled = true };
        return;
    }
    const a = if (horizontal_flip) &clip_window else &clip_a;
    const w = if (horizontal_flip) &clip_a else &clip_window;
    if (hp == 0) {
        a.right = width;
        a.enabled = true;
    } else if (hp > width) {
        w.right = width;
        w.enabled = true;
    } else {
        w.right = hp;
        a.left = hp;
        a.right = width;
        clip_a.enabled = true;
        clip_window.enabled = true;
    }
}

pub fn parse_sprites(line_number: u32) void {
    const wide = (vdp.reg[12] & 1) != 0;
    const limit: usize = if (wide) 20 else 16;
    const total: usize = if (wide) 80 else 64;
    const pixel_limit: u32 = if (wide) 320 else 256;
    var pixels: u32 = 0;
    var link: u32 = 0;
    sprite_count = 0;
    for (0..total) |_| {
        const q = link << 3;
        const p = vdp.sprite_base + (link << 3);
        const raw_y = @as(u32, vdp.sat[q]) | (@as(u32, vdp.sat[q + 1]) << 8);
        const y = if (vdp.im2) (raw_y >> 1) & 0x1FF else raw_y & 0x1FF;
        const size: u32 = vdp.sat[q + 3];
        const height = ((size & 3) + 1) * 8;
        if (line_number >= y and line_number < y + height) {
            pixels = pixels + (((size >> 2) & 3) + 1) * 8;
            if (pixels > pixel_limit) {
                vdp.status = vdp.status | 0x40;
                return;
            }
            sprites[sprite_count] = .{
                .y = raw_y,
                .x = vram_word(p + 6),
                .attribute = vram_word(p + 4),
                .size = size,
            };
            sprite_count = sprite_count + 1;
            if (sprite_count == limit) {
                vdp.status = vdp.status | 0x40;
                return;
            }
        }
        link = vdp.sat[q + 2] & 0x7F;
        if (link == 0) {
            break;
        }
    }
}

fn draw_sprites(line_number: u32, buffer: *[BUFFER]u8, lut: *const [0x10000]u8) void {
    const wide = (vdp.reg[12] & 1) != 0;
    const pixel_limit: u32 = if (wide) 320 else 256;
    const left: u32 = 0x80;
    const right: u32 = 0x80 + pixel_limit;
    var pixels: u32 = 0;
    var seen_nonzero = false;
    for (sprites[0..sprite_count]) |sprite| {
        const size = sprite.size & 0x0F;
        const x = sprite.x & 0x1FF;
        const columns = ((size >> 2) & 3) + 1;
        const rows = (size & 3) + 1;
        const width = columns * 8;
        if (x != 0) {
            seen_nonzero = true;
        } else if (seen_nonzero) {
            return;
        }
        if (pixels > pixel_limit) {
            return;
        }
        pixels = pixels + width;
        if (x + width < left or x >= right) {
            continue;
        }
        const y = if (vdp.im2) (sprite.y >> 1) & 0x1FF else sprite.y & 0x1FF;
        const attribute = sprite.attribute;
        const palette: u8 = @truncate((attribute >> 9) & 0x70);
        const delta = line_number -% y;
        const cell_row = (delta >> 3) & 3;
        const row = if (vdp.im2) (delta & 7) * 2 + field_bit() else delta & 7;
        var at: usize = MARGIN + x - 0x80;
        for (0..columns) |column_index| {
            const column: u32 = @intCast(column_index);
            const cell_x = if ((attribute & 0x800) != 0) columns - 1 - column else column;
            const cell_y = if ((attribute & 0x1000) != 0) (rows -% 1) -% cell_row else cell_row;
            var name: u32 = 0xFFFFFFFF;
            if (cell_row < rows) {
                name = cell_y + cell_x * rows;
            }
            const row_pixels = if (vdp.im2)
                tile_row_interlaced(((attribute & 0x3FF) +% name) & 0x3FF, attribute, row)
            else
                tile_row(((attribute & 0x7FF) +% name) & 0x7FF | (attribute & 0x1800), row);
            for (0..8) |pixel| {
                const under = buffer[at + pixel];
                const color = row_pixels[pixel];
                if ((under & 0x8F) > 0x80 and color != 0) {
                    vdp.status = vdp.status | 0x20;
                }
                buffer[at + pixel] = lut[(@as(usize, under) << 8) | (color | palette)];
            }
            at = at + 8;
        }
    }
}

fn merge(a: []const u8, b: []const u8, out: []u8, lut: *const [0x10000]u8) void {
    for (out, a, b) |*target, first, second| {
        target.* = lut[(@as(usize, second) << 8) | first];
    }
}

pub fn line(line_number: u32) void {
    var output: [BUFFER]u8 = @splat(0);
    const width: u32 = if ((vdp.reg[12] & 1) != 0) 320 else 256;
    const span: usize = width;
    if (line_number == 120) {
        view_width = width;
    }
    if ((vdp.reg[1] & 0x40) == 0 or line_number >= vdp.visible_end) {
        @memset(output[MARGIN .. MARGIN + span], @intCast(0x40 | vdp.border));
    } else {
        var plane_a: [BUFFER]u8 = @splat(0);
        var plane_b: [BUFFER]u8 = @splat(0);
        set_window(line_number);
        draw_plane(0, line_number, &plane_a);
        draw_plane(1, line_number, &plane_b);
        draw_window(line_number, &plane_a);
        const a = plane_a[MARGIN .. MARGIN + span];
        const b = plane_b[MARGIN .. MARGIN + span];
        if ((vdp.reg[12] & 8) != 0) {
            var background: [BUFFER]u8 = @splat(0);
            var objects: [BUFFER]u8 = @splat(0);
            merge(a, b, background[MARGIN .. MARGIN + span], &lut_background_shadow);
            draw_sprites(line_number, &objects, &lut_object_shadow);
            merge(objects[MARGIN .. MARGIN + span], background[MARGIN .. MARGIN + span], output[MARGIN .. MARGIN + span], &lut_merge_shadow);
        } else {
            merge(a, b, output[MARGIN .. MARGIN + span], &lut_background);
            draw_sprites(line_number, &output, &lut_object);
        }
        if ((vdp.reg[0] & 0x20) != 0) {
            @memset(output[MARGIN .. MARGIN + 8], @intCast(0x40 | vdp.border));
        }
    }
    const target = (line_number + ((240 - vdp.visible_end) >> 1)) % vdp.lines;
    if (target < 240) {
        const row: usize = if (vdp.interlace) target * 2 + vdp.field else target;
        const start = row * WIDTH;
        for (0..span) |x| {
            video[start + x] = colors[output[MARGIN + x]];
        }
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &video,
        &view_width,
        &colors,
        &clip_a,
        &clip_window,
        &sprites,
        &sprite_count,
    });
}
