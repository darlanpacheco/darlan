const vdp = @import("vdp.zig");

pub const WIDTH: usize = 256;
pub const HEIGHT: usize = 240;
const MARGIN: usize = 16;

const tms_colors = [16]u8{ 0x00, 0x00, 0x08, 0x0C, 0x10, 0x30, 0x01, 0x3C, 0x02, 0x03, 0x05, 0x0F, 0x04, 0x33, 0x15, 0x3F };

const Sprite = struct {
    x: i32 = 0,
    color: u8 = 0,
    pattern: [2]u8 = @splat(0),
};

pub var video: [WIDTH * HEIGHT]u32 = @splat(0);
pub var text_counter: u32 = 0;

var line_buffer: [MARGIN + WIDTH + MARGIN]u8 = @splat(0);
var sprites: [4]Sprite = @splat(.{});
var sprite_count: usize = 0;

fn put(x: i32, value: u8) void {
    line_buffer[@intCast(@as(i32, MARGIN) + x)] = value;
}

fn get(x: i32) u8 {
    return line_buffer[@intCast(@as(i32, MARGIN) + x)];
}

fn backdrop() u8 {
    return 0x10 | (vdp.registers[7] & 0x0F);
}

pub fn parse_line(line: i32) void {
    const mode = vdp.registers[1] & 3;
    const sizes = [4]i32{ 8, 16, 16, 32 };
    const masks = [4]i32{ 0x07, 0x07, 0x0F, 0x0F };
    const shifts = [4]u5{ 0, 1, 0, 1 };
    const attributes = (@as(u32, vdp.registers[5]) << 7) & 0x3F80;
    const patterns = (@as(u32, vdp.registers[6]) << 11) & 0x3800;
    sprite_count = 0;
    var index: u32 = 0;
    for (0..32) |_| {
        const base = attributes + (index << 2);
        var y: i32 = vdp.ram[base & 0x3FFF];
        if (y == 0xD0) {
            break;
        }
        if (y > 0xE0) {
            y = y - 256;
        }
        if (line >= y and line < y + sizes[mode]) {
            if (sprite_count == 4) {
                vdp.status = vdp.status | 0x40;
                break;
            }
            const sprite = &sprites[sprite_count];
            var name: u32 = vdp.ram[(base + 2) & 0x3FFF];
            if (mode >= 2) {
                name = name & 0xFC;
            }
            const color = vdp.ram[(base + 3) & 0x3FFF];
            sprite.x = vdp.ram[(base + 1) & 0x3FFF];
            if ((color & 0x80) != 0) {
                sprite.x = sprite.x - 32;
            }
            sprite.color = color & 0x0F;
            const row: u32 = @intCast(((line - y) >> shifts[mode]) & masks[mode]);
            if ((row & 8) != 0) {
                name = name | 1;
            }
            const address = patterns | (name << 3) | (row & 7);
            sprite.pattern[0] = vdp.ram[address & 0x3FFF];
            sprite.pattern[1] = vdp.ram[(address + 0x10) & 0x3FFF];
            sprite_count = sprite_count + 1;
        }
        index = index + 1;
    }
    vdp.status = @intCast((vdp.status & 0xE0) | (index & 0x1F));
}

fn sprites_tms() void {
    const mode = vdp.registers[1] & 3;
    const sizes = [4]u32{ 8, 16, 16, 32 };
    const zoom: u5 = @intCast(mode & 1);
    for (sprites[0..sprite_count]) |sprite| {
        for (0..sizes[mode]) |column| {
            const x = sprite.x + @as(i32, @intCast(column));
            if (x < 0 or x >= 256) {
                continue;
            }
            const source: u32 = @as(u32, @intCast(column)) >> zoom;
            const bit: u3 = @intCast(7 - (source & 7));
            const pattern = sprite.pattern[(source >> 3) & 1];
            if (((pattern >> bit) & 1) == 0) {
                continue;
            }
            const below = get(x);
            if (sprite.color != 0 and (below & 0x40) == 0) {
                put(x, sprite.color | 0x50);
            }
        }
    }
}

fn pattern_color(name: u32, row: u32, column: u3) u8 {
    const address = (name << 5) | (row << 2);
    const bit: u3 = 7 - column;
    var color: u8 = 0;
    for (0..4) |plane| {
        const value = (vdp.ram[(address + plane) & 0x3FFF] >> bit) & 1;
        color = color | (value << @intCast(plane));
    }
    return color;
}

fn background_column(table: u32, column: u32, row: u32, x: i32, count: u32) void {
    const entry = table + ((column & 0x1F) << 1);
    const attribute = @as(u32, vdp.ram[entry & 0x3FFF]) | (@as(u32, vdp.ram[(entry + 1) & 0x3FFF]) << 8);
    const extra: u8 = @intCast((attribute >> 7) & 0x30);
    const flip_y = (attribute & 0x400) != 0;
    const flip_x = (attribute & 0x200) != 0;
    const source_row = if (flip_y) 7 - row else row;
    for (0..count) |index| {
        var source: u3 = @intCast(index);
        if (flip_x) {
            source = 7 - source;
        }
        put(x + @as(i32, @intCast(index)), pattern_color(attribute & 0x1FF, source_row, source) | extra);
    }
}

fn background_sms(line: u32) void {
    const scroll_mask: u32 = if (vdp.extended != 0) 256 else 224;
    const scrolled = (line + vdp.registers[9]) % scroll_mask;
    var row = scrolled & 7;
    const scroll: u32 = if ((vdp.registers[0] & 0x40) != 0 and line < 0x10) 0 else 0x100 - @as(u32, vdp.registers[8]);
    var table = vdp.name_table + ((scrolled >> 3) << 6);
    const first = scroll >> 3;
    const shift: i32 = @intCast(scroll & 7);
    var locked = false;
    var column: u32 = 0;
    if (shift != 0) {
        for (0..@intCast(8 - shift)) |x| {
            put(@intCast(x), 0);
        }
        column = 1;
    }
    for (column..32) |index| {
        const current: u32 = @intCast(index);
        if ((vdp.registers[0] & 0x80) != 0 and !locked and current >= 24) {
            locked = true;
            row = line & 7;
            table = ((@as(u32, vdp.registers[2]) << 10) & 0x3800) + ((line >> 3) << 6);
        }
        background_column(table, current + first, row, @as(i32, @intCast(current * 8)) - shift, 8);
    }
    if (shift != 0) {
        background_column(table, 32 + first, row, 256 - shift, @intCast(shift));
    }
}

fn sprites_sms(line: i32) void {
    var collision: u8 = 0;
    var count: u32 = 0;
    var width: i32 = 8;
    var height: i32 = if ((vdp.registers[1] & 0x02) != 0) 16 else 8;
    const zoomed = (vdp.registers[1] & 0x01) != 0;
    if (zoomed) {
        width = width * 2;
        height = height * 2;
    }
    const table = (@as(u32, vdp.registers[5]) << 7) & 0x3F00;
    for (0..64) |index| {
        var y: i32 = vdp.ram[table + index];
        if (vdp.extended == 0 and y == 208) {
            break;
        }
        y = y + 1;
        if (y > 240) {
            y = y - 256;
        }
        if (line < y or line >= y + height) {
            continue;
        }
        var x: i32 = vdp.ram[table + 0x80 + index * 2];
        var name: u32 = vdp.ram[table + 0x81 + index * 2];
        count = count + 1;
        if (count == 9) {
            vdp.status = vdp.status | 0x40;
            break;
        }
        if ((vdp.registers[0] & 0x08) != 0) {
            x = x - 8;
        }
        if ((vdp.registers[6] & 0x04) != 0) {
            name = name | 0x100;
        }
        if ((vdp.registers[1] & 0x02) != 0) {
            name = name & 0x1FE;
        }
        var row: u32 = @intCast(line - y);
        if (zoomed) {
            row = row >> 1;
        }
        const tile = name + (row >> 3);
        for (0..@intCast(width)) |column| {
            const position = x + @as(i32, @intCast(column));
            if (position < 0 or position >= 256) {
                continue;
            }
            const source: u32 = if (zoomed) @intCast(column >> 1) else @intCast(column);
            const color = pattern_color(tile & 0x1FF, row & 7, @intCast(source));
            if (color == 0) {
                continue;
            }
            const below = get(position);
            var result = below & 0x7F;
            if ((below & 0x40) == 0) {
                if ((below & 0x20) != 0 and (below & 0x0F) != 0) {
                    result = result | 0x40;
                } else {
                    result = color | 0x50;
                }
            }
            put(position, result);
            collision = collision | below;
        }
    }
    if ((collision & 0x40) != 0) {
        vdp.status = vdp.status | 0x20;
    }
}

fn pair(x: i32, bits: u8, colors: u8, width: u32) void {
    var foreground = colors >> 4;
    var background = colors & 0x0F;
    const border = vdp.registers[7] & 0x0F;
    if (foreground == 0) {
        foreground = border;
    }
    if (background == 0) {
        background = border;
    }
    for (0..width) |index| {
        const bit: u3 = @intCast(7 - index);
        const color = if (((bits >> bit) & 1) != 0) foreground else background;
        put(x + @as(i32, @intCast(index)), 0x10 | color);
    }
}

fn text(x: i32, bits: u8) void {
    const colors = vdp.registers[7];
    const background = colors & 0x0F;
    var foreground = colors >> 4;
    if (foreground == 0) {
        foreground = background;
    }
    for (0..6) |index| {
        const bit: u3 = @intCast(7 - index);
        const color = if (((bits >> bit) & 1) != 0) foreground else background;
        put(x + @as(i32, @intCast(index)), 0x10 | color);
    }
}

fn video_byte(address: u32) u8 {
    return vdp.ram[address & 0x3FFF];
}

fn background_tms(line: u32) void {
    const names = (@as(u32, vdp.registers[2]) << 10) & 0x3C00;
    const colors = (@as(u32, vdp.registers[3]) << 6) & 0x3FC0;
    const patterns = (@as(u32, vdp.registers[4]) << 11) & 0x3800;
    const row = line & 7;
    const third = (line & 0xC0) << 5;
    const mode = vdp.mode & 7;
    switch (mode) {
        0 => for (0..32) |column| {
            const name: u32 = video_byte(names + ((line >> 3) << 5) + @as(u32, @intCast(column)));
            pair(@intCast(column * 8), video_byte((patterns | row) + (name << 3)), video_byte(colors + (name >> 3)), 8);
        },
        1, 3 => {
            const table = if (mode == 1) names + text_counter else names + (line >> 3) * 40;
            const base = if (mode == 1) patterns | row else patterns + row + third;
            for (0..40) |column| {
                const name: u32 = video_byte(table + @as(u32, @intCast(column)));
                if (mode == 1) {
                    text(@intCast(column * 6), video_byte(base + (name << 3)));
                } else {
                    text_extended(@intCast(column * 6), video_byte(base + (name << 3)));
                }
            }
            if (mode == 1 and (vdp.line & 7) == 7) {
                text_counter = text_counter + 40;
            }
            for (240..256) |x| {
                put(@intCast(x), 0x10 | (vdp.registers[7] & 0x0F));
            }
        },
        2 => for (0..32) |column| {
            const name = @as(u32, video_byte((names | ((line & 0xF8) << 2)) + @as(u32, @intCast(column)))) << 3;
            const color = video_byte(((colors & 0x2000) | row | third) + name);
            pair(@intCast(column * 8), video_byte(((patterns & 0x2000) | row | third) + name), color, 8);
        },
        4, 6 => {
            var base = patterns + ((line >> 2) & 7);
            if (mode == 6) {
                base = base + third;
            }
            for (0..32) |column| {
                const name: u32 = video_byte(names + ((line >> 3) << 5) + @as(u32, @intCast(column)));
                pair(@intCast(column * 8), 0xF0, video_byte(base + (name << 3)), 8);
            }
        },
        else => for (0..40) |column| {
            text(@intCast(column * 6), 0xF0);
        },
    }
}

fn text_extended(x: i32, bits: u8) void {
    const colors = vdp.registers[7];
    const background = colors & 0x0F;
    const foreground = colors >> 4;
    for (0..6) |index| {
        const bit: u3 = @intCast(7 - index);
        const color = if (((bits >> bit) & 1) != 0) foreground else background;
        put(x + @as(i32, @intCast(index)), 0x10 | color);
    }
}

fn color_of(index: u32) u32 {
    const entry: u32 = if ((vdp.registers[0] & 0x04) == 0) tms_colors[index & 0x0F] else vdp.palette[index];
    const red = (entry & 3) * 85;
    const green = ((entry >> 2) & 3) * 85;
    const blue = ((entry >> 4) & 3) * 85;
    return (red << 16) | (green << 8) | blue;
}

fn output_line(row: u32) void {
    var colors: [32]u32 = undefined;
    for (0..32) |index| {
        colors[index] = color_of(@intCast(index));
    }
    const start = row * WIDTH;
    for (0..WIDTH) |x| {
        video[start + x] = colors[line_buffer[MARGIN + x] & 0x1F];
    }
}

fn fill_backdrop() void {
    @memset(&line_buffer, backdrop());
}

fn output_row(line: u32, lines: u32) u32 {
    const border: u32 = switch (vdp.extended) {
        0 => 24,
        1 => 8,
        else => 0,
    };
    const visible = HEIGHT - border * 2;
    if (line < visible + border) {
        return border + line;
    }
    if (border != 0 and line >= lines - border) {
        return line - (lines - border);
    }
    return HEIGHT;
}

pub fn render_line(line: u32, lines: u32) void {
    const row = output_row(line, lines);
    if (line >= vdp.height) {
        if (row < HEIGHT) {
            fill_backdrop();
            output_line(row);
        }
        return;
    }
    if ((vdp.registers[1] & 0x40) == 0) {
        fill_backdrop();
    } else {
        if ((vdp.mode & 8) != 0) {
            background_sms(line);
            sprites_sms(@intCast(line));
        } else {
            background_tms(line);
            sprites_tms();
        }
        if ((vdp.registers[0] & 0x20) != 0) {
            @memset(line_buffer[MARGIN .. MARGIN + 8], backdrop());
        }
    }
    if (row < HEIGHT) {
        output_line(row);
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &video,
        &text_counter,
        &line_buffer,
        &sprites,
        &sprite_count,
    });
}
