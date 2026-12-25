//! Glyph atlas: each glyph is rasterized once by plutovg into one texture.
const std = @import("std");
const c = @import("c");

pub const atlas_size = 2048;

pub const Glyph = struct {
    x: u16,
    y: u16,
    width: u16,
    height: u16,
    left: i16, // from the cell's left edge
    top: i16, // from the baseline
};

const directories = [_][]const u8{ "/usr/share/fonts/TTF/", "/usr/share/fonts/noto/" };
const families = [_][4][]const u8{
    .{ "JetBrainsMonoNerdFontMono-Regular.ttf", "JetBrainsMonoNerdFontMono-Bold.ttf", "JetBrainsMonoNerdFontMono-Italic.ttf", "JetBrainsMonoNerdFontMono-BoldItalic.ttf" },
    .{ "JetBrainsMono-Regular.ttf", "JetBrainsMono-Bold.ttf", "JetBrainsMono-Italic.ttf", "JetBrainsMono-BoldItalic.ttf" },
    .{ "NotoSansMono-Regular.ttf", "NotoSansMono-Bold.ttf", "NotoSansMono-Regular.ttf", "NotoSansMono-Bold.ttf" },
};

/// Used only for characters the main family does not have.
const fallbacks = [_][]const u8{
    "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
    "/usr/share/fonts/noto/NotoSansSymbols2-Regular.ttf",
    "/usr/share/fonts/noto/NotoSansSymbols-Regular.ttf",
};

pub const Font = struct {
    gpa: std.mem.Allocator,
    faces: [4]*c.plutovg_font_face_t,
    fallback: [fallbacks.len]?*c.plutovg_font_face_t = @splat(null),
    size: f32 = 0,
    cell_w: u32 = 0,
    cell_h: u32 = 0,
    baseline: i32 = 0,
    glyphs: std.AutoHashMapUnmanaged(u32, Glyph) = .empty,
    pixels: []u8, // premultiplied BGRA, white
    shelf_x: u32 = 2,
    shelf_y: u32 = 0,
    shelf_h: u32 = 2,
    dirty: bool = true,

    pub fn init(gpa: std.mem.Allocator, size: f32) !Font {
        var faces: [4]*c.plutovg_font_face_t = undefined;
        const found = search: for (directories) |directory| {
            for (families) |family| {
                var loaded: usize = 0;
                for (family, 0..) |file, i| {
                    var buffer: [256]u8 = undefined;
                    const path = try std.fmt.bufPrintSentinel(&buffer, "{s}{s}", .{ directory, file }, 0);
                    faces[i] = c.plutovg_font_face_load_from_file(path.ptr, 0) orelse break;
                    loaded += 1;
                }
                if (loaded == 4) break :search true;
                for (faces[0..loaded]) |face| c.plutovg_font_face_destroy(face);
            }
        } else false;
        if (!found) return error.NoFont;
        var font: Font = .{ .gpa = gpa, .faces = faces, .pixels = try gpa.alloc(u8, atlas_size * atlas_size * 4) };
        for (fallbacks, &font.fallback) |path, *face| face.* = c.plutovg_font_face_load_from_file(path.ptr, 0);
        font.setSize(size);
        return font;
    }

    pub fn deinit(f: *Font) void {
        for (f.faces) |face| c.plutovg_font_face_destroy(face);
        for (f.fallback) |face| if (face) |it| c.plutovg_font_face_destroy(it);
        f.glyphs.deinit(f.gpa);
        f.gpa.free(f.pixels);
    }

    pub fn setSize(f: *Font, size: f32) void {
        f.size = std.math.clamp(size, 6, 96);
        var ascent: f32 = 0;
        var descent: f32 = 0;
        var gap: f32 = 0;
        var advance: f32 = 0;
        c.plutovg_font_face_get_metrics(f.faces[0], f.size, &ascent, &descent, &gap, null);
        c.plutovg_font_face_get_glyph_metrics(f.faces[0], f.size, 'M', &advance, null, null);
        f.cell_w = @max(1, @as(u32, @intFromFloat(@round(advance))));
        f.cell_h = @max(1, @as(u32, @intFromFloat(@ceil(ascent - descent + gap))));
        f.baseline = @intFromFloat(@round(ascent + gap / 2));
        f.clear();
    }

    fn clear(f: *Font) void {
        f.glyphs.clearRetainingCapacity();
        @memset(f.pixels, 0);
        // Pixel (0,0) is opaque white: solid rectangles sample it.
        for (0..2) |y| @memset(f.pixels[y * atlas_size * 4 ..][0..8], 255);
        f.shelf_x = 4;
        f.shelf_y = 0;
        f.shelf_h = 4;
        f.dirty = true;
    }

    /// `style` is bold | italic << 1.
    pub fn glyph(f: *Font, cp: u21, style: u2) !Glyph {
        const key = @as(u32, cp) << 2 | style;
        if (f.glyphs.get(key)) |g| return g;
        const result = try f.rasterize(cp, style);
        try f.glyphs.put(f.gpa, key, result);
        return result;
    }

    /// plutovg has no "has this glyph": a missing one measures like U+FFFF, the "not defined" box.
    fn has(f: *Font, face: *c.plutovg_font_face_t, cp: u21) bool {
        var advance: [2]f32 = undefined;
        var box: [2]c.plutovg_rect_t = undefined;
        for ([_]u21{ cp, 0xffff }, 0..) |point, i| c.plutovg_font_face_get_glyph_metrics(face, f.size, point, &advance[i], null, &box[i]);
        return advance[0] != advance[1] or box[0].w != box[1].w or box[0].h != box[1].h or box[0].y != box[1].y;
    }

    fn rasterize(f: *Font, cp: u21, style: u2) !Glyph {
        var face = f.faces[style];
        if (cp > 0x7f and !f.has(face, cp)) {
            for (f.fallback) |other| {
                if (other) |it| if (f.has(it, cp)) {
                    face = it;
                    break;
                };
            }
        }
        var box: c.plutovg_rect_t = undefined;
        c.plutovg_font_face_get_glyph_metrics(face, f.size, cp, null, null, &box);
        const empty: Glyph = .{ .x = 0, .y = 0, .width = 0, .height = 0, .left = 0, .top = 0 };
        if (!(box.w > 0 and box.h > 0 and box.w < 512 and box.h < 512)) return empty;
        const left: i32 = @intFromFloat(@floor(box.x));
        const top: i32 = @intFromFloat(@floor(box.y));
        const width: u32 = @intCast(@as(i32, @intFromFloat(@ceil(box.x + box.w))) - left);
        const height: u32 = @intCast(@as(i32, @intFromFloat(@ceil(box.y + box.h))) - top);

        if (f.shelf_x + width + 1 > atlas_size) {
            f.shelf_y += f.shelf_h + 1;
            f.shelf_x = 0;
            f.shelf_h = 0;
        }
        if (f.shelf_y + height + 1 > atlas_size) f.clear(); // full: start over

        const surface = c.plutovg_surface_create(@intCast(width), @intCast(height)) orelse return error.OutOfMemory;
        defer c.plutovg_surface_destroy(surface);
        const canvas = c.plutovg_canvas_create(surface) orelse return error.OutOfMemory;
        defer c.plutovg_canvas_destroy(canvas);
        c.plutovg_canvas_set_rgba(canvas, 1, 1, 1, 1);
        c.plutovg_canvas_set_font(canvas, face, f.size);
        _ = c.plutovg_canvas_add_glyph(canvas, cp, @floatFromInt(-left), @floatFromInt(-top));
        c.plutovg_canvas_fill(canvas);

        const stride: usize = @intCast(c.plutovg_surface_get_stride(surface));
        const data = c.plutovg_surface_get_data(surface);
        for (0..height) |row| {
            const to = ((f.shelf_y + row) * atlas_size + f.shelf_x) * 4;
            @memcpy(f.pixels[to..][0 .. width * 4], data[row * stride ..][0 .. width * 4]);
        }
        const result: Glyph = .{
            .x = @intCast(f.shelf_x),
            .y = @intCast(f.shelf_y),
            .width = @intCast(width),
            .height = @intCast(height),
            .left = @intCast(left),
            .top = @intCast(top),
        };
        f.shelf_x += width + 1;
        f.shelf_h = @max(f.shelf_h, height);
        f.dirty = true;
        return result;
    }
};
