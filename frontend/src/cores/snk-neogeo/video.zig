const rom = @import("rom.zig");
const tables = @import("video_tables.zig");

pub const WIDTH: i32 = 304;
pub const HEIGHT: i32 = 224;
const MAX_BANK: usize = 0x17D;

pub var pixels: [@as(usize, @intCast(WIDTH * HEIGHT))]u32 = @splat(0);
pub var palette_ram: [2][0x2000]u8 = @splat(@splat(0));
pub var palette_bank: usize = 0;
pub var bios_text: bool = false;
pub var sprite_frame: u32 = 0;
pub var modulo: i32 = 0;

var vram: [0x10000]u16 = @splat(0);
var vram_pointer: u32 = 0;
var vram_bank: u32 = 0;
var colors: [2][4096]u32 = @splat(@splat(0));
var dark: bool = false;
var slice_start: i32 = 16;
var slice_end: i32 = 16;

pub fn reset() void {
    palette_ram = @splat(@splat(0));
    palette_bank = 0;
    bios_text = false;
    sprite_frame = 0;
    modulo = 0;
    vram = @splat(0);
    vram_pointer = 0;
    vram_bank = 0;
    dark = false;
    pixels = @splat(0);
    recalculate();
}

fn weight(value: u32) u32 {
    if (dark) {
        return tables.weights_dark[value >> 2];
    }
    return tables.weights_normal[value >> 2];
}

fn color_of(raw: u32) u32 {
    var red = (raw & 0x0F00) >> 4;
    red = red | ((raw >> 11) & 8) | ((raw >> 13) & 4);
    var green = raw & 0x00F0;
    green = green | ((raw >> 10) & 8) | ((raw >> 13) & 4);
    var blue = (raw & 0x000F) << 4;
    blue = blue | ((raw >> 9) & 8) | ((raw >> 13) & 4);
    return (weight(red) << 16) | (weight(green) << 8) | weight(blue);
}

fn recalculate() void {
    for (0..2) |bank| {
        for (0..4096) |index| {
            const raw = (@as(u32, palette_ram[bank][index * 2]) << 8) | palette_ram[bank][index * 2 + 1];
            colors[bank][index] = color_of(raw);
        }
    }
}

pub fn set_dark(value: bool) void {
    if (dark != value) {
        dark = value;
        recalculate();
    }
}

pub fn set_palette_bank(bank: usize) void {
    palette_bank = bank;
}

pub fn write_palette_byte(offset: u32, value: u8) void {
    palette_ram[palette_bank][offset] = value;
    const index = offset >> 1;
    const raw = (@as(u32, palette_ram[palette_bank][index * 2]) << 8) | palette_ram[palette_bank][index * 2 + 1];
    colors[palette_bank][index] = color_of(raw);
}

pub fn write_palette_word(offset: u32, value: u32) void {
    const index = offset >> 1;
    palette_ram[palette_bank][index * 2] = @intCast((value >> 8) & 0xFF);
    palette_ram[palette_bank][index * 2 + 1] = @intCast(value & 0xFF);
    colors[palette_bank][index] = color_of(value & 0xFFFF);
}

pub fn set_address(value: u32) void {
    vram_pointer = value & 0x7FFF;
    vram_bank = (value >> 15) & 1;
}

pub fn read_data() u32 {
    return vram[vram_bank * 0x8000 + vram_pointer];
}

pub fn write_data(value: u32) void {
    vram[vram_bank * 0x8000 + vram_pointer] = @intCast(value & 0xFFFF);
    const next: i32 = @as(i32, @intCast(vram_pointer)) + modulo;
    vram_pointer = @as(u32, @bitCast(next)) & 0x7FFF;
}

pub fn set_modulo(value: u32) void {
    const word: u16 = @intCast(value & 0xFFFF);
    modulo = @as(i16, @bitCast(word));
}

pub fn begin_frame() void {
    const backdrop = colors[palette_bank][0xFFF];
    for (0..pixels.len) |index| {
        pixels[index] = backdrop;
    }
    slice_start = 16;
    slice_end = 16;
}

pub fn render_slice(line: i32) void {
    slice_start = slice_end;
    slice_end = line;
    if (slice_end > 240) {
        slice_end = 240;
    }
    if (slice_end > slice_start) {
        render_sprites();
    }
}

pub fn end_frame() void {
    if (slice_end < 240) {
        slice_start = slice_end;
        slice_end = 240;
        render_sprites();
    }
    render_text();
}

fn vram_word(bank: u32, word_index: u32) u32 {
    return vram[bank * 0x8000 + (word_index & 0x7FFF)];
}

fn text_bank_offsets(offsets: *[32]u32) void {
    var bank: u32 = 3 << 12;
    var row: usize = 0;
    var position: usize = 0;
    for (0..32) |_| {
        if (row < 32) {
            if (vram_word(0, @intCast(0x7500 + position * 2)) == 0x0200 and (vram_word(0, @intCast(0x7580 + position * 2)) & 0xFF00) == 0xFF00) {
                bank = ((vram_word(0, @intCast(0x7580 + position * 2)) & 3) ^ 3) << 12;
                offsets[row] = bank;
                row = row + 1;
            }
            if (row < 32) {
                offsets[row] = bank;
                row = row + 1;
            }
        }
        position = position + 1;
    }
}

fn render_text() void {
    const source: []const u8 = if (bios_text) &rom.bios_text else &rom.text;
    const source_length: usize = if (bios_text) rom.bios_text.len else rom.text_length;
    if (source_length == 0) {
        return;
    }
    const banked = !bios_text and rom.text_mode != 0;
    var offsets: [32]u32 = @splat(0);
    if (banked and rom.text_mode == 1) {
        text_bank_offsets(&offsets);
    }
    for (1..39) |column| {
        for (2..30) |row| {
            const entry = vram_word(0, @intCast(0x7000 + column * 32 + row));
            var tile: usize = entry & 0xFFF;
            const base = ((entry >> 12) & 0xF) << 4;
            if (banked) {
                if (rom.text_mode == 1) {
                    tile = tile + offsets[row - 2];
                } else {
                    const word = vram_word(0, @intCast(0x7501 + (row - 2) + (column / 6) * 32));
                    const shift: u5 = @intCast((5 - column % 6) * 2);
                    tile = tile + (((word >> shift) & 3) ^ 3) * 0x1000;
                }
            }
            if (tile * 32 + 32 > source_length) {
                continue;
            }
            const screen_x: i32 = @intCast((column - 1) * 8);
            const screen_y: i32 = @intCast((row - 2) * 8);
            for (0..8) |line| {
                for (0..4) |pair| {
                    const byte = source[tile * 32 + line * 4 + pair];
                    for (0..2) |half| {
                        const nibble: u32 = if (half == 0) byte >> 4 else byte & 0xF;
                        if (nibble == 0) {
                            continue;
                        }
                        const x = screen_x + @as(i32, @intCast(pair * 2 + half));
                        const y = screen_y + @as(i32, @intCast(line));
                        pixels[@intCast(y * WIDTH + x)] = colors[palette_bank][base + nibble];
                    }
                }
            }
        }
    }
}

fn render_sprites() void {
    var bank_x: i32 = 0;
    var bank_y: i32 = 0;
    var bank_y_zoom: u32 = 0;
    var bank_size: u32 = 0;
    var bank_x_zoom: u32 = 0;
    for (0..MAX_BANK) |bank| {
        const attribute_one = vram_word(1, @intCast(bank));
        const attribute_two = vram_word(1, @intCast(0x200 + bank));
        const attribute_three = vram_word(1, @intCast(0x400 + bank));
        if ((attribute_two & 0x40) != 0) {
            bank_x = bank_x + @as(i32, @intCast(bank_x_zoom)) + 1;
        } else {
            bank_y = @intCast((0x200 - (attribute_two >> 7)) & 0x1FF);
            bank_x = @intCast(attribute_three >> 7);
            bank_x = bank_x - 8;
            bank_y_zoom = attribute_one & 0xFF;
            bank_size = attribute_two & 0x3F;
        }
        if (bank_size == 0) {
            continue;
        }
        bank_x_zoom = (attribute_one >> 8) & 0x0F;
        if (bank_x >= 0x1E0) {
            bank_x = bank_x - 0x200;
        }
        if (bank_x >= -@as(i32, @intCast(bank_x_zoom)) and bank_x < WIDTH) {
            render_bank(bank, bank_x, bank_y, bank_y_zoom, bank_x_zoom, bank_size);
        }
    }
}

fn render_bank(bank: usize, x: i32, y: i32, y_zoom: u32, x_zoom: u32, size: u32) void {
    const zoom_base: usize = @as(usize, y_zoom) << 8;
    const total: i32 = if (size >= 0x20) 0x1FF else @as(i32, @intCast(size << 4)) - 1;
    const zoom_limit: i32 = @intCast(y_zoom);
    var done: i32 = 0;
    for (0..2048) |_| {
        if (done > total) {
            break;
        }
        const line: i32 = (y + done) & 0x1FF;
        if (line < slice_start) {
            done = done + slice_start - line;
            continue;
        }
        if (line >= slice_end) {
            done = done + slice_start + 512 - line;
            continue;
        }
        var start_tile: u32 = 0;
        if (done >= 0x100) {
            start_tile = 0x10;
        }
        var start_line: i32 = done & 0xFF;
        var end_line: i32 = total & 0xFF;
        if (done < 0x100 and total >= 0x100) {
            end_line = 0xFF;
        }
        if (size > 0x10 and y_zoom != 0xFF) {
            if (size <= 0x20) {
                if (done >= 0x100) {
                    if (done < 0x1FF - zoom_limit) {
                        done = 0x1FF - zoom_limit;
                        continue;
                    }
                    start_line = start_line - (0xFF - zoom_limit);
                    end_line = end_line - (0xFF - zoom_limit);
                }
            } else {
                if (done >= 0x100) {
                    start_line = start_line - (0xFF - zoom_limit);
                    if (start_line < 0) {
                        start_line = start_line + zoom_limit + 1;
                        if (start_line < 0) {
                            done = 0x200;
                            continue;
                        }
                        start_tile = 0;
                    }
                } else if (start_line > zoom_limit) {
                    start_line = start_line - (zoom_limit + 1);
                    if (start_line > zoom_limit) {
                        done = 0x100;
                        continue;
                    }
                    start_tile = 0x10;
                }
                end_line = zoom_limit;
            }
        }
        done = done + end_line - start_line + 1;
        if (size <= 0x20 and end_line > zoom_limit) {
            end_line = zoom_limit;
        }
        if (end_line - start_line > slice_end - line - 1) {
            end_line = start_line + slice_end - line - 1;
        }
        var screen_row = line - 0x10;
        var this_line = start_line;
        for (0..512) |_| {
            if (this_line > end_line) {
                break;
            }
            const zoom_value: u32 = rom.zoom[zoom_base + @as(usize, @intCast(this_line))];
            const tile_slot: u32 = start_tile + (zoom_value >> 4);
            const word_index: u32 = @intCast(bank * 64 + tile_slot * 2);
            var tile_number = vram_word(0, word_index);
            const attributes = vram_word(0, word_index + 1);
            tile_number = tile_number + ((attributes & 0xF0) << 12);
            tile_number = tile_number & rom.tile_mask;
            if ((attributes & 8) != 0) {
                tile_number = (tile_number & ~@as(u32, 7)) | (sprite_frame & 7);
            } else if ((attributes & 4) != 0) {
                tile_number = (tile_number & ~@as(u32, 3)) | (sprite_frame & 3);
            }
            if (tile_number < rom.tile_count and screen_row >= 0 and screen_row < HEIGHT) {
                var source_row: u32 = zoom_value & 0x0F;
                if ((attributes & 2) != 0) {
                    source_row = 15 - source_row;
                }
                const base = ((attributes >> 8) & 0xFF) << 4;
                const first = tile_number * 32 + source_row * 2;
                const width = tables.zoom_widths[x_zoom];
                for (0..width) |pick| {
                    const source_pixel: u32 = tables.zoom_columns[x_zoom][pick];
                    const word = rom.sprites[first + (source_pixel >> 3)];
                    const nibble = (word >> @as(u5, @intCast((source_pixel & 7) * 4))) & 0xF;
                    if (nibble == 0) {
                        continue;
                    }
                    var out: i32 = @intCast(pick);
                    if ((attributes & 1) != 0) {
                        out = @as(i32, @intCast(x_zoom)) - out;
                    }
                    const screen_x = x + out;
                    if (screen_x < 0 or screen_x >= WIDTH) {
                        continue;
                    }
                    pixels[@intCast(screen_row * WIDTH + screen_x)] = colors[palette_bank][base + nibble];
                }
            }
            screen_row = screen_row + 1;
            this_line = this_line + 1;
        }
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &pixels,
        &palette_ram,
        &palette_bank,
        &bios_text,
        &sprite_frame,
        &modulo,
        &vram,
        &vram_pointer,
        &vram_bank,
        &colors,
        &dark,
        &slice_start,
        &slice_end,
    });
}
