const rom = @import("rom.zig");
const boards = @import("boards.zig");

pub const WIDTH: i32 = 384;
pub const HEIGHT: i32 = 224;
const PIXELS: usize = @intCast(WIDTH * HEIGHT);

const SPRITE_COUNT: usize = 0x100;
const KIND_SPRITES: u8 = 1;
const KIND_SCROLL1: u8 = 2;
const KIND_SCROLL2: u8 = 4;
const KIND_SCROLL3: u8 = 8;

pub var vram: *const [0x30000]u8 = undefined;
pub var registers: *const [0x100]u8 = undefined;
pub var board: boards.Board = undefined;
pub var pixels: [PIXELS]u32 = @splat(0);
var palette: [0xC00]u32 = @splat(0);
var palette_source: [0x1800]u8 = @splat(0);
var frames: u32 = 0;
var graphics_mask: u32 = 0;

const SpriteFrame = struct {
    data: [SPRITE_COUNT * 8]u8,
    count: usize,
};

var sprite_frames: [2]SpriteFrame = undefined;
var sprite_next: usize = 0;

pub fn reset() void {
    palette = @splat(0);
    palette_source = @splat(0);
    pixels = @splat(0);
    frames = 0;
    sprite_next = 0;
    for (0..2) |index| {
        sprite_frames[index].count = 0;
        sprite_frames[index].data = @splat(0);
    }
    var bits: u32 = 0;
    for (0..31) |index| {
        bits = @intCast(index);
        if ((@as(u64, 1) << @as(u6, @intCast(index))) >= rom.graphics_length) {
            break;
        }
    }
    graphics_mask = (@as(u32, 1) << @as(u5, @intCast(bits))) - 1;
}

fn word(data: []const u8, offset: usize) u32 {
    return (@as(u32, data[offset]) << 8) | data[offset + 1];
}

fn register(offset: u32) u32 {
    return word(registers, offset & 0xFE);
}

fn find_ram(address: u32, length: u32) ?usize {
    const masked = address & 0xFFFFFF;
    if (masked >= 0x900000 and masked + length <= 0x930000) {
        return masked - 0x900000;
    }
    return null;
}

fn palette_color(raw: u32) u32 {
    const bright: u32 = 0x0F + ((raw >> 12) << 1);
    const red = ((raw >> 8) & 0x0F) * 0x11 * bright / 0x2D;
    const green = ((raw >> 4) & 0x0F) * 0x11 * bright / 0x2D;
    const blue = (raw & 0x0F) * 0x11 * bright / 0x2D;
    return (red << 16) | (green << 8) | blue;
}

pub fn update_palette() void {
    const base = (register(0x0A) << 8) & 0xFFFC00;
    if (find_ram(base, 0x1800)) |offset| {
        @memcpy(&palette_source, vram[offset .. offset + 0x1800]);
    }
    const control: u32 = registers[board.palette + 1];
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

fn map_code(kind: u8, code: u32) ?u32 {
    const mapper = &boards.mappers[rom.set.mapper];
    var shift: u5 = 1;
    if (kind == KIND_SCROLL1) {
        shift = 0;
    }
    if (kind == KIND_SCROLL3) {
        shift = 3;
    }
    const value = code << shift;
    for (mapper.ranges) |range| {
        if (value >= range.first and value <= range.last and (range.kinds & kind) != 0) {
            var base: u32 = 0;
            for (0..range.bank) |bank| {
                base = base + mapper.sizes[bank];
            }
            return (base + (value & (mapper.sizes[range.bank] -% 1))) >> shift;
        }
    }
    return null;
}

const Tile = struct {
    size: u32,
    address: u32,
    x: i32,
    y: i32,
    flip: u32,
    colors: u32,
    mask: u32,
};

fn draw_tile(tile: Tile) void {
    const size: i32 = @intCast(tile.size);
    if (tile.x <= -size or tile.x >= WIDTH or tile.y <= -size or tile.y >= HEIGHT) {
        return;
    }
    const offset = tile.address & graphics_mask;
    if (offset >= rom.graphics_length) {
        return;
    }
    var stride: u32 = 2;
    var words: u32 = 1;
    if (tile.size == 16) {
        words = 2;
    }
    if (tile.size == 32) {
        stride = 4;
        words = 4;
    }
    const first = offset / 4;
    for (0..tile.size) |row| {
        const screen_y = tile.y + @as(i32, @intCast(row));
        if (screen_y < 0 or screen_y >= HEIGHT) {
            continue;
        }
        var source_row: u32 = @intCast(row);
        if ((tile.flip & 2) != 0) {
            source_row = tile.size - 1 - source_row;
        }
        const row_base = first + source_row * stride;
        for (0..words) |chunk| {
            var index: u32 = @intCast(chunk);
            if ((tile.flip & 1) != 0) {
                index = words - 1 - index;
            }
            const value = rom.graphics[row_base + index];
            if (value == 0) {
                continue;
            }
            for (0..8) |column| {
                const screen_x = tile.x + @as(i32, @intCast(chunk * 8 + column));
                if (screen_x < 0 or screen_x >= WIDTH) {
                    continue;
                }
                var shift: u5 = @intCast(28 - column * 4);
                if ((tile.flip & 1) != 0) {
                    shift = @intCast(column * 4);
                }
                const nibble = (value >> shift) & 0xF;
                if (nibble == 0 or (tile.mask & (@as(u32, 1) << @as(u5, @intCast(nibble ^ 15)))) == 0) {
                    continue;
                }
                pixels[@intCast(screen_y * WIDTH + screen_x)] = palette[tile.colors + nibble];
            }
        }
    }
}

fn priority_mask(attributes: u32, priority: bool) u32 {
    if (priority) {
        return register(board.masks[(attributes & 0x180) >> 7]);
    }
    return 0xFFFF;
}

fn draw_scroll_one(priority: bool) void {
    const found = if (find_ram((register(0x02) << 8) & 0xFFC000, 0x4000)) |value| value else return;
    const sx: i32 = @intCast(register(0x0C) + 0x40);
    const sy: i32 = @intCast(register(0x0E) + 0x10);
    const ix = (sx >> 3) + 1;
    const iy = (sy >> 3) + 1;
    const fine_x = 8 - (sx & 7);
    const fine_y = 8 - (sy & 7);
    for (0..29) |row| {
        const y = @as(i32, @intCast(row)) - 1;
        for (0..49) |column| {
            const x = @as(i32, @intCast(column)) - 1;
            const fx: u32 = @bitCast(ix + x);
            const fy: u32 = @bitCast(iy + y);
            const entry = found + ((((fy & 0x20) << 8) | ((fx & 0x3F) << 7) | ((fy & 0x1F) << 2)) & 0x3FFF);
            const code = if (map_code(KIND_SCROLL1, word(vram, entry))) |value| value else continue;
            const attributes = word(vram, entry + 2);
            draw_tile(.{ .size = 8, .address = code << 6, .x = fine_x + (x << 3), .y = fine_y + (y << 3), .flip = (attributes >> 5) & 3, .colors = (0x20 | (attributes & 0x1F)) << 4, .mask = priority_mask(attributes, priority) });
        }
    }
}

fn draw_scroll_three(priority: bool) void {
    const found = if (find_ram((register(0x06) << 8) & 0xFFC000, 0x4000)) |value| value else return;
    const sx: i32 = @intCast(register(0x14) + 0x40);
    const sy: i32 = @intCast(register(0x16) + 0x10);
    const ix = (sx >> 5) + 1;
    const iy = (sy >> 5) + 1;
    const fine_x = 32 - (sx & 31);
    const fine_y = 32 - (sy & 31);
    for (0..9) |row| {
        const y = @as(i32, @intCast(row)) - 1;
        for (0..13) |column| {
            const x = @as(i32, @intCast(column)) - 1;
            const fx: u32 = @bitCast(ix + x);
            const fy: u32 = @bitCast(iy + y);
            const entry = found + ((((fy & 0x38) << 8) | ((fx & 0x3F) << 5) | ((fy & 0x07) << 2)) & 0x3FFF);
            const code = if (map_code(KIND_SCROLL3, word(vram, entry))) |value| value else continue;
            const attributes = word(vram, entry + 2);
            draw_tile(.{ .size = 32, .address = code << 9, .x = fine_x + (x << 5), .y = fine_y + (y << 5), .flip = (attributes >> 5) & 3, .colors = (0x60 | (attributes & 0x1F)) << 4, .mask = priority_mask(attributes, priority) });
        }
    }
}

fn draw_scroll_two(priority: bool) void {
    const found = if (find_ram((register(0x04) << 8) & 0xFFC000, 0x4000)) |value| value else return;
    const scroll_x = (register(0x10) + 0x40) & 0x3FF;
    const scroll_y = (register(0x12) + 0x10) & 0x3FF;
    var rows: ?usize = null;
    var row_start: u32 = 0;
    if ((register(0x22) & 1) != 0) {
        rows = find_ram((register(0x08) << 8) & 0xFFF800, 0x800);
        row_start = register(0x20) + 16;
    }
    for (0..@intCast(HEIGHT)) |line| {
        var shift: u32 = 0;
        if (rows) |table| {
            const index = (row_start + @as(u32, @intCast(line))) & 0x3FF;
            shift = word(vram, table + index * 2);
        }
        const world_y = (@as(u32, @intCast(line)) + scroll_y) & 0x3FF;
        const start = (scroll_x + shift) & 0x3FF;
        const fine: i32 = @intCast(start & 15);
        for (0..25) |column| {
            const screen_x = @as(i32, @intCast(column * 16)) - fine;
            if (screen_x >= WIDTH) {
                break;
            }
            const fx = ((start >> 4) + @as(u32, @intCast(column))) & 0x3F;
            const fy = world_y >> 4;
            const entry = found + ((((fy & 0x30) << 8) | (fx << 6) | ((fy & 0x0F) << 2)) & 0x3FFF);
            const code = if (map_code(KIND_SCROLL2, word(vram, entry))) |value| value else continue;
            const attributes = word(vram, entry + 2);
            const offset = (code << 7) & graphics_mask;
            if (offset >= rom.graphics_length) {
                continue;
            }
            var tile_row = world_y & 15;
            if ((attributes & 0x40) != 0) {
                tile_row = 15 - tile_row;
            }
            const flip_x = (attributes & 0x20) != 0;
            const mask = priority_mask(attributes, priority);
            const colors = (0x40 | (attributes & 0x1F)) << 4;
            for (0..16) |pixel| {
                const target = screen_x + @as(i32, @intCast(pixel));
                if (target < 0 or target >= WIDTH) {
                    continue;
                }
                var source: u32 = @intCast(pixel);
                if (flip_x) {
                    source = 15 - source;
                }
                const value = rom.graphics[offset / 4 + tile_row * 2 + (source >> 3)];
                const nibble = (value >> @as(u5, @intCast(28 - (source & 7) * 4))) & 0xF;
                if (nibble == 0 or (mask & (@as(u32, 1) << @as(u5, @intCast(nibble ^ 15)))) == 0) {
                    continue;
                }
                pixels[@intCast(@as(i32, @intCast(line)) * WIDTH + target)] = palette[colors + nibble];
            }
        }
    }
}

pub fn capture_sprites() void {
    const frame = &sprite_frames[sprite_next];
    frame.count = 0;
    if (find_ram((register(0x00) << 8) & 0xFFF800, 0x800)) |base| {
        for (0..SPRITE_COUNT) |index| {
            const entry = base + index * 8;
            if (word(vram, entry + 6) >= 0xFF00) {
                break;
            }
            if ((word(vram, entry) | word(vram, entry + 6)) == 0) {
                continue;
            }
            @memcpy(frame.data[frame.count * 8 .. frame.count * 8 + 8], vram[entry .. entry + 8]);
            frame.count = frame.count + 1;
        }
    }
    sprite_next = sprite_next ^ 1;
}

fn draw_sprite(data: []const u8) void {
    var x: i32 = @intCast(word(data, 0) & 0x1FF);
    const raw_y = word(data, 2);
    var y: i32 = @intCast((raw_y & 0x1FF) ^ 0x100);
    const code = if (map_code(KIND_SPRITES, word(data, 4))) |value| value else return;
    const number = code | ((raw_y & 0x6000) << 3);
    const attributes = word(data, 6);
    if (x >= 0x1C0) {
        x = x - 0x200;
    }
    y = y - 0x100;
    x = x - 0x40;
    y = y - 0x10;
    const flip = (attributes >> 5) & 3;
    const block_x = ((attributes >> 8) & 15) + 1;
    const block_y = ((attributes >> 12) & 15) + 1;
    for (0..block_y) |row| {
        for (0..block_x) |column| {
            const dx: u32 = @intCast(column);
            const dy: u32 = @intCast(row);
            var ex = dx;
            if ((flip & 1) != 0) {
                ex = block_x - 1 - dx;
            }
            var ey = dy;
            if ((flip & 2) != 0) {
                ey = block_y - 1 - dy;
            }
            const tile = (number & ~@as(u32, 0x0F)) + (dy << 4) + ((number + dx) & 0x0F);
            draw_tile(.{ .size = 16, .address = tile << 7, .x = x + @as(i32, @intCast(ex << 4)), .y = y + @as(i32, @intCast(ey << 4)), .flip = flip, .colors = (attributes & 0x1F) << 4, .mask = 0xFFFF });
        }
    }
}

fn draw_sprites() void {
    const frame = &sprite_frames[sprite_next];
    for (0..frame.count) |index| {
        const base = (frame.count - 1 - index) * 8;
        draw_sprite(frame.data[base .. base + 8]);
    }
}

fn draw_stars(layer: u32) void {
    const base = layer * 0x1000;
    const scroll_x = register(0x18 + layer * 4);
    const scroll_y = register(0x1A + layer * 4);
    for (0..0x1000) |index| {
        const value: u32 = rom.stars[base + index];
        if (value == 0x0F) {
            continue;
        }
        const position: u32 = @intCast(index);
        const x = (((position >> 8) << 5) -% scroll_x +% (value & 0x1F) -% 64) & 0x1FF;
        const y = ((position & 0xFF) -% scroll_y -% 16) & 0xFF;
        if (x < WIDTH and y < HEIGHT) {
            var cycle: u32 = 0x0F;
            if ((value & 0x80) != 0) {
                cycle = 0x0E;
            }
            const color = ((value & 0xE0) >> 1) + ((frames >> 4) % cycle);
            pixels[y * @as(u32, @intCast(WIDTH)) + x] = palette[0x800 + (layer << 9) + color];
        }
    }
}

fn draw_layer(layer: i32, priority: bool) void {
    const control = register(board.control);
    if (layer >= 1 and layer <= 3 and (control & board.enable[@intCast(layer - 1)]) != 0) {
        switch (layer) {
            1 => draw_scroll_one(priority),
            2 => draw_scroll_two(priority),
            else => draw_scroll_three(priority),
        }
    }
}

pub fn draw() void {
    frames = frames +% 1;
    @memset(&pixels, palette[0xBFF ^ 15]);
    const control = register(board.control);
    var order: [4]i32 = undefined;
    order[0] = @intCast((control >> 12) & 3);
    order[1] = @intCast((control >> 10) & 3);
    order[2] = @intCast((control >> 8) & 3);
    order[3] = @intCast((control >> 6) & 3);
    for (0..3) |first| {
        for (first + 1..4) |second| {
            if (order[first] == order[second]) {
                order[second] = -1;
            }
        }
    }
    if (rom.set.stars != 0) {
        for (0..2) |layer| {
            if ((control & board.stars[layer]) != 0) {
                draw_stars(@intCast(layer));
            }
        }
    }
    for (0..4) |step| {
        const index = 3 - step;
        const layer = order[index];
        if (layer == 0) {
            draw_sprites();
            if (!rom.set.no_bg_hi and index + 1 < 4) {
                draw_layer(order[index + 1], true);
            }
        }
        draw_layer(layer, false);
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &pixels,
        &palette,
        &palette_source,
        &frames,
        &sprite_frames,
        &sprite_next,
    });
}
