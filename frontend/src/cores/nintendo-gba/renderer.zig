const std = @import("std");
const video = @import("video.zig");
const io = @import("io.zig");
const memory = @import("memory.zig");

const WIDTH: i32 = 240;
const HEIGHT: i32 = 160;

const FLAG_PRIORITY: u32 = 0xC0000000;
const FLAG_IS_BACKGROUND: u32 = 0x08000000;
const FLAG_UNWRITTEN: u32 = 0xFC000000;
const FLAG_REBLEND: u32 = 0x04000000;
const FLAG_TARGET_1: u32 = 0x02000000;
const FLAG_TARGET_2: u32 = 0x01000000;
const FLAG_OBJWIN: u32 = 0x01000000;
const FLAG_ORDER_MASK: u32 = 0xF8000000;
const OFFSET_PRIORITY: u5 = 30;
const OFFSET_INDEX: u5 = 28;

const ENABLED_MAX: i32 = 4;
const WINDOWS_MAXIMUM = 8;

const BLEND_NONE: u32 = 0;
const BLEND_ALPHA: u32 = 1;
const BLEND_BRIGHTEN: u32 = 2;
const BLEND_DARKEN: u32 = 3;

const OBJ_MODE_SEMITRANSPARENT: u32 = 1;
const OBJ_MODE_OBJWIN: u32 = 2;
const OBJ_HBLANK_FREE_LENGTH: i32 = 954;
const OBJ_LENGTH: i32 = 1210;
const BASE_TILE: u32 = 0x10000;

const COLOR_WHITE: u32 = 0x00FFFFFF;

const WINDOW_BG0: u32 = 0x01;
const WINDOW_OBJ: u32 = 0x10;
const WINDOW_BLEND: u32 = 0x20;

const object_sizes = [16][2]i32{
    .{ 8, 8 },   .{ 16, 16 }, .{ 32, 32 }, .{ 64, 64 },
    .{ 16, 8 },  .{ 32, 8 },  .{ 32, 16 }, .{ 64, 32 },
    .{ 8, 16 },  .{ 8, 32 },  .{ 16, 32 }, .{ 32, 64 },
    .{ 0, 0 },   .{ 0, 0 },   .{ 0, 0 },   .{ 0, 0 },
};

const Background = struct {
    index: u32 = 0,
    enabled: i32 = 0,
    priority: u32 = 0,
    char_base: u32 = 0,
    mosaic: bool = false,
    multipalette: bool = false,
    screen_base: u32 = 0,
    overflow: bool = false,
    size: u32 = 0,
    target1: bool = false,
    target2: bool = false,
    x: u32 = 0,
    y: u32 = 0,
    refx: i32 = 0,
    refy: i32 = 0,
    dx: i32 = 256,
    dmx: i32 = 0,
    dy: i32 = 0,
    dmy: i32 = 256,
    sx: i32 = 0,
    sy: i32 = 0,
    flags: u32 = 0,
    objwin_flags: u32 = 0,
    objwin_force_enable: bool = false,
    objwin_only: bool = false,
    variant: bool = false,
};

const WindowControl = struct {
    value: u32 = 0,
    priority: i32 = 0,
};

const WindowN = struct {
    h_start: u32 = 0,
    h_end: u32 = 0,
    v_start: u32 = 0,
    v_end: u32 = 0,
    control: WindowControl = .{},
    on: bool = false,
};

const Window = struct {
    end_x: u32 = 0,
    control: WindowControl = .{},
};

const Sprite = struct {
    a: u32 = 0,
    b: u32 = 0,
    c: u32 = 0,
    y: i32 = 0,
    end_y: i32 = 0,
    cycles: i32 = 0,
    index: i32 = 0,
};

pub var output: [240 * 160]u32 = @splat(COLOR_WHITE);

var dispcnt: u32 = 0x0080;
var row: [240]u32 = @splat(0);
var sprite_layer: [240]u32 = @splat(0);
var sprite_cycles_remaining: i32 = 0;

var target1_obj: bool = false;
var target1_backdrop: bool = false;
var target2_obj: bool = false;
var target2_backdrop: bool = false;
var blend_dirty: bool = false;
var blend_effect: u32 = BLEND_NONE;
var normal_palette: [512]u32 = @splat(0);
var variant_palette: [512]u32 = @splat(0);

var blda: u32 = 0;
var bldb: u32 = 0;
var bldy: u32 = 0;

var mosaic: u32 = 0;
var stereo: bool = false;

var window_n: [2]WindowN = .{ .{}, .{} };
var winout: WindowControl = .{};
var objwin: WindowControl = .{};
var current_window: WindowControl = .{};

var window_count: usize = 0;
var windows: [WINDOWS_MAXIMUM]Window = @splat(.{});

var backgrounds: [4]Background = @splat(.{});

var force_target1: bool = false;
var oam_dirty: bool = true;
var oam_maximum: usize = 0;
var sprites: [128]Sprite = @splat(.{});

var next_y: i32 = 0;

// A line is drawn again only if something it reads changed since it was last drawn.
const LineState = struct {
    changes: u64 = 0,
    reference: [4]i32 = @splat(0),
    windows: [2]bool = @splat(false),
};

var changes: u64 = 1;
var lines: [160]LineState = @splat(.{});
var registers: [0x30]u32 = @splat(0xFFFFFFFF);
var span_start: i32 = 0;
var span_end: i32 = 0;

pub fn start() void {
    reset();
    @memset(&output, COLOR_WHITE);
}

pub fn invalidate() void {
    changes += 1;
}

pub fn reset() void {
    invalidate();
    registers = @splat(0xFFFFFFFF);
    dispcnt = 0x0080;

    target1_obj = false;
    target1_backdrop = false;
    target2_obj = false;
    target2_backdrop = false;
    blend_effect = BLEND_NONE;

    for (0..512) |index| {
        const offset: u32 = @intCast(index * 2);
        write_palette(offset, memory.read_16(&video.palette, offset));
    }

    blend_dirty = false;
    update_palettes();

    blda = 0;
    bldb = 0;
    bldy = 0;

    window_n[0] = .{ .control = .{ .priority = 0 } };
    window_n[1] = .{ .control = .{ .priority = 1 } };
    objwin = .{ .priority = 2 };
    winout = .{ .priority = 3 };
    oam_dirty = true;
    oam_maximum = 0;

    mosaic = 0;
    stereo = false;
    next_y = 0;

    for (0..4) |index| {
        backgrounds[index] = .{ .index = @intCast(index) };
    }
}

pub fn write_vram() void {
    invalidate();
}

pub fn write_oam() void {
    invalidate();
    oam_dirty = true;
}

pub fn get_output() []const u32 {
    return &output;
}

fn color_from_555(value: u32) u32 {
    const red = value & 0x1F;
    const green = (value >> 5) & 0x1F;
    const blue = (value >> 10) & 0x1F;

    const color = (red << 19) | (green << 11) | (blue << 3);
    return color | ((color >> 5) & 0x070707);
}

fn mix(weight_a: u32, color_a: u32, weight_b: u32, color_b: u32) u32 {
    var result: u32 = 0;

    var a = color_a & 0xFF;
    var b = color_b & 0xFF;
    result = result | (((a * weight_a + b * weight_b) / 16) & 0x1FF);
    if (result & 0x00000100 != 0) {
        result = 0x000000FF;
    }

    a = color_a & 0xFF00;
    b = color_b & 0xFF00;
    result = result | (((a * weight_a + b * weight_b) / 16) & 0x1FF00);
    if (result & 0x00010000 != 0) {
        result = (result & 0x000000FF) | 0x0000FF00;
    }

    a = color_a & 0xFF0000;
    b = color_b & 0xFF0000;
    result = result | (((a * weight_a + b * weight_b) / 16) & 0x1FF0000);
    if (result & 0x01000000 != 0) {
        result = (result & 0x0000FFFF) | 0x00FF0000;
    }

    return result;
}

fn brighten(color: u32, amount: u32) u32 {
    var result: u32 = 0;
    const masks = [3]u32{ 0xFF, 0xFF00, 0xFF0000 };

    for (masks) |mask| {
        const channel = color & mask;
        result = result | ((channel + ((mask - channel) * amount) / 16) & mask);
    }

    return result;
}

fn darken(color: u32, amount: u32) u32 {
    var result: u32 = 0;
    const masks = [3]u32{ 0xFF, 0xFF00, 0xFF0000 };

    for (masks) |mask| {
        const channel = color & mask;
        result = result | ((channel - (channel * amount) / 16) & mask);
    }

    return result;
}

fn is_writable(pixel: u32) bool {
    return pixel & 0xFE000000 != 0;
}

fn composite_blend_objwin(pixel: *u32, input: u32, current: u32) void {
    var color = input;

    if (color >= current) {
        if (current & FLAG_TARGET_1 != 0 and color & FLAG_TARGET_2 != 0) {
            color = mix(blda, current, bldb, color);
        } else {
            color = current & (0x00FFFFFF | FLAG_REBLEND | FLAG_OBJWIN);
        }
    } else {
        color = (color & ~FLAG_TARGET_2) | (current & FLAG_OBJWIN);
    }

    pixel.* = color;
}

fn composite_blend_no_objwin(pixel: *u32, input: u32, current: u32) void {
    var color = input;

    if (color >= current) {
        if (current & FLAG_TARGET_1 != 0 and color & FLAG_TARGET_2 != 0) {
            color = mix(blda, current, bldb, color);
        } else {
            color = current & (0x00FFFFFF | FLAG_REBLEND | FLAG_OBJWIN);
        }
    } else {
        color = color & ~FLAG_TARGET_2;
    }

    pixel.* = color;
}

fn composite_no_blend_objwin(pixel: *u32, input: u32, current: u32) void {
    var color = input;

    if (color < current) {
        color = color | (current & FLAG_OBJWIN);
    } else {
        color = current & (0x00FFFFFF | FLAG_REBLEND | FLAG_OBJWIN);
    }

    pixel.* = color;
}

fn composite_no_blend_no_objwin(pixel: *u32, input: u32, current: u32) void {
    var color = input;

    if (color >= current) {
        color = current & (0x00FFFFFF | FLAG_REBLEND | FLAG_OBJWIN);
    }

    pixel.* = color;
}

fn composite(pixel: *u32, color: u32, current: u32, blend: bool, objwin_path: bool) void {
    if (blend) {
        if (objwin_path) {
            composite_blend_objwin(pixel, color, current);
        } else {
            composite_blend_no_objwin(pixel, color, current);
        }
    } else {
        if (objwin_path) {
            composite_no_blend_objwin(pixel, color, current);
        } else {
            composite_no_blend_no_objwin(pixel, color, current);
        }
    }
}

const Palettes = struct {
    palette: *const [512]u32,
    objwin_palette: *const [512]u32,
    objwin_path: bool,
};

fn prepare_palettes(background: *const Background) Palettes {
    var palette: *const [512]u32 = &normal_palette;
    if (background.variant) {
        palette = &variant_palette;
    }

    var objwin_palette: *const [512]u32 = &normal_palette;
    const objwin_path = dispcnt & 0x8000 != 0;

    if (objwin_path) {
        if (background.target1 and objwin.value & WINDOW_BLEND != 0 and (blend_effect == BLEND_BRIGHTEN or blend_effect == BLEND_DARKEN)) {
            objwin_palette = &variant_palette;
        }
    }

    return .{ .palette = palette, .objwin_palette = objwin_palette, .objwin_path = objwin_path };
}

fn composite_indexed(background: *const Background, palettes: Palettes, pixel: *u32, index: u32) void {
    const current = pixel.*;
    const flags = background.flags;
    const blend = flags & FLAG_TARGET_2 != 0;

    if (palettes.objwin_path) {
        if (!(background.objwin_force_enable or ((current & FLAG_OBJWIN == 0) == background.objwin_only))) {
            return;
        }

        var color: u32 = 0;
        var merged_flags = flags;

        if (current & FLAG_OBJWIN != 0) {
            merged_flags = background.objwin_flags;
            color = palettes.objwin_palette[index];
        } else if (current & (FLAG_IS_BACKGROUND | FLAG_REBLEND) == FLAG_REBLEND) {
            color = normal_palette[index];
        } else {
            color = palettes.palette[index];
        }

        composite(pixel, color | merged_flags, current, blend, true);
        return;
    }

    var color: u32 = 0;
    if (current & (FLAG_IS_BACKGROUND | FLAG_REBLEND) == FLAG_REBLEND) {
        color = normal_palette[index];
    } else {
        color = palettes.palette[index];
    }

    composite(pixel, color | flags, current, blend, false);
}

fn read_vram_16(offset: u32) u32 {
    return memory.read_16(&video.vram, offset);
}

fn read_vram_32(offset: u32) u32 {
    return memory.read_32(&video.vram, offset);
}

fn draw_tiles(background: *const Background, palettes: Palettes, y_base: u32, in_y: u32) void {
    var x: u32 = @intCast(span_start);
    const end: u32 = @intCast(span_end);
    for (0..31) |_| {
        if (x >= end) {
            break;
        }

        const local_x = (x +% background.x) & 0x1FF;
        var x_base = local_x & 0xF8;
        if (background.size & 1 != 0) {
            x_base = x_base + ((local_x & 0x100) << 5);
        }
        const map_data = read_vram_16((y_base + (x_base >> 3)) << 1);

        var local_y = in_y & 7;
        if (map_data & 0x0800 != 0) {
            local_y = 7 - local_y;
        }

        const first = local_x & 7;
        const count = @min(8 - first, end - x);
        const flip = map_data & 0x0400 != 0;
        const pixels = row[x..][0..count];
        x = x + count;

        if (!background.multipalette) {
            const char_base = background.char_base + ((map_data & 0x03FF) << 5) + (local_y << 2);
            if (count == 8 and char_base >= 0x10000) {
                continue;
            }

            var data = read_vram_32(char_base);
            if (data == 0) {
                continue;
            }
            if (flip) {
                data = @byteSwap(data);
                data = ((data & 0x0F0F0F0F) << 4) | ((data >> 4) & 0x0F0F0F0F);
            }
            data = data >> @intCast(first * 4);
            const palette_data = ((map_data & 0xF000) >> 12) << 4;

            for (pixels) |*pixel| {
                const pixel_data = data & 0xF;
                data = data >> 4;
                if (pixel_data != 0 and is_writable(pixel.*)) {
                    composite_indexed(background, palettes, pixel, palette_data | pixel_data);
                }
            }
        } else {
            const char_base = background.char_base + ((map_data & 0x03FF) << 6) + (local_y << 3);
            if (char_base >= 0x10000) {
                continue;
            }

            for (pixels, first..) |*pixel, position| {
                const column = if (flip) 7 - position else position;
                const pixel_data: u32 = video.vram[char_base + column];
                if (pixel_data != 0 and is_writable(pixel.*)) {
                    composite_indexed(background, palettes, pixel, pixel_data);
                }
            }
        }
    }
}

fn draw_mode_0(background: *const Background, line: i32) void {
    var y = line;
    if (background.mosaic) {
        const mosaic_v: i32 = @intCast(((mosaic >> 4) & 0xF) + 1);
        y = y - @rem(y, mosaic_v);
    }

    const in_y: u32 = @as(u32, @bitCast(y)) +% background.y;

    var y_base = in_y & 0xF8;
    if (background.size == 2) {
        y_base = y_base + (in_y & 0x100);
    } else if (background.size == 3) {
        y_base = y_base + ((in_y & 0x100) << 1);
    }
    y_base = (background.screen_base >> 1) + (y_base << 2);

    const palettes = prepare_palettes(background);
    if (!background.mosaic or mosaic & 0xF == 0) {
        draw_tiles(background, palettes, y_base, in_y);
        return;
    }
    const start_x: u32 = (@as(u32, @bitCast(span_start)) +% background.x) & 0x1FF;
    const length = span_end - span_start;
    const offset: i32 = @intCast(start_x & 7);

    var mosaic_h: i32 = 1;
    if (background.mosaic and mosaic & 0xF != 0) {
        mosaic_h = @intCast((mosaic & 0xF) + 1);
    }

    var x = span_start;
    for (0..240) |_| {
        if (x >= span_end) {
            break;
        }

        const pixel = &row[@intCast(x)];
        var sample_x = x;
        if (mosaic_h > 1) {
            sample_x = x - @rem(x, mosaic_h);
        }

        const local_x: u32 = (@as(u32, @bitCast(sample_x)) +% background.x) & 0x1FF;

        var x_base = local_x & 0xF8;
        if (background.size & 1 != 0) {
            x_base = x_base + ((local_x & 0x100) << 5);
        }
        const map_data = read_vram_16((y_base + (x_base >> 3)) << 1);

        var local_y = in_y & 7;
        if (map_data & 0x0800 != 0) {
            local_y = 7 - local_y;
        }

        var column = local_x & 7;
        if (map_data & 0x0400 != 0) {
            column = 7 - column;
        }

        const relative = x - span_start + offset;
        const tile = @divTrunc(relative, 8);
        const full_tile = tile * 8 >= offset and (tile + 1) * 8 <= length + offset;

        if (!background.multipalette) {
            const char_base = background.char_base + ((map_data & 0x03FF) << 5) + (local_y << 2);
            const checked = mosaic_h > 1 or full_tile;

            if (!(checked and char_base >= 0x10000)) {
                const tile_data = read_vram_32(char_base);
                const pixel_data = (tile_data >> @intCast(column * 4)) & 0xF;

                if (pixel_data != 0 and is_writable(pixel.*)) {
                    const palette_data = ((map_data & 0xF000) >> 12) << 4;
                    composite_indexed(background, palettes, pixel, palette_data | pixel_data);
                }
            }
        } else {
            const char_base = background.char_base + ((map_data & 0x03FF) << 6) + (local_y << 3);

            if (char_base < 0x10000) {
                const pixel_data: u32 = video.vram[char_base + column];

                if (pixel_data != 0 and is_writable(pixel.*)) {
                    composite_indexed(background, palettes, pixel, pixel_data);
                }
            }
        }

        x = x + 1;
    }
}

const BitmapState = struct {
    x: i32,
    y: i32,
    mosaic_h: i32,
    mosaic_wait: i32,
    local_x: i32,
    local_y: i32,
};

fn bitmap_start(background: *const Background, in_y: i32) BitmapState {
    var state: BitmapState = .{
        .x = background.sx +% (span_start - 1) *% background.dx,
        .y = background.sy +% (span_start - 1) *% background.dy,
        .mosaic_h = 0,
        .mosaic_wait = 0,
        .local_x = 0,
        .local_y = 0,
    };

    if (background.mosaic) {
        const mosaic_v: i32 = @intCast(((mosaic >> 4) & 0xF) + 1);
        var mosaic_h: i32 = @intCast((mosaic & 0xF) + 1);
        state.mosaic_wait = @rem(mosaic_h - span_start + WIDTH * mosaic_h, mosaic_h);
        const start_x = span_start - @rem(span_start, mosaic_h);
        mosaic_h = mosaic_h - 1;
        state.mosaic_h = mosaic_h;

        state.local_x = -%(@rem(in_y, mosaic_v)) *% background.dmx;
        state.local_y = -%(@rem(in_y, mosaic_v)) *% background.dmy;
        state.x = state.x +% state.local_x;
        state.y = state.y +% state.local_y;
        state.local_x = state.local_x +% background.sx +% start_x *% background.dx;
        state.local_y = state.local_y +% background.sy +% start_x *% background.dy;
    }

    return state;
}

fn draw_mode_2(background: *const Background, in_y: i32) void {
    const size_adjusted: i32 = @as(i32, 0x8000) << @intCast(background.size);
    var state = bitmap_start(background, in_y);
    const palettes = prepare_palettes(background);

    const screen_base = background.screen_base;
    const char_base = background.char_base;
    var pixel_data: u32 = 0;

    if (state.mosaic_h > 1) {
        var sample = background.overflow;
        if (!background.overflow) {
            sample = (state.x | state.y) & ~(size_adjusted - 1) == 0;
        }
        if (sample) {
            state.local_x = state.local_x & (size_adjusted - 1);
            state.local_y = state.local_y & (size_adjusted - 1);
            pixel_data = fetch_affine(screen_base, char_base, background.size, state.local_x, state.local_y);
        }
    }

    var out_x = span_start;
    for (0..240) |_| {
        if (out_x >= span_end) {
            break;
        }

        const pixel = &row[@intCast(out_x)];
        out_x = out_x + 1;

        state.x = state.x +% background.dx;
        state.y = state.y +% background.dy;

        const current = pixel.*;
        var skip = false;

        if (state.mosaic_h <= 1 or state.mosaic_wait == 0) {
            if (background.overflow) {
                state.local_x = state.x & (size_adjusted - 1);
                state.local_y = state.y & (size_adjusted - 1);
            } else if ((state.x | state.y) & ~(size_adjusted - 1) != 0) {
                skip = true;
            } else {
                state.local_x = state.x;
                state.local_y = state.y;
            }

            if (!skip) {
                pixel_data = fetch_affine(screen_base, char_base, background.size, state.local_x, state.local_y);
                if (state.mosaic_h > 1) {
                    state.mosaic_wait = state.mosaic_h;
                }
            }
        } else {
            state.mosaic_wait = state.mosaic_wait - 1;
        }

        if (skip) {
            continue;
        }

        if (pixel_data != 0 and is_writable(current)) {
            composite_indexed(background, palettes, pixel, pixel_data);
        }
    }
}

fn fetch_affine(screen_base: u32, char_base: u32, size: u32, local_x: i32, local_y: i32) u32 {
    const x: u32 = @bitCast(local_x);
    const y: u32 = @bitCast(local_y);

    const map_index = (x >> 11) + (((y >> 7) & 0x7F0) << @intCast(size));
    const map_data: u32 = video.vram[screen_base + map_index];
    const tile_index = (map_data << 6) + ((y & 0x700) >> 5) + ((x & 0x700) >> 8);

    return video.vram[char_base + tile_index];
}

fn in_bitmap(local_x: i32, local_y: i32, width: i32, height: i32) bool {
    return local_x >= 0 and local_y >= 0 and (local_x >> 8) < width and (local_y >> 8) < height;
}

fn composite_direct(background: *const Background, pixel: *u32, color: u32) void {
    const current = pixel.*;
    const objwin_path = dispcnt & 0x8000 != 0;

    if (objwin_path and (current & FLAG_OBJWIN == 0) == background.objwin_only) {
        return;
    }

    var merged_flags = background.flags;
    if (current & FLAG_OBJWIN != 0) {
        merged_flags = background.objwin_flags;
    }

    if (!background.variant) {
        composite_blend_objwin(pixel, color | merged_flags, current);
    } else if (blend_effect == BLEND_BRIGHTEN) {
        composite_blend_objwin(pixel, brighten(color, bldy) | merged_flags, current);
    } else if (blend_effect == BLEND_DARKEN) {
        composite_blend_objwin(pixel, darken(color, bldy) | merged_flags, current);
    }
}

fn draw_direct_bitmap(background: *const Background, in_y: i32, width: i32, height: i32, stride: i32, offset: u32) void {
    var state = bitmap_start(background, in_y);

    var color = normal_palette[0];
    if (state.mosaic_wait != 0 and in_bitmap(state.local_x, state.local_y, width, height)) {
        color = color_from_555(read_vram_16(bitmap_offset(state.local_x, state.local_y, stride, offset)));
    }

    var out_x = span_start;
    for (0..240) |_| {
        if (out_x >= span_end) {
            break;
        }

        const pixel = &row[@intCast(out_x)];
        out_x = out_x + 1;

        state.x = state.x +% background.dx;
        state.y = state.y +% background.dy;

        if (!in_bitmap(state.x, state.y, width, height) and state.mosaic_wait == 0) {
            continue;
        }
        state.local_x = state.x;
        state.local_y = state.y;

        if (state.mosaic_wait == 0) {
            color = color_from_555(read_vram_16(bitmap_offset(state.local_x, state.local_y, stride, offset)));
            state.mosaic_wait = state.mosaic_h;
        } else {
            state.mosaic_wait = state.mosaic_wait - 1;
        }

        composite_direct(background, pixel, color);
    }
}

fn bitmap_offset(local_x: i32, local_y: i32, stride: i32, offset: u32) u32 {
    const position = (local_x >> 8) * 2 + (local_y >> 8) * stride;
    return offset + @as(u32, @intCast(position));
}

fn get_frame_offset() u32 {
    if (dispcnt & 0x10 != 0) {
        return 0xA000;
    }

    return 0;
}

fn draw_mode_4(background: *const Background, in_y: i32) void {
    var state = bitmap_start(background, in_y);
    const palettes = prepare_palettes(background);
    const offset = get_frame_offset();

    var color: u32 = 0;
    if (state.mosaic_wait != 0 and in_bitmap(state.local_x, state.local_y, WIDTH, HEIGHT)) {
        color = video.vram[offset + @as(u32, @intCast((state.local_x >> 8) + (state.local_y >> 8) * WIDTH))];
    }

    var out_x = span_start;
    for (0..240) |_| {
        if (out_x >= span_end) {
            break;
        }

        const pixel = &row[@intCast(out_x)];
        out_x = out_x + 1;

        state.x = state.x +% background.dx;
        state.y = state.y +% background.dy;

        if (!in_bitmap(state.x, state.y, WIDTH, HEIGHT) and state.mosaic_wait == 0) {
            continue;
        }
        state.local_x = state.x;
        state.local_y = state.y;

        if (state.mosaic_wait == 0) {
            color = video.vram[offset + @as(u32, @intCast((state.local_x >> 8) + (state.local_y >> 8) * WIDTH))];
            state.mosaic_wait = state.mosaic_h;
        } else {
            state.mosaic_wait = state.mosaic_wait - 1;
        }

        const current = pixel.*;
        if (color == 0 or !is_writable(current)) {
            continue;
        }

        if (!palettes.objwin_path) {
            composite_blend_no_objwin(pixel, palettes.palette[color] | background.flags, current);
        } else if (background.objwin_force_enable or (current & FLAG_OBJWIN == 0) == background.objwin_only) {
            var merged_flags = background.flags;
            var palette = palettes.palette;
            if (current & FLAG_OBJWIN != 0) {
                merged_flags = background.objwin_flags;
                palette = palettes.objwin_palette;
            }
            composite_blend_objwin(pixel, palette[color] | merged_flags, current);
        }
    }
}

pub fn write_palette(address: u32, value: u32) void {
    invalidate();
    const color = color_from_555(value);
    const index = (address >> 1) & 0x1FF;

    normal_palette[index] = color;

    if (blend_effect == BLEND_BRIGHTEN) {
        variant_palette[index] = brighten(color, bldy);
    } else if (blend_effect == BLEND_DARKEN) {
        variant_palette[index] = darken(color, bldy);
    }
}

fn update_palettes() void {
    for (0..512) |index| {
        if (blend_effect == BLEND_BRIGHTEN) {
            variant_palette[index] = brighten(normal_palette[index], bldy);
        } else if (blend_effect == BLEND_DARKEN) {
            variant_palette[index] = darken(normal_palette[index], bldy);
        } else {
            variant_palette[index] = normal_palette[index];
        }
    }
}

fn update_flags(background: *Background) void {
    var flags = (background.priority << OFFSET_PRIORITY) | (background.index << OFFSET_INDEX) | FLAG_IS_BACKGROUND;
    if (background.target2) {
        flags = flags | FLAG_TARGET_2;
    }

    var objwin_flags = flags;

    if (blend_effect == BLEND_ALPHA) {
        if (blda == 0x10 and bldb == 0) {
            flags = flags & ~FLAG_TARGET_2;
            objwin_flags = objwin_flags & ~FLAG_TARGET_2;
        } else if (background.target1) {
            if (current_window.value & WINDOW_BLEND != 0) {
                flags = flags | FLAG_TARGET_1;
            }
            if (objwin.value & WINDOW_BLEND != 0) {
                objwin_flags = objwin_flags | FLAG_TARGET_1;
            }
        }
    }

    background.flags = flags;
    background.objwin_flags = objwin_flags;
    background.variant = background.target1 and current_window.value & WINDOW_BLEND != 0 and (blend_effect == BLEND_BRIGHTEN or blend_effect == BLEND_DARKEN);
}

fn enable_background(index: usize, active: bool) void {
    const was_active = backgrounds[index].enabled;

    if (!active) {
        if (next_y == 0 or (was_active > 0 and was_active < ENABLED_MAX)) {
            backgrounds[index].enabled = 0;
        } else if (was_active == ENABLED_MAX) {
            backgrounds[index].enabled = -2;
        }
    } else if (was_active == 0) {
        if (next_y == 0) {
            backgrounds[index].enabled = ENABLED_MAX;
        } else if (dispcnt & 7 > 2) {
            backgrounds[index].enabled = 2;
        } else {
            backgrounds[index].enabled = 1;
        }
    } else if (was_active < 0) {
        backgrounds[index].enabled = ENABLED_MAX;
    }
}

fn update_dispcnt() void {
    for (0..4) |index| {
        enable_background(index, dispcnt & (@as(u32, 0x100) << @intCast(index)) != 0);
    }
}

fn write_background_control(background: *Background, value: u32) void {
    background.priority = value & 3;
    background.char_base = ((value >> 2) & 3) << 14;
    background.mosaic = value & 0x40 != 0;
    background.multipalette = value & 0x80 != 0;
    background.screen_base = ((value >> 8) & 0x1F) << 11;
    background.overflow = value & 0x2000 != 0;
    background.size = (value >> 14) & 3;

    update_flags(background);
}

fn sign_extend_28(value: u32) i32 {
    return @as(i32, @bitCast(value << 4)) >> 4;
}

fn write_reference(background: *Background, is_y: bool, high: bool, value: u32) void {
    var reference: u32 = @bitCast(background.refx);
    if (is_y) {
        reference = @bitCast(background.refy);
    }

    if (high) {
        reference = (reference & 0x0000FFFF) | (value << 16);
    } else {
        reference = (reference & 0xFFFF0000) | value;
    }

    var signed = @as(i32, @bitCast(reference));
    if (high) {
        signed = sign_extend_28(reference);
    }

    if (is_y) {
        background.refy = signed;
        background.sy = signed;
    } else {
        background.refx = signed;
        background.sx = signed;
    }
}

fn write_blend_control(value: u32) void {
    const old_effect = blend_effect;

    for (0..4) |index| {
        backgrounds[index].target1 = value & (@as(u32, 1) << @intCast(index)) != 0;
        backgrounds[index].target2 = value & (@as(u32, 0x100) << @intCast(index)) != 0;
    }

    blend_effect = (value >> 6) & 3;
    target1_obj = value & 0x10 != 0;
    target1_backdrop = value & 0x20 != 0;
    target2_obj = value & 0x1000 != 0;
    target2_backdrop = value & 0x2000 != 0;

    if (old_effect != blend_effect) {
        blend_dirty = true;
    }
}

fn write_window_horizontal(window: *WindowN, value: u32) void {
    window.h_end = value & 0xFF;
    window.h_start = (value >> 8) & 0xFF;

    if (window.h_start > 240 and window.h_start > window.h_end) {
        window.h_start = 0;
    }
    if (window.h_end > 240) {
        window.h_end = 240;
        if (window.h_start > 240) {
            window.h_start = 240;
        }
    }
}

fn to_signed_16(value: u32) i32 {
    return @as(i16, @bitCast(@as(u16, @truncate(value))));
}

pub fn write_register(address: u32, input: u32) u32 {
    var value = input & 0xFFFF;

    if (address >> 1 >= registers.len) {
        invalidate();
    } else if (registers[address >> 1] != value) {
        registers[address >> 1] = value;
        invalidate();
    }

    switch (address) {
        0x000 => {
            value = value & 0xFFF7;
            dispcnt = value;
            update_dispcnt();
        },
        0x002 => stereo = value & 1 != 0,
        0x008, 0x00A => {
            value = value & 0xDFFF;
            write_background_control(&backgrounds[(address - 0x008) >> 1], value);
        },
        0x00C, 0x00E => write_background_control(&backgrounds[(address - 0x008) >> 1], value),
        0x010, 0x014, 0x018, 0x01C => {
            value = value & 0x01FF;
            backgrounds[(address - 0x010) >> 2].x = value;
        },
        0x012, 0x016, 0x01A, 0x01E => {
            value = value & 0x01FF;
            backgrounds[(address - 0x012) >> 2].y = value;
        },
        0x020 => backgrounds[2].dx = to_signed_16(value),
        0x022 => backgrounds[2].dmx = to_signed_16(value),
        0x024 => backgrounds[2].dy = to_signed_16(value),
        0x026 => backgrounds[2].dmy = to_signed_16(value),
        0x028 => write_reference(&backgrounds[2], false, false, value),
        0x02A => write_reference(&backgrounds[2], false, true, value),
        0x02C => write_reference(&backgrounds[2], true, false, value),
        0x02E => write_reference(&backgrounds[2], true, true, value),
        0x030 => backgrounds[3].dx = to_signed_16(value),
        0x032 => backgrounds[3].dmx = to_signed_16(value),
        0x034 => backgrounds[3].dy = to_signed_16(value),
        0x036 => backgrounds[3].dmy = to_signed_16(value),
        0x038 => write_reference(&backgrounds[3], false, false, value),
        0x03A => write_reference(&backgrounds[3], false, true, value),
        0x03C => write_reference(&backgrounds[3], true, false, value),
        0x03E => write_reference(&backgrounds[3], true, true, value),
        0x050 => {
            write_blend_control(value);
            value = value & 0x3FFF;
        },
        0x052 => {
            blda = value & 0x1F;
            if (blda > 0x10) {
                blda = 0x10;
            }
            bldb = (value >> 8) & 0x1F;
            if (bldb > 0x10) {
                bldb = 0x10;
            }
            value = value & 0x1F1F;
        },
        0x054 => {
            value = value & 0x1F;
            if (value > 0x10) {
                value = 0x10;
            }
            if (bldy != value) {
                bldy = value;
                blend_dirty = true;
            }
        },
        0x040 => write_window_horizontal(&window_n[0], value),
        0x042 => write_window_horizontal(&window_n[1], value),
        0x044 => {
            window_n[0].v_end = value & 0xFF;
            window_n[0].v_start = (value >> 8) & 0xFF;
        },
        0x046 => {
            window_n[1].v_end = value & 0xFF;
            window_n[1].v_start = (value >> 8) & 0xFF;
        },
        0x048 => {
            value = value & 0x3F3F;
            window_n[0].control.value = value & 0xFF;
            window_n[1].control.value = value >> 8;
        },
        0x04A => {
            value = value & 0x3F3F;
            winout.value = value & 0xFF;
            objwin.value = value >> 8;
        },
        0x04C => mosaic = value,
        else => {},
    }

    return value;
}

fn break_window(window: *const WindowN) void {
    if (window.h_end > 240 or window.h_end < window.h_start) {
        var first = window.*;
        var second = window.*;
        first.h_start = 0;
        second.h_end = 240;
        break_window_inner(&first);
        break_window_inner(&second);
    } else {
        break_window_inner(window);
    }
}

fn shift_windows_right(from: usize) void {
    var next = window_count;
    window_count = window_count + 1;

    for (0..WINDOWS_MAXIMUM) |_| {
        if (next <= from) {
            break;
        }
        windows[next] = windows[next - 1];
        next = next - 1;
    }
}

fn break_window_inner(window: *const WindowN) void {
    if (window.h_end == 0) {
        return;
    }

    var start_x: u32 = 0;
    var active: usize = 0;

    for (0..WINDOWS_MAXIMUM) |_| {
        if (active >= window_count) {
            break;
        }

        if (window.h_start < windows[active].end_x) {
            const old = windows[active];

            if (window.h_start > start_x) {
                if (window_count + 1 >= WINDOWS_MAXIMUM) {
                    return;
                }
                shift_windows_right(active);
                windows[active].end_x = window.h_start;
                active = active + 1;
            }

            windows[active].control = window.control;
            windows[active].end_x = window.h_end;

            if (window.h_end >= old.end_x) {
                active = active + 1;
                for (0..WINDOWS_MAXIMUM) |_| {
                    if (!(window_count > active + 1 and window.h_end >= windows[active].end_x)) {
                        break;
                    }
                    windows[active] = windows[active + 1];
                    window_count = window_count - 1;
                    active = active + 1;
                }
            } else {
                if (window_count + 1 >= WINDOWS_MAXIMUM) {
                    return;
                }
                active = active + 1;
                shift_windows_right(active);
                windows[active] = old;
            }
            return;
        }

        start_x = windows[active].end_x;
        active = active + 1;
    }
}

fn prepare_window() void {
    if (dispcnt & 0x8000 != 0) {
        for (0..4) |index| {
            const bit = WINDOW_BG0 << @intCast(index);
            backgrounds[index].objwin_force_enable = objwin.value & bit != 0 and current_window.value & bit != 0;
            backgrounds[index].objwin_only = objwin.value & bit == 0;
        }
    }

    const mode = dispcnt & 7;

    if (mode == 1) {
        update_enabled_flags(0);
        update_enabled_flags(1);
        update_enabled_flags(2);
        return;
    }
    if (mode == 0) {
        update_enabled_flags(0);
        update_enabled_flags(1);
    }
    if (mode == 0 or mode == 2) {
        update_enabled_flags(3);
    }
    if (mode == 0 or mode == 2 or mode == 3 or mode == 4 or mode == 5) {
        update_enabled_flags(2);
    }
}

fn update_enabled_flags(index: usize) void {
    if (backgrounds[index].enabled == ENABLED_MAX) {
        update_flags(&backgrounds[index]);
    }
}

fn step_window(y: u32) void {
    for (0..2) |index| {
        if (y == window_n[index].v_start) {
            window_n[index].on = true;
        }
        if (y == window_n[index].v_end) {
            window_n[index].on = false;
        }
    }
}

fn get_backdrop(control: WindowControl) u32 {
    if (!target1_backdrop or blend_effect == BLEND_NONE or blend_effect == BLEND_ALPHA or control.value & WINDOW_BLEND == 0) {
        return normal_palette[0];
    }

    return variant_palette[0];
}

fn preprocess_buffer() void {
    @memset(&sprite_layer, FLAG_UNWRITTEN);

    windows[0].end_x = 240;
    window_count = 1;

    if (dispcnt & 0xE000 != 0) {
        windows[0].control = winout;
        if (dispcnt & 0x4000 != 0 and window_n[1].on) {
            break_window(&window_n[1]);
        }
        if (dispcnt & 0x2000 != 0 and window_n[0].on) {
            break_window(&window_n[0]);
        }
    } else {
        windows[0].control.value = 0xFF;
    }

    update_dispcnt();

    if (blend_dirty) {
        update_palettes();
        blend_dirty = false;
    }
    force_target1 = false;

    var x: usize = 0;
    for (0..window_count) |index| {
        const backdrop = FLAG_UNWRITTEN | FLAG_PRIORITY | FLAG_IS_BACKGROUND | get_backdrop(windows[index].control);
        const end: usize = windows[index].end_x;
        for (0..240) |_| {
            if (x >= end) {
                break;
            }
            row[x] = backdrop;
            x = x + 1;
        }
    }
}

fn postprocess_buffer() void {
    var any_target1 = force_target1;
    for (backgrounds) |background| {
        if (background.target1) {
            any_target1 = true;
        }
    }

    if (any_target1 and target2_backdrop) {
        var x: usize = 0;
        for (0..window_count) |index| {
            const backdrop = get_backdrop(windows[index].control);
            const end: usize = windows[index].end_x;
            for (0..240) |_| {
                if (x >= end) {
                    break;
                }
                if (row[x] & FLAG_TARGET_1 != 0) {
                    row[x] = mix(bldb, backdrop, blda, row[x]);
                }
                x = x + 1;
            }
        }
    }

    if (force_target1 and (blend_effect == BLEND_DARKEN or blend_effect == BLEND_BRIGHTEN)) {
        var x: usize = 0;
        for (0..window_count) |index| {
            const end: usize = windows[index].end_x;
            var mask = FLAG_REBLEND | FLAG_IS_BACKGROUND;
            var match = FLAG_REBLEND;
            const object_blend = objwin.value & WINDOW_BLEND != 0;
            const window_blend = windows[index].control.value & WINDOW_BLEND != 0;

            if (dispcnt & 0x8000 != 0 and object_blend != window_blend) {
                mask = mask | FLAG_OBJWIN;
                if (object_blend) {
                    match = match | FLAG_OBJWIN;
                }
            } else if (!window_blend) {
                x = end;
                continue;
            }

            for (0..240) |_| {
                if (x >= end) {
                    break;
                }
                if (row[x] & mask == match) {
                    if (blend_effect == BLEND_DARKEN) {
                        row[x] = darken(row[x], bldy);
                    } else {
                        row[x] = brighten(row[x], bldy);
                    }
                }
                x = x + 1;
            }
        }
    }
}

fn clean_oam() void {
    oam_maximum = 0;

    for (0..128) |index| {
        const base: u32 = @intCast(index * 8);
        const a = memory.read_16(&video.oam, base);
        const b = memory.read_16(&video.oam, base + 2);
        const c = memory.read_16(&video.oam, base + 4);

        const transformed = a & 0x100 != 0;
        if (!transformed and a & 0x200 != 0) {
            continue;
        }

        const shape = (a >> 14) & 3;
        const size = (b >> 14) & 3;
        var width = object_sizes[shape * 4 + size][0];
        var height = object_sizes[shape * 4 + size][1];
        const x = sign_extend_9(b & 0x1FF);
        var cycles: i32 = 0;

        if (transformed) {
            const double: u5 = @intCast((a >> 9) & 1);
            height = height << double;
            width = width << double;
            cycles = 8 + width * 2;
            if (x < 0) {
                cycles = cycles + x;
            }
        } else {
            cycles = width - 2;
            if (x < 0) {
                if (x + width < 0) {
                    continue;
                }
                cycles = cycles + (x >> 1);
            }
        }

        const object_y: i32 = @intCast(a & 0xFF);
        if (object_y >= HEIGHT and object_y + height < @as(i32, @intCast(video.VERTICAL_TOTAL_PIXELS))) {
            continue;
        }
        const object_x: i32 = @intCast(b & 0x1FF);
        if (object_x >= WIDTH and object_x + width < 512) {
            continue;
        }

        var y = object_y;
        if (y + height > 256) {
            y = y - 256;
        }

        sprites[oam_maximum] = .{
            .a = a,
            .b = b,
            .c = c,
            .y = y,
            .end_y = y + height,
            .cycles = cycles,
            .index = @intCast(index),
        };
        oam_maximum = oam_maximum + 1;
    }
}

fn sign_extend_9(value: u32) i32 {
    return @as(i32, @bitCast(value << 23)) >> 23;
}

fn preprocess_sprite_layer(y: i32) u32 {
    var layers: u32 = 0;

    if (dispcnt & 0x1000 == 0) {
        return 0;
    }

    if (oam_dirty) {
        clean_oam();
        oam_dirty = false;
    }

    const mosaic_v: i32 = @intCast(((mosaic >> 12) & 0xF) + 1);
    const mosaic_y = y - @rem(y, mosaic_v);
    var last_index: i32 = 0;

    for (0..oam_maximum) |index| {
        const sprite = &sprites[index];
        var local_y = y;

        span_end = 0;
        sprite_cycles_remaining = sprite_cycles_remaining - 2 * (sprite.index - last_index);
        last_index = sprite.index;

        if (sprite_cycles_remaining <= 0) {
            break;
        }
        if (y < sprite.y or y >= sprite.end_y) {
            continue;
        }

        if (sprite.a & 0x1000 != 0 and mosaic_v > 1) {
            local_y = mosaic_y;
            if (local_y < sprite.y and sprite.y < HEIGHT) {
                local_y = sprite.y;
            }
            if (local_y >= (sprite.end_y & 0xFF)) {
                local_y = sprite.end_y - 1;
            }
        }

        for (0..window_count) |window| {
            current_window = windows[window].control;
            span_start = span_end;
            span_end = @intCast(windows[window].end_x);

            if (current_window.value & WINDOW_OBJ == 0 and dispcnt & 0x8000 == 0) {
                continue;
            }

            const drawn = preprocess_sprite(sprite, local_y);
            layers = layers | (drawn << @intCast((sprite.c >> 10) & 3));
        }

        sprite_cycles_remaining = sprite_cycles_remaining - sprite.cycles;
    }

    return layers;
}

const SpriteDraw = struct {
    flags: u32,
    palette: []const u32,
    objwin_palette: []const u32,
    char_base: u32,
    mask_low: u32,
    mask_high: u32,
    stride: u32,
    color_256: bool,
    mode: SpriteMode,
};

const SpriteMode = enum { normal, normal_objwin, objwin };

fn sprite_pixel(draw: *const SpriteDraw, out_x: i32, local_x: i32, local_y: i32) void {
    const x: u32 = @bitCast(local_x);
    const y: u32 = @bitCast(local_y);

    var x_base: u32 = 0;
    var y_base: u32 = 0;
    var tile_data: u32 = 0;

    if (draw.color_256) {
        x_base = (x & ~@as(u32, 7)) *% 8 +% (x & 6);
        y_base = (y & ~@as(u32, 7)) *% draw.stride +% (y & 7) * 8 +% draw.mask_high;
    } else {
        x_base = (x & ~@as(u32, 7)) *% 4 +% ((x >> 1) & 2);
        y_base = (y & ~@as(u32, 7)) *% draw.stride +% (y & 7) * 4 +% draw.mask_high;
    }

    const offset = (y_base +% ((x_base +% draw.char_base) & draw.mask_low)) & 0x7FFE;
    tile_data = read_vram_16(BASE_TILE + offset);

    if (draw.color_256) {
        tile_data = (tile_data >> @intCast((x & 1) << 3)) & 0xFF;
    } else {
        tile_data = (tile_data >> @intCast((x & 3) << 2)) & 0xF;
    }

    const position: usize = @intCast(out_x);
    const keep = FLAG_ORDER_MASK | FLAG_REBLEND | FLAG_TARGET_1;

    if (draw.mode == .objwin) {
        if (tile_data != 0) {
            row[position] = row[position] | FLAG_OBJWIN;
        } else {
            const current = sprite_layer[position];
            if (current != FLAG_UNWRITTEN and current & FLAG_ORDER_MASK > draw.flags) {
                sprite_layer[position] = (current & ~keep) | (draw.flags & keep);
            }
        }
        return;
    }

    const current = sprite_layer[position];
    if (current & FLAG_ORDER_MASK <= draw.flags) {
        return;
    }

    if (tile_data != 0) {
        var color = draw.palette[tile_data];
        if (draw.mode == .normal_objwin and row[position] & FLAG_OBJWIN != 0) {
            color = draw.objwin_palette[tile_data];
        }
        sprite_layer[position] = color | draw.flags;
    } else if (current != FLAG_UNWRITTEN) {
        sprite_layer[position] = (current & ~keep) | (draw.flags & keep);
    }
}

fn read_matrix(index: u32, field: u32) i32 {
    return to_signed_16(memory.read_16(&video.oam, index * 32 + 6 + field * 8));
}

fn preprocess_sprite(sprite: *const Sprite, y: i32) u32 {
    const shape = (sprite.a >> 14) & 3;
    const size = (sprite.b >> 14) & 3;
    const width = object_sizes[shape * 4 + size][0];
    const height = object_sizes[shape * 4 + size][1];
    const left = span_start;
    const right = span_end;
    const object_mode = (sprite.a >> 10) & 3;
    const color_256 = sprite.a & 0x2000 != 0;
    const character_mapping = dispcnt & 0x40 != 0;

    var flags = ((sprite.c >> 10) & 3) << OFFSET_PRIORITY;
    if ((current_window.value & WINDOW_BLEND != 0 and target1_obj and blend_effect == BLEND_ALPHA) or object_mode == OBJ_MODE_SEMITRANSPARENT) {
        flags = flags | FLAG_TARGET_1;
    }
    if (object_mode == OBJ_MODE_OBJWIN) {
        flags = flags | FLAG_OBJWIN;
    }
    if (flags & FLAG_OBJWIN != 0 and current_window.priority < objwin.priority) {
        return 0;
    }

    const x = sign_extend_9(sprite.b & 0x1FF);
    const tile = sprite.c & 0x3FF;

    var alignment: u32 = 0;
    if (color_256 and !character_mapping) {
        alignment = 1;
    }
    const char_base = (tile & ~alignment) * 0x20;

    var mask_low: u32 = 0x3FE;
    var mask_high: u32 = char_base & 0x7C00;
    if (character_mapping) {
        mask_low = 0x7FFE;
        mask_high = 0;
    }

    if (dispcnt & 7 >= 3 and tile < 512) {
        return 0;
    }

    const objwin_path = dispcnt & 0x8000 != 0 and (objwin.value & WINDOW_BLEND != 0) != (current_window.value & WINDOW_BLEND != 0);
    var variant = target1_obj and current_window.value & WINDOW_BLEND != 0 and (blend_effect == BLEND_BRIGHTEN or blend_effect == BLEND_DARKEN);

    if (object_mode == OBJ_MODE_SEMITRANSPARENT or (target1_obj and blend_effect == BLEND_ALPHA) or objwin_path) {
        var target2 = target2_backdrop;
        for (backgrounds) |background| {
            if (background.target2 and background.enabled != 0) {
                target2 = true;
            }
        }

        if (target2) {
            force_target1 = true;
            flags = flags | FLAG_REBLEND;
            variant = false;
        } else {
            flags = flags & ~FLAG_TARGET_1;
        }
    }

    var palette: []const u32 = normal_palette[0x100..];
    var objwin_palette: []const u32 = palette;

    if (variant) {
        palette = variant_palette[0x100..];
        if (objwin.value & WINDOW_BLEND != 0) {
            objwin_palette = palette;
        }
    }

    if (!color_256) {
        const palette_offset = ((sprite.c >> 12) & 0xF) << 4;
        palette = palette[palette_offset..];
        objwin_palette = objwin_palette[palette_offset..];
    }

    var in_y = y - @as(i32, @intCast(sprite.a & 0xFF));

    var stride: u32 = 0x80;
    if (character_mapping) {
        stride = @intCast(width);
        if (!color_256) {
            stride = stride >> 1;
        }
    }

    var mode: SpriteMode = .normal;
    if (flags & FLAG_OBJWIN != 0) {
        mode = .objwin;
    } else if (objwin_path) {
        mode = .normal_objwin;
    }

    const draw: SpriteDraw = .{
        .flags = flags,
        .palette = palette,
        .objwin_palette = objwin_palette,
        .char_base = char_base,
        .mask_low = mask_low,
        .mask_high = mask_high,
        .stride = stride,
        .color_256 = color_256,
        .mode = mode,
    };

    var mosaic_h: i32 = 1;
    if (sprite.a & 0x1000 != 0) {
        mosaic_h = @intCast(((mosaic >> 8) & 0xF) + 1);
    }

    if (sprite.a & 0x100 != 0) {
        return draw_transformed_sprite(&draw, sprite, x, in_y, width, height, mosaic_h, left, right);
    }

    var out_x = x;
    if (out_x < left) {
        out_x = left;
    }

    var condition = x + width;
    if (sprite.a & 0x1000 != 0 and @rem(condition, mosaic_h) != 0) {
        condition = condition + mosaic_h - @rem(condition, mosaic_h);
    }
    if (@as(i32, @intCast(sprite.a & 0xFF)) + height - 256 >= 0) {
        in_y = in_y + 256;
    }
    if (sprite.b & 0x2000 != 0) {
        in_y = height - in_y - 1;
    }
    if (right < condition) {
        condition = right;
    }

    var in_x = out_x - x;
    var x_offset: i32 = 1;
    if (sprite.b & 0x1000 != 0) {
        in_x = width - in_x - 1;
        x_offset = -1;
    }

    for (0..512) |_| {
        if (out_x >= condition) {
            break;
        }

        var local_x = in_x;
        if (mosaic_h > 1 and mode != .objwin) {
            local_x = in_x - x_offset * @rem(out_x, mosaic_h);
            if (local_x < 0) {
                local_x = 0;
            } else if (local_x > width - 1) {
                local_x = width - 1;
            }
        }

        sprite_pixel(&draw, out_x, local_x, in_y);

        out_x = out_x + 1;
        in_x = in_x + x_offset;
    }

    return 1;
}

fn draw_transformed_sprite(draw: *const SpriteDraw, sprite: *const Sprite, x: i32, input_y: i32, width: i32, height: i32, mosaic_h: i32, left: i32, right: i32) u32 {
    const double: u5 = @intCast((sprite.a >> 9) & 1);
    const total_width = width << double;
    const total_height = height << double;
    const matrix_index = (sprite.b >> 9) & 0x1F;

    const a = read_matrix(matrix_index, 0);
    const b = read_matrix(matrix_index, 1);
    const c = read_matrix(matrix_index, 2);
    const d = read_matrix(matrix_index, 3);

    var in_y = input_y;
    if (in_y < 0) {
        in_y = in_y + 256;
    }

    var out_x = x;
    if (out_x < left) {
        out_x = left;
    }

    var condition = x + total_width;
    var in_x = out_x - x;
    if (right < condition) {
        condition = right;
    }

    if (mosaic_h > 1 and condition != right and @rem(condition, mosaic_h) != 0) {
        condition = condition + mosaic_h - @rem(condition, mosaic_h);
    }

    var x_accumulator = a *% (in_x - 1 - (total_width >> 1)) +% b *% (in_y - (total_height >> 1)) +% (width << 7);
    var y_accumulator = c *% (in_x - 1 - (total_width >> 1)) +% d *% (in_y - (total_height >> 1)) +% (height << 7);

    if (a != 0) {
        var skip: i32 = 0;
        if ((x_accumulator >> 8) < 0) {
            skip = @divTrunc(-%x_accumulator -% 1, a);
        } else if ((x_accumulator >> 8) >= width) {
            skip = @divTrunc((width << 8) -% x_accumulator, a);
        }
        x_accumulator = x_accumulator +% a *% skip;
        y_accumulator = y_accumulator +% c *% skip;
        out_x = out_x + skip;
        in_x = in_x + skip;
    }

    if (c != 0) {
        var skip: i32 = 0;
        if ((y_accumulator >> 8) < 0) {
            skip = @divTrunc(-%y_accumulator -% 1, c);
        } else if ((y_accumulator >> 8) >= height) {
            skip = @divTrunc((height << 8) -% y_accumulator, c);
        }
        x_accumulator = x_accumulator +% a *% skip;
        y_accumulator = y_accumulator +% c *% skip;
        out_x = out_x + skip;
        in_x = in_x + skip;
    }

    if (out_x < left or out_x >= condition) {
        return 0;
    }

    const width_mask: i32 = ~(width - 1);
    const height_mask: i32 = ~(height - 1);
    const mosaic_path = mosaic_h > 1 and draw.mode != .objwin;

    var local_x = x_accumulator >> 8;
    var local_y = y_accumulator >> 8;

    for (0..512) |_| {
        if (out_x >= condition) {
            break;
        }

        x_accumulator = x_accumulator +% a;
        y_accumulator = y_accumulator +% c;

        if (!mosaic_path or @rem(out_x, mosaic_h) == 0) {
            local_x = x_accumulator >> 8;
            local_y = y_accumulator >> 8;
        }

        if (local_x & width_mask != 0 or local_y & height_mask != 0) {
            if (!mosaic_path) {
                break;
            }
        } else {
            sprite_pixel(draw, out_x, local_x, local_y);
        }

        out_x = out_x + 1;
        in_x = in_x + 1;
    }

    return 1;
}

fn postprocess_sprite(priority: u32) void {
    const flags = if (target2_obj) FLAG_TARGET_2 else 0;
    const objwin_path = dispcnt & 0x8000 != 0;

    var mode: u32 = 0;
    if (objwin_path) {
        const objwin_disable = objwin.value & WINDOW_OBJ == 0;
        const objwin_only = !objwin_disable and current_window.value & WINDOW_OBJ == 0;

        if (objwin_disable and current_window.value & WINDOW_OBJ == 0) {
            return;
        }

        mode = 3;
        if (objwin_disable) {
            mode = 1;
        } else if (objwin_only) {
            mode = 2;
        }
    } else if (current_window.value & WINDOW_OBJ == 0) {
        return;
    }

    var x = span_start;
    for (0..240) |_| {
        if (x >= span_end) {
            break;
        }

        const position: usize = @intCast(x);
        x = x + 1;

        const color = sprite_layer[position] & ~FLAG_OBJWIN;
        const current = row[position];

        if (color & FLAG_UNWRITTEN == FLAG_UNWRITTEN or (color & FLAG_PRIORITY) >> OFFSET_PRIORITY != priority) {
            continue;
        }

        if (mode == 0) {
            composite_blend_no_objwin(&row[position], color | flags, current);
        } else if (mode == 1) {
            if (current & FLAG_OBJWIN == 0) {
                composite_blend_objwin(&row[position], color | flags, current);
            }
        } else if (mode == 2) {
            if (current & FLAG_OBJWIN != 0) {
                composite_blend_objwin(&row[position], color | flags, current);
            }
        } else {
            composite_blend_objwin(&row[position], color | flags, current);
        }
    }
}

fn test_layer(index: usize, priority: u32) bool {
    const bit = WINDOW_BG0 << @intCast(index);

    if (backgrounds[index].enabled != ENABLED_MAX or backgrounds[index].priority != priority) {
        return false;
    }

    return current_window.value & bit != 0 or (dispcnt & 0x8000 != 0 and objwin.value & bit != 0);
}

// Also records the state of the line, so call it once per line, before drawing.
fn unchanged(line: u32) bool {
    var state: LineState = .{
        .changes = changes,
        .reference = .{ backgrounds[2].sx, backgrounds[2].sy, backgrounds[3].sx, backgrounds[3].sy },
        .windows = .{ window_n[0].on, window_n[1].on },
    };
    for (backgrounds) |background| {
        if (background.enabled != 0 and background.enabled < ENABLED_MAX) {
            state.changes = 0;
        }
    }
    const same = state.changes != 0 and std.meta.eql(state, lines[line]);
    lines[line] = state;
    return same;
}

fn advance_line() void {
    if (dispcnt & 7 != 0) {
        for (2..4) |index| {
            if (backgrounds[index].enabled == ENABLED_MAX) {
                backgrounds[index].sx = backgrounds[index].sx +% backgrounds[index].dmx;
                backgrounds[index].sy = backgrounds[index].sy +% backgrounds[index].dmy;
            }
        }
    }

    for (0..4) |index| {
        if (backgrounds[index].enabled != 0 and backgrounds[index].enabled < ENABLED_MAX) {
            backgrounds[index].enabled = backgrounds[index].enabled + 1;
        }
    }
}

pub fn draw_scanline(line: u32) void {
    const y: i32 = @intCast(line);

    if (y == HEIGHT - 1) {
        next_y = 0;
    } else {
        next_y = y + 1;
    }

    step_window(line);

    if (unchanged(line)) {
        advance_line();
        return;
    }

    const output_row = output[line * 240 .. line * 240 + 240];

    if (dispcnt & 0x80 != 0) {
        @memset(output_row, COLOR_WHITE);
        lines[line].changes = 0;
        return;
    }

    preprocess_buffer();

    sprite_cycles_remaining = OBJ_LENGTH;
    if (dispcnt & 0x20 != 0) {
        sprite_cycles_remaining = OBJ_HBLANK_FREE_LENGTH;
    }

    const sprite_layers = preprocess_sprite_layer(y);
    const mode = dispcnt & 7;

    span_end = 0;
    for (0..window_count) |window| {
        span_start = span_end;
        span_end = @intCast(windows[window].end_x);
        current_window = windows[window].control;
        prepare_window();

        for (0..4) |priority_index| {
            const priority: u32 = @intCast(priority_index);

            if (sprite_layers & (@as(u32, 1) << @intCast(priority)) != 0) {
                postprocess_sprite(priority);
            }
            if (test_layer(0, priority) and mode < 2) {
                draw_mode_0(&backgrounds[0], y);
            }
            if (test_layer(1, priority) and mode < 2) {
                draw_mode_0(&backgrounds[1], y);
            }
            if (test_layer(2, priority)) {
                switch (mode) {
                    0 => draw_mode_0(&backgrounds[2], y),
                    1, 2 => draw_mode_2(&backgrounds[2], y),
                    3 => draw_direct_bitmap(&backgrounds[2], y, WIDTH, HEIGHT, WIDTH * 2, 0),
                    4 => draw_mode_4(&backgrounds[2], y),
                    5 => draw_direct_bitmap(&backgrounds[2], y, 160, 128, 320, get_frame_offset()),
                    else => {},
                }
            }
            if (test_layer(3, priority)) {
                switch (mode) {
                    0 => draw_mode_0(&backgrounds[3], y),
                    2 => draw_mode_2(&backgrounds[3], y),
                    else => {},
                }
            }
        }
    }

    postprocess_buffer();
    advance_line();

    if (stereo) {
        const red_blue: u32 = 0x00FF00FF;
        const green: u32 = 0x0000FF00;
        var x: usize = 0;
        for (0..60) |_| {
            output_row[x] = (row[x] & red_blue) | (row[x + 1] & green);
            output_row[x + 1] = (row[x + 1] & red_blue) | (row[x] & green);
            output_row[x + 2] = (row[x + 2] & red_blue) | (row[x + 3] & green);
            output_row[x + 3] = (row[x + 3] & red_blue) | (row[x + 2] & green);
            x = x + 4;
        }
    } else {
        for (0..240) |x| {
            output_row[x] = row[x] & 0x00FFFFFF;
        }
    }
}

pub fn finish_frame() void {
    next_y = 0;

    for (2..4) |index| {
        backgrounds[index].sx = backgrounds[index].refx;
        backgrounds[index].sy = backgrounds[index].refy;
    }

    for (0..4) |index| {
        if (backgrounds[index].enabled > 0) {
            backgrounds[index].enabled = ENABLED_MAX;
        }
    }

    for (0..2) |index| {
        const window = &window_n[index];
        if (window.v_end >= video.VERTICAL_PIXELS and window.v_end < video.VERTICAL_TOTAL_PIXELS) {
            window.on = false;
        }
        if (window.v_start >= video.VERTICAL_PIXELS and window.v_start < video.VERTICAL_TOTAL_PIXELS and window.v_start > window.v_end) {
            window.on = true;
        }
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &output,
        &dispcnt,
        &row,
        &sprite_layer,
        &sprite_cycles_remaining,
        &target1_obj,
        &target1_backdrop,
        &target2_obj,
        &target2_backdrop,
        &blend_dirty,
        &blend_effect,
        &normal_palette,
        &variant_palette,
        &blda,
        &bldb,
        &bldy,
        &mosaic,
        &stereo,
        &window_n,
        &winout,
        &objwin,
        &current_window,
        &window_count,
        &windows,
        &backgrounds,
        &force_target1,
        &oam_dirty,
        &oam_maximum,
        &sprites,
        &next_y,
        &span_start,
        &span_end,
    });
}

pub fn invalidate_all() void {
    invalidate();
    registers = @splat(0xFFFFFFFF);
}
