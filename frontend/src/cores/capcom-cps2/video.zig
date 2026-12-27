const rom = @import("rom.zig");

pub const WIDTH: i32 = 384;
pub const HEIGHT: i32 = 224;
pub const MAX_RASTER: usize = 224;

const GFX_SCROLL: u32 = 0x800000;
const LAYER_CONTROL: usize = 0x66;
const PALETTE_CONTROL: usize = 0x71;
const SPRITE_COUNT: usize = 0x400;

pub var vram: *const [0x30000]u8 = undefined;
pub var palette: [0xC00]u32 = @splat(0);
pub var palette_source: [0x1800]u8 = @splat(0);
pub var save_registers: [MAX_RASTER + 1][0x100]u8 = undefined;
pub var save_four: [2][16]u8 = @splat(@splat(0));
pub var raster_line: [MAX_RASTER + 2]i32 = @splat(0);
pub var pixels: [@as(usize, @intCast(WIDTH * HEIGHT))]u32 = @splat(0);

var z_buffer: [@as(usize, @intCast(WIDTH * HEIGHT))]u16 = @splat(0);
var z_value: u32 = 1;
var max_z_value: u32 = 1;
var max_z_mask: u32 = 0;
var z_offset: u32 = 0;

const SpriteFrame = struct {
    data: [SPRITE_COUNT * 8]u8,
    count: usize,
    shift_x: i32,
    shift_y: i32,
};

var sprite_frames: [2]SpriteFrame = undefined;
var sprite_next: usize = 0;

var start_line: i32 = 0;
var end_line: i32 = HEIGHT;

pub fn reset() void {
    cached_mask = compute_mask();
    palette = @splat(0);
    palette_source = @splat(0);
    save_registers = @splat(@splat(0));
    save_four = @splat(@splat(0));
    raster_line = @splat(0);
    pixels = @splat(0);
    z_buffer = @splat(0);
    z_value = 1;
    max_z_value = 1;
    max_z_mask = 0;
    z_offset = 0;
    sprite_next = 0;
    for (0..2) |index| {
        sprite_frames[index].count = 0;
        sprite_frames[index].shift_x = 0;
        sprite_frames[index].shift_y = 0;
        sprite_frames[index].data = @splat(0);
    }
}

fn word(data: []const u8, offset: usize) u32 {
    return (@as(u32, data[offset]) << 8) | data[offset + 1];
}

fn palette_color(raw: u32) u32 {
    const bright: u32 = 0x0F + ((raw >> 12) << 1);
    const red = ((raw >> 8) & 0x0F) * 0x11 * bright / 0x2D;
    const green = ((raw >> 4) & 0x0F) * 0x11 * bright / 0x2D;
    const blue = (raw & 0x0F) * 0x11 * bright / 0x2D;
    return (red << 16) | (green << 8) | blue;
}

pub fn latch_palette(registers: *const [0x100]u8) void {
    const base = (word(registers, 0x0A) << 8) & 0xFFFC00;
    if (base >= 0x900000 and base + 0x1800 <= 0x930000) {
        const offset = base - 0x900000;
        @memcpy(&palette_source, vram[offset .. offset + 0x1800]);
    }
}

pub fn update_palette(registers: *const [0x100]u8) void {
    const control: u32 = registers[PALETTE_CONTROL];
    var source: usize = 0;
    for (0..6) |page| {
        if (((control >> @as(u5, @intCast(page))) & 1) != 0) {
            for (0..0x200) |offset| {
                palette[0x200 * page + (offset ^ 15)] = palette_color(word(&palette_source, source * 2));
                source = source + 1;
            }
        } else if (source != 0) {
            source = source + 0x200;
        }
    }
}

var cached_mask: u32 = 0;

fn compute_mask() u32 {
    var bits: u32 = 0;
    for (0..31) |index| {
        bits = @intCast(index);
        if ((@as(u64, 1) << @as(u6, @intCast(index))) >= rom.graphics_length) {
            break;
        }
    }
    return (@as(u32, 1) << @as(u5, @intCast(bits))) - 1;
}

fn gfx_mask() u32 {
    return cached_mask;
}

fn draw_tile(size: i32, tile: u32, x: i32, y: i32, flip: u32, colors: u32, low: i32, high: i32, z_mode: bool) void {
    const offset = tile & gfx_mask();
    if (offset >= rom.graphics_length) {
        return;
    }
    const stride: u32 = if (size == 32) 4 else 2;
    const words_per_row: u32 = if (size == 32) 4 else if (size == 16) 2 else 1;
    const first = offset / 4;
    for (0..@intCast(size)) |row| {
        const screen_y = y + @as(i32, @intCast(row));
        if (screen_y < low or screen_y >= high) {
            continue;
        }
        var source_row: u32 = @intCast(row);
        if ((flip & 2) != 0) {
            source_row = @intCast(size - 1 - @as(i32, @intCast(row)));
        }
        const row_base = first + source_row * stride;
        for (0..words_per_row) |chunk| {
            var chunk_index: u32 = @intCast(chunk);
            if ((flip & 1) != 0) {
                chunk_index = words_per_row - 1 - chunk_index;
            }
            const value = rom.graphics[row_base + chunk_index];
            for (0..8) |column| {
                var nibble: u32 = 0;
                if ((flip & 1) != 0) {
                    nibble = (value >> @as(u5, @intCast(column * 4))) & 0xF;
                } else {
                    nibble = (value >> @as(u5, @intCast(28 - column * 4))) & 0xF;
                }
                if (nibble == 0) {
                    continue;
                }
                const screen_x = x + @as(i32, @intCast(chunk * 8 + column));
                if (screen_x < 0 or screen_x >= WIDTH) {
                    continue;
                }
                const index: usize = @intCast(screen_y * WIDTH + screen_x);
                if (z_mode) {
                    if (z_buffer[index] >= z_value) {
                        continue;
                    }
                    z_buffer[index] = @truncate(z_value);
                }
                pixels[index] = palette[colors + nibble];
            }
        }
    }
}

fn palette_base(index: u32) u32 {
    return (index << 4) & 0x7F0;
}

fn find_ram(address: u32, length: u32) ?usize {
    const masked = address & 0xFFFFFF;
    if (masked >= 0x900000 and masked + length <= 0x930000) {
        return masked - 0x900000;
    }
    return null;
}

fn draw_scroll_one(slice: usize) void {
    const registers = &save_registers[slice];
    var base_address = word(registers, 0x02);
    base_address = (base_address << 8) & 0xFFC000;
    const found = if (find_ram(base_address, 0x4000)) |value| value else return;
    var sx: i32 = @intCast(word(registers, 0x0C));
    var sy: i32 = @intCast(word(registers, 0x0E));
    sx = sx + 0x40;
    sy = sy + 0x10;
    const ix = (sx >> 3) + 1;
    const iy = (sy >> 3) + 1;
    const fine_x = 8 - (sx & 7);
    const fine_y_value = sy & 7;
    const last_y = (end_line + fine_y_value) >> 3;
    const first_y = (start_line + fine_y_value) >> 3;
    const fine_y = 8 - fine_y_value;
    const x_tiles = WIDTH >> 3;
    var y = first_y - 1;
    for (0..64) |_| {
        if (y >= last_y) {
            break;
        }
        var x: i32 = -1;
        for (0..80) |_| {
            if (x >= x_tiles) {
                break;
            }
            const fx: u32 = @bitCast(ix + x);
            const fy: u32 = @bitCast(iy + y);
            const entry = (((fy & 0x20) << 8) | ((fx & 0x3F) << 7) | ((fy & 0x1F) << 2)) & 0x3FFF;
            const code = word(vram, found + entry);
            const attributes = word(vram, found + entry + 2);
            draw_tile(8, (code << 6) + GFX_SCROLL, fine_x + (x << 3), fine_y + (y << 3), (attributes >> 5) & 3, palette_base(0x20 | (attributes & 0x1F)), start_line, end_line, false);
            x = x + 1;
        }
        y = y + 1;
    }
}

fn draw_scroll_three(slice: usize) void {
    const registers = &save_registers[slice];
    var base_address = word(registers, 0x06);
    base_address = (base_address << 8) & 0xFFC000;
    const found = if (find_ram(base_address, 0x4000)) |value| value else return;
    var sx: i32 = @intCast(word(registers, 0x14));
    var sy: i32 = @intCast(word(registers, 0x16));
    sx = sx + 0x40;
    sy = sy + 0x10;
    const ix = (sx >> 5) + 1;
    const iy = (sy >> 5) + 1;
    const fine_x = 32 - (sx & 31);
    const fine_y_value = sy & 31;
    const last_y = (end_line + fine_y_value) >> 5;
    const first_y = (start_line + fine_y_value) >> 5;
    const fine_y = 32 - fine_y_value;
    const x_tiles = WIDTH >> 5;
    var y = first_y - 1;
    for (0..64) |_| {
        if (y >= last_y) {
            break;
        }
        var x: i32 = -1;
        for (0..32) |_| {
            if (x >= x_tiles) {
                break;
            }
            const fx: u32 = @bitCast(ix + x);
            const fy: u32 = @bitCast(iy + y);
            const entry = (((fy & 0x38) << 8) | ((fx & 0x3F) << 5) | ((fy & 0x07) << 2)) & 0x3FFF;
            var code = word(vram, found + entry);
            if ((rom.quirks & 4) != 0 and code >= 0x5800) {
                code = code - 0x4000;
            } else if ((rom.quirks & 2) != 0 and code < 0x5600) {
                code = code + 0x4000;
            }
            var scroll_offset: u32 = GFX_SCROLL;
            if ((rom.quirks & 1) != 0) {
                scroll_offset = 0;
            }
            const attributes = word(vram, found + entry + 2);
            draw_tile(32, (code << 9) + scroll_offset, fine_x + (x << 5), fine_y + (y << 5), (attributes >> 5) & 3, palette_base(0x60 | (attributes & 0x1F)), start_line, end_line, false);
            x = x + 1;
        }
        y = y + 1;
    }
}

fn draw_scroll_two(slice: usize) void {
    const registers = &save_registers[slice];
    var base_address = word(registers, 0x04);
    base_address = (base_address << 8) & 0xFFC000;
    const found = if (find_ram(base_address, 0x4000)) |value| value else return;
    const scroll_x: i32 = @intCast((word(registers, 0x10) + 0x40) & 0x3FF);
    const scroll_y: i32 = @intCast((word(registers, 0x12) + 0x10) & 0x3FF);
    var rows: ?usize = null;
    var row_start: u32 = 0;
    if ((word(registers, 0x22) & 1) != 0) {
        var table = word(registers, 0x08);
        table = (table << 8) & 0xFFF800;
        rows = find_ram(table, 0x800);
        row_start = word(registers, 0x20) + 16;
    }
    var y = start_line;
    for (0..@intCast(HEIGHT)) |_| {
        if (y >= end_line) {
            break;
        }
        var shift: i32 = 0;
        if (rows) |table_offset| {
            const index: u32 = (row_start + @as(u32, @intCast(y))) & 0x3FF;
            shift = @intCast(word(vram, table_offset + index * 2));
        }
        const world_y: u32 = @intCast((y + scroll_y) & 0x3FF);
        const fy = world_y >> 4;
        for (0..@intCast(WIDTH)) |column| {
            const world_x: u32 = @intCast((@as(i32, @intCast(column)) + scroll_x + shift) & 0x3FF);
            const fx = world_x >> 4;
            const entry = (((fy & 0x30) << 8) | ((fx & 0x3F) << 6) | ((fy & 0x0F) << 2)) & 0x3FFF;
            const code = word(vram, found + entry);
            const attributes = word(vram, found + entry + 2);
            const tile = (code << 7) + GFX_SCROLL;
            const flip = (attributes >> 5) & 3;
            draw_tile_pixel(16, tile, @intCast(world_x & 15), @intCast(world_y & 15), flip, palette_base(0x40 | (attributes & 0x1F)), @intCast(column), y);
        }
        y = y + 1;
    }
}

fn draw_tile_pixel(size: u32, tile: u32, px: u32, py: u32, flip: u32, base: u32, screen_x: i32, screen_y: i32) void {
    const offset = tile & gfx_mask();
    if (offset >= rom.graphics_length) {
        return;
    }
    var row = py;
    if ((flip & 2) != 0) {
        row = size - 1 - py;
    }
    var column = px;
    if ((flip & 1) != 0) {
        column = size - 1 - px;
    }
    const value = rom.graphics[offset / 4 + row * 2 + (column >> 3)];
    const nibble = (value >> @as(u5, @intCast(28 - (column & 7) * 4))) & 0xF;
    if (nibble == 0) {
        return;
    }
    pixels[@intCast(screen_y * WIDTH + screen_x)] = palette[base + nibble];
}

pub fn capture_sprites(object_ram: []const u8, bank_offset: usize, frame_shift_x: i32, frame_shift_y: i32) void {
    const frame = &sprite_frames[sprite_next];
    frame.count = 0;
    frame.shift_x = frame_shift_x;
    frame.shift_y = frame_shift_y;
    for (0..SPRITE_COUNT) |index| {
        const base = bank_offset + index * 8;
        if ((word(object_ram, base + 2) & 0x8000) != 0) {
            break;
        }
        if (word(object_ram, base + 6) >= 0xFF00) {
            break;
        }
        if ((word(object_ram, base) | word(object_ram, base + 6)) == 0) {
            continue;
        }
        @memcpy(frame.data[frame.count * 8 .. frame.count * 8 + 8], object_ram[base .. base + 8]);
        frame.count = frame.count + 1;
    }
    sprite_next = sprite_next + 1;
    if (sprite_next >= 2) {
        sprite_next = 0;
    }
}

fn begin_sprites() void {
    z_offset = max_z_mask;
    if (z_offset >= 0xFC00) {
        z_buffer = @splat(0);
        z_offset = 0;
    }
    max_z_value = z_offset + 1;
    max_z_mask = z_offset;
}

fn draw_sprites(level_from: i32, level_to: i32) void {
    const frame = &sprite_frames[sprite_next];
    var masked = false;
    const count: u32 = z_offset + @as(u32, @intCast(frame.count));
    var z: u32 = max_z_value;
    for (0..SPRITE_COUNT + 1) |_| {
        if (z > count) {
            break;
        }
        z_value = z;
        const index: usize = @intCast(z - z_offset - 1);
        z = z + 1;
        const base = index * 8;
        const level: i32 = @intCast(word(&frame.data, base) >> 13);
        if (level > level_to) {
            masked = true;
            continue;
        }
        if (level < level_from) {
            continue;
        }
        if (masked) {
            max_z_mask = z_value;
        } else {
            max_z_value = z_value;
        }
        const z_mode = masked or max_z_mask > max_z_value;
        var x: i32 = @intCast(word(&frame.data, base));
        var y: i32 = @intCast(word(&frame.data, base + 2));
        var tile_number: u32 = word(&frame.data, base + 4);
        const attributes = word(&frame.data, base + 6);
        if ((attributes & 0x80) != 0) {
            x = x + save_four[0][9];
        }
        x = ((x & 0x3FF) ^ 0x200) - 0x200;
        y = ((y & 0x3FF) ^ 0x200) - 0x200;
        x = x + frame.shift_x;
        y = y + frame.shift_y;
        tile_number = tile_number | ((word(&frame.data, base + 2) & 0x6000) << 3);
        const base_palette = palette_base(attributes & 0x1F);
        const flip = (attributes >> 5) & 3;
        const block_x: i32 = @intCast(((attributes >> 8) & 15) + 1);
        const block_y: i32 = @intCast(((attributes >> 12) & 15) + 1);
        for (0..@intCast(block_y)) |row| {
            for (0..@intCast(block_x)) |column| {
                const dy: i32 = @intCast(row);
                const dx: i32 = @intCast(column);
                var ex = dx;
                if ((flip & 1) != 0) {
                    ex = block_x - dx - 1;
                }
                var ey = dy;
                if ((flip & 2) != 0) {
                    ey = block_y - dy - 1;
                }
                const tile = (tile_number & ~@as(u32, 0x0F)) + (@as(u32, @intCast(dy)) << 4) + ((tile_number + @as(u32, @intCast(dx))) & 0x0F);
                draw_tile(16, tile << 7, x + (ex << 4), y + (ey << 4), flip, base_palette, 0, HEIGHT, z_mode);
            }
        }
    }
}

fn draw_layer(layer: i32, slice: usize) void {
    switch (layer) {
        1 => draw_scroll_one(slice),
        2 => draw_scroll_two(slice),
        3 => draw_scroll_three(slice),
        else => {},
    }
}

pub fn draw() void {
    pixels = @splat(0);
    begin_sprites();
    var draw_order: [MAX_RASTER][4]i32 = undefined;
    var priority: [MAX_RASTER][4]i32 = undefined;
    var draw_mask: [MAX_RASTER]u32 = undefined;
    var slices: usize = 0;
    for (0..MAX_RASTER) |slice| {
        const control = word(&save_registers[slice], LAYER_CONTROL);
        draw_mask[slice] = 1;
        if ((control & 0x02) != 0) {
            draw_mask[slice] = draw_mask[slice] | 2;
        }
        if ((control & 0x04) != 0) {
            draw_mask[slice] = draw_mask[slice] | 4;
        }
        if ((control & 0x08) != 0) {
            draw_mask[slice] = draw_mask[slice] | 8;
        }
        draw_order[slice][3] = @intCast((control >> 12) & 3);
        draw_order[slice][2] = @intCast((control >> 10) & 3);
        draw_order[slice][1] = @intCast((control >> 8) & 3);
        draw_order[slice][0] = @intCast((control >> 6) & 3);
        const layer_priority = (@as(u32, save_four[0][4]) << 8) | save_four[0][5];
        priority[slice][3] = @intCast((layer_priority >> 12) & 7);
        priority[slice][2] = @intCast((layer_priority >> 8) & 7);
        priority[slice][1] = @intCast((layer_priority >> 4) & 7);
        priority[slice][0] = 0;
        const pairs = [6][2]usize{ .{ 3, 2 }, .{ 3, 1 }, .{ 2, 1 }, .{ 3, 0 }, .{ 2, 0 }, .{ 1, 0 } };
        for (pairs) |pair| {
            if (draw_order[slice][pair[0]] == draw_order[slice][pair[1]]) {
                draw_order[slice][pair[1]] = -1;
            }
        }
        var high: i32 = 9999;
        var position: i32 = 3;
        for (0..4) |_| {
            const layer = draw_order[slice][@intCast(position)];
            if (layer > 0) {
                const layer_index: usize = @intCast(layer);
                if (priority[slice][layer_index] > high) {
                    priority[slice][layer_index] = high;
                } else {
                    high = priority[slice][layer_index];
                }
            }
            position = position - 1;
        }
        slices = slice + 1;
        if (slice + 1 >= MAX_RASTER or raster_line[slice + 1] == 0) {
            break;
        }
    }
    var previous: i32 = -1;
    for (0..8) |current_value| {
        const current: i32 = @intCast(current_value);
        for (0..slices) |slice| {
            for (0..4) |position| {
                const layer = draw_order[slice][position];
                if (layer >= 0 and priority[slice][@intCast(layer)] == current) {
                    if ((draw_mask[0] & 1) != 0 and previous < current) {
                        draw_sprites(previous + 1, current);
                        previous = current;
                    }
                    start_line = raster_line[slice];
                    end_line = raster_line[slice + 1];
                    if (end_line == 0) {
                        end_line = HEIGHT;
                    }
                    const enabled: u32 = @as(u32, 1) << @as(u5, @intCast(layer));
                    if ((draw_mask[slice] & enabled) != 0) {
                        draw_layer(layer, slice);
                    }
                }
            }
        }
    }
    if ((draw_mask[0] & 1) != 0 and previous < 7) {
        draw_sprites(previous + 1, 7);
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &palette,
        &palette_source,
        &save_registers,
        &save_four,
        &raster_line,
        &pixels,
        &z_buffer,
        &z_value,
        &max_z_value,
        &max_z_mask,
        &z_offset,
        &sprite_frames,
        &sprite_next,
        &start_line,
        &end_line,
        &cached_mask,
    });
}
