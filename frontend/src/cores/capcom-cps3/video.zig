const std = @import("std");
const state = @import("state.zig");

pub const MAX_WIDTH: usize = 496;
pub const HEIGHT: usize = 224;

pub var pixels: [MAX_WIDTH * HEIGHT]u32 = @splat(0);
pub var width: usize = 384;

const SCREEN_STRIDE: usize = 1024;
const SCREEN_ROWS: usize = 480;
const SCREEN_BASE: usize = SCREEN_STRIDE * 16 + 16;
var screen: [SCREEN_STRIDE * SCREEN_ROWS]u32 = @splat(0);

var gfx_max_x: i32 = 383;
var gfx_max_y: i32 = 223;

fn screen_index(row: i32, column: i32) usize {
    const base: i64 = @intCast(SCREEN_BASE);
    return @intCast(base + @as(i64, row) * @as(i64, SCREEN_STRIDE) + @as(i64, column));
}

fn draw_tile_line(code: u32, palette: u32, flip_x: bool, flip_y: bool, x: i32, y: i32, line: i32) void {
    const row: u32 = if (flip_y) @intCast(15 - (line - y)) else @intCast(line - y);
    const base: usize = @as(usize, code) * 256 + row * 16;
    for (0..16) |pixel| {
        const group: usize = pixel / 4;
        const lane: usize = 3 - (pixel % 4);
        const word_index = (base + group * 4) / 4;
        if (word_index >= state.ram_cram.len) {
            return;
        }
        const value = (state.ram_cram[word_index] >> @intCast(lane * 8)) & 0xFF;
        if (value == 0) {
            continue;
        }
        const target: i32 = if (flip_x) x + @as(i32, @intCast(15 - pixel)) else x + @as(i32, @intCast(pixel));
        screen[screen_index(line, target)] = value | palette;
    }
}

fn draw_zoom(code: u32, palette: u32, flip_x: bool, flip_y: bool, start_x: i32, start_y: i32, scale_x: u32, scale_y: u32, alpha: u32, blend: bool) void {
    if (scale_x == 0 or scale_y == 0) {
        return;
    }
    const base: usize = @as(usize, code) * 256;
    const screen_height: i32 = @intCast((scale_y * 16 + 0x8000) >> 16);
    const screen_width: i32 = @intCast((scale_x * 16 + 0x8000) >> 16);
    if (screen_width == 0 or screen_height == 0) {
        return;
    }
    var dx: i32 = @divTrunc(16 << 16, screen_width);
    var dy: i32 = @divTrunc(16 << 16, screen_height);
    var sx = start_x;
    var sy = start_y;
    var ex = sx + screen_width;
    var ey = sy + screen_height;
    var x_index_base: i32 = 0;
    var y_index: i32 = 0;
    if (flip_x) {
        x_index_base = (screen_width - 1) * dx;
        dx = -dx;
    }
    if (flip_y) {
        y_index = (screen_height - 1) * dy;
        dy = -dy;
    }
    if (sx < 0) {
        const count = 0 - sx;
        sx = sx + count;
        x_index_base = x_index_base + count * dx;
    }
    if (sy < 0) {
        const count = 0 - sy;
        sy = sy + count;
        y_index = y_index + count * dy;
    }
    if (ex > gfx_max_x + 1) {
        ex = ex - (ex - gfx_max_x - 1);
    }
    if (ey > gfx_max_y + 1) {
        ey = ey - (ey - gfx_max_y - 1);
    }
    if (ex <= sx) {
        return;
    }
    var y = sy;
    for (0..1024) |_| {
        if (y >= ey) {
            break;
        }
        const source_row: usize = @intCast(y_index >> 16);
        var x_index = x_index_base;
        var x = sx;
        for (0..1024) |_| {
            if (x >= ex) {
                break;
            }
            const column: usize = @intCast((x_index >> 16) & 15);
            const position = base + source_row * 16 + column;
            const word_index = position / 4;
            var value: u32 = 0;
            if (word_index < state.ram_cram.len) {
                value = (state.ram_cram[word_index] >> @intCast((3 - (position & 3)) * 8)) & 0xFF;
            }
            if (value != 0) {
                const target = screen_index(y, x);
                if (!blend) {
                    screen[target] = (palette << @intCast(alpha)) | value;
                } else if (alpha == 6) {
                    screen[target] = screen[target] | ((value & 0xF) << 13);
                } else {
                    screen[target] = screen[target] | ((value & 1) << 15) | ((palette & 1) << 16);
                }
            }
            x_index = x_index + dx;
            x = x + 1;
        }
        y_index = y_index + dy;
        y = y + 1;
    }
}

fn draw_tilemap_line(draw_line: i32, regs: [4]u32) void {
    const scroll_y: i32 = @intCast((regs[0] & 0xFFFF) + 4);
    const line: i32 = (draw_line + scroll_y) & 0x3FF;
    if ((regs[1] & 0x00008000) == 0) {
        return;
    }
    const map_base: u32 = ((regs[2] & 0x007F0000) >> 16) << 10;
    const line_base: u32 = ((regs[2] & 0x7F000000) >> 24) << 10;
    const line_scroll = (regs[1] & 0x00004000) != 0;
    var scroll_x: i32 = @intCast((regs[0] & 0xFFFF0000) >> 16);
    if (line_scroll) {
        const index: usize = @intCast((line_base + @as(u32, @intCast((line + 16) & 0x3FF))) & 0x1FFFF);
        scroll_x = scroll_x + @as(i32, @intCast((state.ram_spr[index] >> 16) & 0x3FF));
    }
    if (draw_line > gfx_max_y + 4) {
        return;
    }
    const tile_line: i32 = @divTrunc(line, 16) + 1;
    const sub_line: i32 = @mod(line, 16);
    const columns: i32 = @divTrunc(gfx_max_x, 16) + 2;
    for (0..@intCast(columns)) |column| {
        const x: i32 = @intCast(column);
        const tile_row: u32 = @intCast(tile_line & 63);
        const tile_column: u32 = @intCast((x + @divTrunc(scroll_x, 16)) & 63);
        const index: usize = @intCast((map_base + tile_row * 64 + tile_column) & 0x1FFFF);
        const data = state.ram_spr[index];
        const tile_number = (data & 0xFFFE0000) >> 17;
        var color = data & 0x1FF;
        const bpp = (data & 0x200) >> 9;
        const flip_y = ((data & 0x800) >> 11) != 0;
        const flip_x = ((data & 0x1000) >> 12) != 0;
        if (bpp == 0) {
            color = color << 8;
        } else {
            color = color << 6;
        }
        draw_tile_line(tile_number, color, flip_x, flip_y, x * 16 - @mod(scroll_x, 16), draw_line - sub_line, draw_line);
    }
}

fn expand(value: u32) u32 {
    return (value << 3) | (value >> 2);
}

pub fn color_of(raw: u32) u32 {
    const red = expand(raw & 0x1F);
    const green = expand((raw >> 5) & 0x1F);
    const blue = expand((raw >> 10) & 0x1F);
    return (red << 16) | (green << 8) | blue;
}

fn draw_text_tile(code: u32, palette: u32, flip_x: bool, flip_y: bool, x: i32, y: i32) void {
    if (x > @as(i32, @intCast(width)) - 8 or y > @as(i32, @intCast(HEIGHT)) - 8) {
        return;
    }
    const lane_order = [4]usize{ 2, 0, 6, 4 };
    for (0..8) |row| {
        const source_row: usize = if (flip_y) 7 - row else row;
        const target_y: i32 = y + @as(i32, @intCast(row));
        if (target_y < 0 or target_y >= @as(i32, @intCast(HEIGHT))) {
            continue;
        }
        const base: usize = @as(usize, code) * 64 + source_row * 8;
        for (0..4) |pair| {
            const byte = state.le_byte(&state.ram_ss, (base + lane_order[pair]) & 0xFFFF);
            for (0..2) |half| {
                const nibble: u32 = if (half == 0) byte & 0xF else byte >> 4;
                if (nibble == 0) {
                    continue;
                }
                const column: usize = pair * 2 + half;
                const target_x: i32 = if (flip_x) x + @as(i32, @intCast(7 - column)) else x + @as(i32, @intCast(column));
                if (target_x < 0 or target_x >= @as(i32, @intCast(width))) {
                    continue;
                }
                const index: usize = @intCast(((palette << 4) + nibble) & 0x1FFFF);
                pixels[@as(usize, @intCast(target_y)) * width + @as(usize, @intCast(target_x))] = state.cur_pal[index];
            }
        }
    }
}

pub fn render() void {
    var zoom = state.vreg[6 * 4 + 3] & 0xFF;
    const wide_check = state.vreg[6 * 4 + 1];
    if (((wide_check & 0xFFFF0000) >> 16) == 0x0265) {
        width = 496;
    } else {
        width = 384;
    }
    if (zoom > 0x80) {
        zoom = 0x80;
    }
    const full_zoom: u32 = zoom << 10;
    gfx_max_x = @bitCast(((@as(u32, @intCast(width)) * full_zoom) >> 16) -% 1);
    gfx_max_y = @bitCast(((@as(u32, @intCast(HEIGHT)) * full_zoom) >> 16) -% 1);

    const clear_width: usize = @intCast(@max(gfx_max_x + 1, 0));
    const clear_rows: usize = @intCast(@max(gfx_max_y + 1, 0));
    for (0..clear_rows) |row| {
        const start = SCREEN_BASE + row * SCREEN_STRIDE;
        @memset(screen[start .. start + clear_width], 0);
    }

    const source = &state.spr_list;
    var entry: usize = 0;
    for (0..0x2000 / 16) |_| {
        const first = source[entry];
        if ((first & 0x80000000) != 0) {
            break;
        }
        const global_scroll: usize = @intCast((first & 0x70000000) >> 28);
        const length: i32 = @intCast((first & 0x01FF0000) >> 14);
        var start: u32 = (first & 0x00007FF0) >> 4;
        const x_position: i32 = @intCast((source[entry + 1] & 0x03FF0000) >> 16);
        const y_position: i32 = @intCast(source[entry + 1] & 0x000003FF);
        const third = source[entry + 2];
        const which_bpp = ((third & 0x40000000) >> 30) != 0;
        const which_palette = ((third & 0x20000000) >> 29) != 0;
        const global_flip_x = ((third & 0x10000000) >> 28) != 0;
        const global_flip_y = ((third & 0x08000000) >> 27) != 0;
        const global_alpha = ((third & 0x04000000) >> 26) != 0;
        const global_bpp = ((third & 0x02000000) >> 25) != 0;
        const global_palette = (third & 0x01FF0000) >> 16;
        const global_scroll_x: i32 = @intCast((state.vreg_buf[global_scroll] & 0x03FF0000) >> 16);
        const global_scroll_y: i32 = @intCast(state.vreg_buf[global_scroll] & 0x000003FF);
        start = (start * 0x100) >> 2;
        var j: i32 = 0;
        for (0..4096) |_| {
            if (j >= length) {
                break;
            }
            const base: usize = @intCast(start + @as(u32, @intCast(j)));
            j = j + 4;
            if (base + 2 >= state.spr_list.len) {
                continue;
            }
            const value1 = source[base];
            const value2 = source[base + 1];
            const value3 = source[base + 2];
            const tiles_table = [4]i32{ 8, 1, 2, 4 };
            const tile_number = (value1 & 0xFFFE0000) >> 17;
            var flip_x = ((value1 & 0x00001000) >> 12) != 0;
            var flip_y = ((value1 & 0x00000800) >> 11) != 0;
            const alpha = ((value1 & 0x00000400) >> 10) != 0;
            const bpp = ((value1 & 0x00000200) >> 9) != 0;
            const palette = value1 & 0x000001FF;
            var x_position2: i32 = @intCast((value2 & 0x03FF0000) >> 16);
            var y_position2: i32 = @intCast(value2 & 0x000003FF);
            const y_size_draw: i32 = @intCast(((value3 & 0x7F000000) >> 24) + 1);
            const x_size_draw: i32 = @intCast(((value3 & 0x007F0000) >> 16) + 1);
            var y_size: i32 = @intCast((value3 & 0x0000000C) >> 2);
            var x_size: i32 = @intCast(value3 & 0x00000003);
            if (y_size == 0) {
                continue;
            }
            if (x_size == 0) {
                const map_number: u32 = (value3 & 0x00000030) >> 4;
                const register_base: usize = 8 + @as(usize, map_number) * 4;
                const regs = [4]u32{ state.vreg[register_base], state.vreg[register_base + 1], state.vreg[register_base + 2], state.vreg[register_base + 3] };
                var yy: i32 = 0;
                for (0..256) |_| {
                    if (yy > y_size_draw) {
                        break;
                    }
                    var current_y: i32 = y_position2 + global_scroll_y - yy;
                    current_y = ~current_y;
                    current_y = current_y - 18;
                    current_y = current_y & 0x3FF;
                    if (current_y >= 0 and current_y <= gfx_max_y + 1) {
                        draw_tilemap_line(current_y, regs);
                    }
                    yy = yy + 1;
                }
            } else {
                y_size = tiles_table[@intCast(y_size)];
                x_size = tiles_table[@intCast(x_size)];
                const x_increment: i32 = @divTrunc(x_size_draw << 16, x_size);
                const y_increment: i32 = @divTrunc(y_size_draw << 16, y_size);
                var x_scale: u32 = @intCast(@divTrunc(x_increment, 16));
                var y_scale: u32 = @intCast(@divTrunc(y_increment, 16));
                if ((x_scale & 0xFFFF) != 0) {
                    x_scale = x_scale + (1 << 16) / 16;
                }
                if ((y_scale & 0xFFFF) != 0) {
                    y_scale = y_scale + (1 << 16) / 16;
                }
                x_size = x_size - 1;
                y_size = y_size - 1;
                flip_x = flip_x != global_flip_x;
                flip_y = flip_y != global_flip_y;
                if (!flip_x) {
                    x_position2 = x_position2 + @divTrunc(x_size_draw, 2);
                } else {
                    x_position2 = x_position2 - @divTrunc(x_size_draw, 2);
                }
                y_position2 = y_position2 + @divTrunc(y_size_draw, 2);
                if (!flip_x) {
                    x_position2 = x_position2 - ((((x_size + 1) * x_increment)) >> 16);
                } else {
                    x_position2 = x_position2 + ((x_size * x_increment) >> 16);
                }
                if (flip_y) {
                    y_position2 = y_position2 - ((y_size * y_increment) >> 16);
                }
                const actual_palette = if (which_palette) global_palette else palette;
                const use_bpp = if (which_bpp) global_bpp else bpp;
                const granularity: u32 = if (use_bpp) 6 else 8;
                const blend = global_alpha or alpha;
                var count: u32 = 0;
                var xx: i32 = 0;
                for (0..64) |_| {
                    if (xx > x_size) {
                        break;
                    }
                    var current_x: i32 = 0;
                    if (!flip_x) {
                        current_x = x_position + x_position2 + ((xx * x_increment) >> 16);
                    } else {
                        current_x = x_position + x_position2 - ((xx * x_increment) >> 16);
                    }
                    current_x = current_x + global_scroll_x;
                    current_x = current_x + 1;
                    current_x = current_x & 0x3FF;
                    if ((current_x & 0x200) != 0) {
                        current_x = current_x - 0x400;
                    }
                    var yy: i32 = 0;
                    for (0..64) |_| {
                        if (yy > y_size) {
                            break;
                        }
                        var current_y: i32 = 0;
                        if (flip_y) {
                            current_y = y_position + y_position2 + ((yy * y_increment) >> 16);
                        } else {
                            current_y = y_position + y_position2 - ((yy * y_increment) >> 16);
                        }
                        current_y = current_y + global_scroll_y;
                        current_y = 0x3FF - current_y;
                        current_y = current_y - 17;
                        current_y = current_y & 0x3FF;
                        if ((current_y & 0x200) != 0) {
                            current_y = current_y - 0x400;
                        }
                        draw_zoom(tile_number + count, actual_palette, flip_x, flip_y, current_x, current_y, x_scale, y_scale, granularity, blend);
                        count = count + 1;
                        yy = yy + 1;
                    }
                    xx = xx + 1;
                }
            }
        }
        entry = entry + 4;
    }

    var source_y: u32 = 0;
    for (0..HEIGHT) |render_y| {
        const row_base: usize = SCREEN_BASE + @as(usize, source_y >> 16) * SCREEN_STRIDE;
        var source_x: u32 = 0;
        for (0..width) |render_x| {
            const index = screen[row_base + (source_x >> 16)] & 0x1FFFF;
            pixels[render_y * width + render_x] = state.cur_pal[index];
            source_x = source_x +% full_zoom;
        }
        source_y = source_y +% full_zoom;
    }

    const bank: usize = if ((state.ss_bank_base & 0x01000000) != 0) 0x0000 else 0x0800;
    var previous_scroll: u32 = 0;
    for (0..HEIGHT) |line| {
        const tile_row = line / 8;
        var count: usize = tile_row * 64 + bank;
        const row_scroll: u32 = state.ram_ss[((line -% 1) & 0x1FF) + 0x4000 / 4] >> 16;
        if (row_scroll == previous_scroll and tile_row * 8 != line) {
            continue;
        }
        previous_scroll = row_scroll;
        for (0..64) |column| {
            const data = state.ram_ss[count & 0x3FFF];
            count = count + 1;
            var tile = (data >> 16) & 0x1FF;
            var palette = (data & 0x003F) >> 1;
            const flip_x = (data & 0x0080) != 0;
            const flip_y = (data & 0x0040) != 0;
            palette = palette + (state.ss_pal_base << 5);
            if (tile == 0) {
                continue;
            }
            tile = tile + 0x200;
            const effective_x: i32 = @as(i32, @intCast(column * 8)) - @as(i32, @bitCast(row_scroll));
            if (effective_x < -7 or effective_x > @as(i32, @intCast(width))) {
                continue;
            }
            draw_text_tile(tile, palette, flip_x, flip_y, effective_x, @intCast(tile_row * 8));
        }
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &pixels,
        &width,
        &gfx_max_x,
        &gfx_max_y,
    });
}
