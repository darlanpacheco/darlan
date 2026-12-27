const events = @import("events.zig");
const irq = @import("irq.zig");
const timer = @import("timer.zig");
const raster = @import("raster.zig");
const upscale = @import("upscale.zig");

pub const MAX_WIDTH = 700;
pub const MAX_HEIGHT = 480;
const CLOCK_RATIO = 103896;
const VISIBLE_START = 520;
const VISIBLE_WIDTH = 2800;
const LINES = 240;
const FIRST_LINE = 16;

const Command = enum { none, polyline, quad, fb_write, fb_read };

const dot_ratios = [5]u32{ 10, 8, 5, 4, 7 };

pub var pixels: [MAX_WIDTH * MAX_HEIGHT]u32 = @splat(0);
pub var width: u32 = 350;
pub var height: u32 = LINES;

var fifo: [32]u32 = @splat(0);
var fifo_read: u32 = 0;
var fifo_count: u32 = 0;
var command: Command = .none;
var command_code: u32 = 0;
var quad_vertices: [3]raster.Vertex = @splat(.{});
var previous_point: raster.Point = .{};
var read_buffer: u32 = 0;
var read_buffer_extra: u32 = 0;
var irq_pending = false;
var dma_control: u32 = 0;
var transfer_x: u32 = 0;
var transfer_y: u32 = 0;
var transfer_width: u32 = 0;
var transfer_height: u32 = 0;
var cursor_x: u32 = 0;
var cursor_y: u32 = 0;
var semi: i32 = 0;
var window_width: u32 = 0;
var window_height: u32 = 0;
var window_x: u32 = 0;
var window_y: u32 = 0;
var texture_disable = false;
var texture_disable_allowed = false;
var display_x: u32 = 0;
var display_y: u32 = 0;
var horizontal_start: i32 = 0;
var horizontal_end: i32 = 0;
var vertical_start: u32 = 0;
var vertical_end: u32 = 0;
var display_mode: u32 = 0;
var display_off = true;
var phase_change: i32 = 0;
var in_vblank = true;
var line_zero_reached = false;
var field: u32 = 0;
var field_readout: u32 = 0;
var line_offset: u32 = 0;
var line_readout: u32 = 0;
var clock_counter: u64 = 0;
var lines_per_field: u32 = 263;
var scanline: u32 = 0;
var dot_counter: u32 = 0;
var line_counter: i32 = 3212;
var line_phase: u32 = 0;
var last_timestamp: i32 = 0;

pub fn power() void {
    raster.power();
    raster.time = 0;
    pixels = @splat(0);
    width = 350;
    height = LINES;
    fifo_read = 0;
    fifo_count = 0;
    command = .none;
    read_buffer = 0;
    read_buffer_extra = 0;
    transfer_x = 0;
    transfer_y = 0;
    transfer_width = 0;
    transfer_height = 0;
    cursor_x = 0;
    cursor_y = 0;
    display_off = true;
    line_offset = 0;
    line_readout = 0;
    in_vblank = true;
    lines_per_field = 263;
    scanline = 0;
    field = 0;
    field_readout = 0;
    phase_change = 0;
    dot_counter = 0;
    clock_counter = 0;
    line_counter = 3412 - 200;
    line_phase = 0;
    last_timestamp = 0;
    line_zero_reached = false;
    soft_reset();
    irq.set(irq.VBLANK, in_vblank);
    timer.set_vblank(in_vblank);
}

fn soft_reset() void {
    irq_pending = false;
    irq.set(irq.GPU, false);
    raster.invalidate();
    dma_control = 0;
    raster.time = @max(raster.time, 0);
    fifo_read = 0;
    fifo_count = 0;
    read_buffer_extra = 0;
    command = .none;
    display_off = true;
    display_x = 0;
    display_y = 0;
    display_mode = 0;
    horizontal_start = 0x200;
    horizontal_end = 0xc00;
    vertical_start = 0x10;
    vertical_end = 0x100;
    raster.page_x = 0;
    raster.page_y = 0;
    raster.sprite_flip = 0;
    semi = 0;
    raster.texture_mode = 0;
    raster.dithering = false;
    raster.draw_to_display = false;
    window_width = 0;
    window_height = 0;
    window_x = 0;
    window_y = 0;
    update_window();
    raster.clip_x0 = 0;
    raster.clip_y0 = 0;
    raster.clip_x1 = 0;
    raster.clip_y1 = 0;
    raster.offset_x = 0;
    raster.offset_y = 0;
    raster.mask_set = 0;
    raster.mask_eval = 0;
    texture_disable = false;
    texture_disable_allowed = false;
}

pub fn reset_time() void {
    last_timestamp = 0;
}

pub fn start_frame() void {
    line_zero_reached = false;
}

fn update_window() void {
    raster.window_and_x = ~(window_width << 3);
    raster.window_add_x = ((window_x & window_width) << 3) + (raster.page_x << @intCast(2 - @min(2, raster.texture_mode)));
    raster.window_and_y = ~(window_height << 3);
    raster.window_add_y = ((window_y & window_height) << 3) + raster.page_y;
}

fn update_line_skip() void {
    raster.skip_line = if (display_mode & 0x24 == 0x24) (display_y + field_readout) & 1 else 2;
}

fn pop() u32 {
    const value = fifo[fifo_read];
    fifo_read = (fifo_read + 1) & 31;
    fifo_count = fifo_count - 1;
    return value;
}

fn length(code: u32) u32 {
    const textured: u32 = (code >> 2) & 1;
    const gouraud: u32 = (code >> 4) & 1;
    return switch (code >> 5) {
        0 => if (code == 0x02) 3 else 1,
        1 => 1 + 3 * (1 + textured + gouraud) - gouraud,
        2 => 3 + gouraud,
        3 => 2 + textured + @as(u32, if (code & 0x18 != 0) 0 else 1),
        4 => 4,
        5, 6 => 3,
        else => 1,
    };
}

fn ready_length(code: u32) u32 {
    const textured: u32 = (code >> 2) & 1;
    return switch (code >> 5) {
        0 => if (code == 0x01) 2 else if (code == 0x02) 3 else 1,
        3 => 2 | textured | @as(u32, if (code & 0x18 != 0) 0 else 1),
        4, 5, 6 => 2,
        7 => if (code == 0xe1 or code == 0xe2 or code == 0xe6) 2 else 1,
        else => 1,
    };
}

fn immediate(code: u32) bool {
    return switch (code) {
        0x01, 0x02 => false,
        0x1f => false,
        0x00, 0x03...0x1e => true,
        0x20...0xdf => false,
        0xe3, 0xe4, 0xe5 => true,
        0xe1, 0xe2, 0xe6 => false,
        else => true,
    };
}

fn process() void {
    if (fifo_count == 0) {
        return;
    }
    switch (command) {
        .fb_read => return,
        .fb_write => {
            var data = pop();
            for (0..2) |_| {
                const pixel = &raster.vram[cursor_y & 511][cursor_x & 1023];
                if (pixel.* & raster.mask_eval == 0) {
                    pixel.* = @as(u16, @truncate(data)) | raster.mask_set;
                    upscale.block(cursor_x, cursor_y, pixel.*);
                }
                cursor_x = cursor_x + 1;
                if (cursor_x == transfer_x + transfer_width) {
                    cursor_x = transfer_x;
                    cursor_y = cursor_y + 1;
                    if (cursor_y == transfer_y + transfer_height) {
                        command = .none;
                        break;
                    }
                }
                data = data >> 16;
            }
            return;
        },
        .quad => {
            if (raster.time < 0) {
                return;
            }
            const code = command_code;
            const count: u32 = 1 + ((code >> 2) & 1) + ((code >> 4) & 1);
            var words: [16]u32 = @splat(0);
            if (fifo_count >= count) {
                for (0..count) |i| {
                    words[i] = pop();
                }
                polygon(code, &words);
            }
            return;
        },
        .polyline => {
            if (raster.time < 0) {
                return;
            }
            const count: u32 = 1 + ((command_code >> 4) & 1);
            if (fifo[fifo_read] & 0xf000f000 == 0x50005000) {
                _ = pop();
                command = .none;
                return;
            }
            var words: [16]u32 = @splat(0);
            if (fifo_count >= count) {
                for (0..count) |i| {
                    words[i] = pop();
                }
                line_command(command_code, &words);
            }
            return;
        },
        .none => {},
    }
    const code = fifo[fifo_read] >> 24;
    if (raster.time < 0 and !immediate(code)) {
        return;
    }
    const count = length(code);
    if (fifo_count < count) {
        return;
    }
    var words: [16]u32 = @splat(0);
    for (0..count) |i| {
        words[i] = pop();
    }
    if (!immediate(code)) {
        raster.time = raster.time - 2;
    }
    execute(code, &words);
}

fn execute(code: u32, words: *const [16]u32) void {
    switch (code >> 5) {
        1 => {
            if (code & 0x4 != 0) {
                set_page(words[4 + ((code >> 4) & 1)] >> 16);
            }
            polygon(code, words);
        },
        2 => line_command(code, words),
        3 => sprite_command(code, words),
        4 => copy(words),
        5 => begin_write(words),
        6 => begin_read(words),
        else => setting(code, words),
    }
}

fn setting(code: u32, words: *const [16]u32) void {
    const word = words[0];
    switch (code) {
        0x01 => raster.invalidate(),
        0x02 => fill(words),
        0x1f => {
            irq_pending = true;
            irq.set(irq.GPU, true);
        },
        0xe1 => {
            set_page(word);
            raster.sprite_flip = word & 0x3000;
            raster.dithering = (word >> 9) & 1 != 0;
            raster.draw_to_display = (word >> 10) & 1 != 0;
        },
        0xe2 => {
            window_width = word & 0x1f;
            window_height = (word >> 5) & 0x1f;
            window_x = (word >> 10) & 0x1f;
            window_y = (word >> 15) & 0x1f;
            update_window();
        },
        0xe3 => {
            raster.clip_x0 = @intCast(word & 1023);
            raster.clip_y0 = @intCast((word >> 10) & 1023);
        },
        0xe4 => {
            raster.clip_x1 = @intCast(word & 1023);
            raster.clip_y1 = @intCast((word >> 10) & 1023);
        },
        0xe5 => {
            raster.offset_x = sign11(word);
            raster.offset_y = sign11(word >> 11);
        },
        0xe6 => {
            raster.mask_set = if (word & 1 != 0) 0x8000 else 0;
            raster.mask_eval = if (word & 2 != 0) 0x8000 else 0;
        },
        else => {},
    }
}

fn sign11(value: u32) i32 {
    return @as(i11, @bitCast(@as(u11, @truncate(value))));
}

fn set_page(word: u32) void {
    const new_x = (word & 0xf) * 64;
    const new_y = (word & 0x10) * 16;
    const new_mode = (word >> 7) & 0x3;
    semi = @intCast((word >> 5) & 0x3);
    if ((new_mode == 0) != (raster.texture_mode == 0) or new_x != raster.page_x or new_y != raster.page_y) {
        raster.invalidate_texture();
    }
    if (texture_disable_allowed) {
        const disable = (word >> 11) & 1 != 0;
        if (disable != texture_disable) {
            raster.invalidate_texture();
        }
        texture_disable = disable;
    }
    raster.page_x = new_x;
    raster.page_y = new_y;
    raster.texture_mode = new_mode;
    update_window();
}

fn style_of(code: u32, gouraud: bool) raster.Style {
    const textured = code & 0x4 != 0;
    return .{
        .gouraud = gouraud,
        .textured = textured,
        .blend = if (code & 0x2 != 0) semi else -1,
        .modulate = textured and code & 0x1 == 0,
    };
}

fn color_of(word: u32, vertex: *raster.Vertex) void {
    vertex.r = @intCast(word & 0xff);
    vertex.g = @intCast((word >> 8) & 0xff);
    vertex.b = @intCast((word >> 16) & 0xff);
}

fn polygon(code: u32, words: *const [16]u32) void {
    const quad = code & 0x8 != 0;
    const textured = code & 0x4 != 0;
    const gouraud = code & 0x10 != 0;
    var vertices: [3]raster.Vertex = @splat(.{});
    var at: u32 = 0;
    var first: u32 = 0;
    raster.time = raster.time - @as(i32, if (quad and command == .quad) 28 + 18 else 64 + 18);
    if (gouraud and textured) {
        raster.time = raster.time - 150 * 3;
    } else if (gouraud) {
        raster.time = raster.time - 96 * 3;
    } else if (textured) {
        raster.time = raster.time - 60 * 3;
    }
    if (quad and command == .quad) {
        vertices[0] = quad_vertices[1];
        vertices[1] = quad_vertices[2];
        first = 2;
    }
    for (first..3) |i| {
        if (i == 0 or gouraud) {
            color_of(words[at], &vertices[i]);
            at = at + 1;
        } else {
            vertices[i].r = vertices[0].r;
            vertices[i].g = vertices[0].g;
            vertices[i].b = vertices[0].b;
        }
        vertices[i].x = sign11(words[at]) + raster.offset_x;
        vertices[i].y = sign11(words[at] >> 16) + raster.offset_y;
        at = at + 1;
        if (textured) {
            vertices[i].u = @intCast(words[at] & 0xff);
            vertices[i].v = @intCast((words[at] >> 8) & 0xff);
            if (i == 0) {
                raster.load_clut((words[at] >> 16) & 0xffff, raster.texture_mode);
            }
            at = at + 1;
        }
    }
    if (quad) {
        if (command == .quad) {
            command = .none;
        } else {
            command = .quad;
            command_code = code;
            quad_vertices = vertices;
        }
    }
    raster.triangle(style_of(code, gouraud), vertices);
}

fn line_command(code: u32, words: *const [16]u32) void {
    const polyline = code & 0x8 != 0;
    const gouraud = code & 0x10 != 0;
    var from = raster.Point{};
    var to = raster.Point{};
    var at: u32 = 0;
    raster.time = raster.time - 16;
    if (polyline and command == .polyline) {
        from = previous_point;
    } else {
        point_color(words[at], &from);
        at = at + 1;
        from.x = sign11(words[at]) + raster.offset_x;
        from.y = sign11(words[at] >> 16) + raster.offset_y;
        at = at + 1;
    }
    if (gouraud) {
        point_color(words[at], &to);
        at = at + 1;
    } else {
        to.r = from.r;
        to.g = from.g;
        to.b = from.b;
    }
    to.x = sign11(words[at]) + raster.offset_x;
    to.y = sign11(words[at] >> 16) + raster.offset_y;
    if (polyline) {
        previous_point = to;
        if (command != .polyline) {
            command = .polyline;
            command_code = code;
        }
    }
    var style = style_of(code, gouraud);
    style.textured = false;
    raster.line(style, from, to);
}

fn point_color(word: u32, point: *raster.Point) void {
    point.r = @intCast(word & 0xff);
    point.g = @intCast((word >> 8) & 0xff);
    point.b = @intCast((word >> 16) & 0xff);
}

fn sprite_command(code: u32, words: *const [16]u32) void {
    const textured = code & 0x4 != 0;
    var u: u32 = 0;
    var v: u32 = 0;
    var w: i32 = 0;
    var h: i32 = 0;
    var at: u32 = 2;
    raster.time = raster.time - 16;
    const color = words[0] & 0x00ffffff;
    var x = sign11(words[1]);
    var y = sign11(words[1] >> 16);
    if (textured) {
        u = words[at] & 0xff;
        v = (words[at] >> 8) & 0xff;
        raster.load_clut((words[at] >> 16) & 0xffff, raster.texture_mode);
        at = at + 1;
    }
    switch ((code >> 3) & 0x3) {
        0 => {
            w = @intCast(words[at] & 0x3ff);
            h = @intCast((words[at] >> 16) & 0x1ff);
        },
        1 => {
            w = 1;
            h = 1;
        },
        2 => {
            w = 8;
            h = 8;
        },
        else => {
            w = 16;
            h = 16;
        },
    }
    x = sign11(@bitCast(x + raster.offset_x));
    y = sign11(@bitCast(y + raster.offset_y));
    var style = style_of(code, false);
    if (color == 0x808080) {
        style.modulate = false;
    }
    raster.sprite(style, x, y, w, h, u, v, color);
}

fn fill(words: *const [16]u32) void {
    const r = words[0] & 0xff;
    const g = (words[0] >> 8) & 0xff;
    const b = (words[0] >> 16) & 0xff;
    const value: u16 = @truncate((r >> 3) | ((g >> 3) << 5) | ((b >> 3) << 10));
    const x = words[1] & 0x3f0;
    const y = (words[1] >> 16) & 0x3ff;
    const w = ((words[2] & 0x3ff) + 0xf) & ~@as(u32, 0xf);
    const h = (words[2] >> 16) & 0x1ff;
    raster.time = raster.time - 46;
    for (0..h) |row| {
        const at_y = (@as(u32, @intCast(row)) + y) & 511;
        if (raster.skips(@intCast(at_y))) {
            continue;
        }
        raster.time = raster.time - @as(i32, @intCast((w >> 3) + 9));
        for (0..w) |column| {
            raster.vram[at_y][(column + x) & 1023] = value;
            upscale.block(@intCast((column + x) & 1023), at_y, value);
        }
    }
}

fn copy(words: *const [16]u32) void {
    const source_x = words[1] & 0x3ff;
    const source_y = (words[1] >> 16) & 0x3ff;
    const target_x = words[2] & 0x3ff;
    const target_y = (words[2] >> 16) & 0x3ff;
    var w = words[3] & 0x3ff;
    var h = (words[3] >> 16) & 0x1ff;
    if (w == 0) {
        w = 0x400;
    }
    if (h == 0) {
        h = 0x200;
    }
    raster.invalidate_texture();
    raster.time = raster.time - @as(i32, @intCast(w * h * 2));
    for (0..h) |row| {
        const sy = (row + source_y) & 511;
        const dy = (row + target_y) & 511;
        for (0..(w + 127) / 128) |chunk| {
            const start = chunk * 128;
            const count = @min(w - start, 128);
            var buffer: [128]u16 = undefined;
            for (0..count) |i| {
                buffer[i] = raster.vram[sy][(start + i + source_x) & 1023];
            }
            for (0..count) |i| {
                const pixel = &raster.vram[dy][(start + i + target_x) & 1023];
                if (pixel.* & raster.mask_eval == 0) {
                    pixel.* = buffer[i] | raster.mask_set;
                    upscale.copy(@intCast((start + i + source_x) & 1023), @intCast(sy), @intCast((start + i + target_x) & 1023), @intCast(dy));
                }
            }
        }
    }
}

fn begin_transfer(words: *const [16]u32) void {
    transfer_x = words[1] & 0x3ff;
    transfer_y = (words[1] >> 16) & 0x3ff;
    transfer_width = words[2] & 0x3ff;
    if (transfer_width == 0) {
        transfer_width = 0x400;
    }
    cursor_x = transfer_x;
    cursor_y = transfer_y;
    raster.invalidate_texture();
}

fn begin_write(words: *const [16]u32) void {
    begin_transfer(words);
    transfer_height = (words[2] >> 16) & 0x1ff;
    if (transfer_height == 0) {
        transfer_height = 0x200;
    }
    command = .fb_write;
}

fn begin_read(words: *const [16]u32) void {
    begin_transfer(words);
    transfer_height = (words[2] >> 16) & 0x3ff;
    if (transfer_height > 0x200) {
        transfer_height = transfer_height & 0x1ff;
    }
    if (transfer_height != 0) {
        command = .fb_read;
    }
}

fn push(data: u32) void {
    if (fifo_count >= 0x10 and (command != .none or fifo_count - 0x10 >= ready_length(fifo[fifo_read] >> 24))) {
        return;
    }
    if (fifo_count < 32) {
        fifo[(fifo_read + fifo_count) & 31] = data;
        fifo_count = fifo_count + 1;
    }
    process();
}

pub fn write(timestamp: i32, address: u32, value: u32) void {
    _ = timestamp;
    const data = value << @intCast((address & 3) * 8);
    if (address & 4 == 0) {
        push(data);
        return;
    }
    const argument = data & 0x00ffffff;
    switch (data >> 24) {
        0x00 => soft_reset(),
        0x01 => {
            raster.time = @max(raster.time, 0);
            fifo_read = 0;
            fifo_count = 0;
            command = .none;
        },
        0x02 => {
            irq_pending = false;
            irq.set(irq.GPU, false);
        },
        0x03 => display_off = argument & 1 != 0,
        0x04 => dma_control = argument & 0x3,
        0x05 => {
            display_x = argument & 0x3fe;
            display_y = (argument >> 10) & 0x1ff;
        },
        0x06 => {
            horizontal_start = @intCast(argument & 0xfff);
            horizontal_end = @intCast((argument >> 12) & 0xfff);
        },
        0x07 => {
            vertical_start = argument & 0x3ff;
            vertical_end = (argument >> 10) & 0x3ff;
        },
        0x08 => display_mode = argument & 0xff,
        0x09 => texture_disable_allowed = argument & 1 != 0,
        0x10 => information(argument & 0xf),
        else => {},
    }
    update_line_skip();
}

fn information(which: u32) void {
    const top = read_buffer_extra;
    switch (which) {
        0x2 => read_buffer_extra = (top & 0xfff00000) | window_width | (window_height << 5) | (window_x << 10) | (window_y << 15),
        0x3 => read_buffer_extra = (top & 0xfff00000) | @as(u32, @bitCast((raster.clip_y0 << 10) | raster.clip_x0)),
        0x4 => read_buffer_extra = (top & 0xfff00000) | @as(u32, @bitCast((raster.clip_y1 << 10) | raster.clip_x1)),
        0x5 => read_buffer_extra = (top & 0xffc00000) | @as(u32, @bitCast((raster.offset_x & 2047) | ((raster.offset_y & 2047) << 11))),
        0x7 => read_buffer_extra = 2,
        0x8 => read_buffer_extra = 0,
        else => return,
    }
    read_buffer = read_buffer_extra;
}

pub fn write_dma(value: u32, address: u32) void {
    _ = address;
    push(value);
}

fn read_data() u32 {
    if (command != .fb_read) {
        return read_buffer;
    }
    read_buffer_extra = 0;
    for (0..2) |i| {
        read_buffer_extra = read_buffer_extra | (@as(u32, raster.vram[cursor_y & 511][cursor_x & 1023]) << @intCast(i * 16));
        cursor_x = cursor_x + 1;
        if (cursor_x == transfer_x + transfer_width) {
            if (cursor_y + 1 == transfer_y + transfer_height) {
                command = .none;
            } else {
                cursor_y = cursor_y + 1;
                cursor_x = transfer_x;
            }
        }
    }
    return read_buffer_extra;
}

pub fn read_dma() u32 {
    return read_data();
}

fn ready() bool {
    if (command == .polyline or command == .quad) {
        return false;
    }
    if (fifo_count == 0) {
        return true;
    }
    if (command == .fb_read or command == .fb_write) {
        return false;
    }
    return fifo_count < ready_length(fifo[fifo_read] >> 24);
}

pub fn dma_can_write() bool {
    return ready();
}

fn status() u32 {
    var value = (((display_mode << 1) & 0x7f) | ((display_mode >> 6) & 1)) << 16;
    value = value | ((display_mode & 0x80) << 7) | (dma_control << 29) | ((line_readout & 1) << 31);
    value = value | ((field ^ 1) << 13);
    if (dma_control & 0x2 != 0) {
        value = value | (1 << 25);
    }
    value = value | (@as(u32, @intFromBool(irq_pending)) << 24) | (@as(u32, @intFromBool(display_off)) << 23);
    if (command == .none and raster.time >= 0 and fifo_count == 0) {
        value = value | (1 << 26);
    }
    if (command == .fb_read) {
        value = value | (1 << 27);
    }
    value = value | (@as(u32, @intFromBool(ready())) << 28);
    value = value | (raster.page_x >> 6) | (raster.page_y >> 4) | (@as(u32, @intCast(semi)) << 5) | (raster.texture_mode << 7);
    value = value | (@as(u32, @intFromBool(raster.dithering)) << 9) | (@as(u32, @intFromBool(raster.draw_to_display)) << 10);
    if (raster.mask_set != 0) {
        value = value | (1 << 11);
    }
    if (raster.mask_eval != 0) {
        value = value | (1 << 12);
    }
    return value | (@as(u32, @intFromBool(texture_disable)) << 15);
}

pub fn read(timestamp: i32, address: u32) u32 {
    _ = timestamp;
    const value = if (address & 4 != 0) status() else read_data();
    return value >> @intCast((address & 3) * 8);
}

fn expand(value: u32) u32 {
    return ((value & 0x1f) << 19) | ((value & 0x3e0) << 6) | ((value & 0x7c00) >> 7);
}

fn draw_line() void {
    const mode = if (display_mode & 0x40 != 0) 4 else display_mode & 0x3;
    const ratio = dot_ratios[mode];
    const line_width = VISIBLE_WIDTH / ratio;
    const interlaced = (display_mode >> 5) & 1;
    const row = ((scanline - FIRST_LINE) << @intCast(interlaced)) + (field & interlaced);
    const target = pixels[row * MAX_WIDTH ..][0..MAX_WIDTH];
    const divisor: i32 = @intCast(ratio);
    var x_start = @divTrunc(horizontal_start, divisor);
    var x_end = @divTrunc(@max(horizontal_end, horizontal_start), divisor);
    var fb_x: i32 = @intCast(display_x * 2);
    const origin = @divTrunc(@as(i32, VISIBLE_START), divisor) - 7;
    x_start = x_start - origin;
    x_end = x_end - origin;
    if (x_start < 0) {
        fb_x = fb_x - x_start * @as(i32, if (display_mode & 0x10 != 0) 3 else 2);
        fb_x = fb_x & 0x7ff;
        x_start = 0;
    }
    x_end = @min(x_end, @as(i32, @intCast(line_width)));
    if (in_vblank or display_off) {
        x_start = 0;
        x_end = 0;
    }
    width = line_width;
    height = @as(u32, LINES) << @intCast(interlaced);
    const first: u32 = @intCast(@min(x_start, @as(i32, @intCast(line_width))));
    const last: u32 = @intCast(@max(x_end, @as(i32, @intCast(first))));
    const source = &raster.vram[line_readout];
    @memset(target[0..first], 0);
    var at: u32 = @intCast(fb_x);
    if (display_mode & 0x10 != 0) {
        for (first..last) |x| {
            var color = @as(u32, source[(at >> 1) & 1023]) | (@as(u32, source[((at >> 1) + 1) & 1023]) << 16);
            color = color >> @intCast((at & 1) * 8);
            target[x] = ((color & 0xff) << 16) | (color & 0xff00) | ((color >> 16) & 0xff);
            at = (at + 3) & 0x7ff;
        }
    } else {
        for (first..last) |x| {
            target[x] = expand(source[(at >> 1) & 1023]);
            at = (at + 2) & 0x7ff;
        }
    }
    @memset(target[last..line_width], 0);
    if (upscale.scale > 1) {
        upscale.scanout(@intCast(row), target, first, last, line_width, @intCast(fb_x), line_readout, display_mode & 0x10 != 0);
    }
}

fn advance_line() void {
    line_counter = if (display_mode & 0x08 != 0) 3405 - 200 else 3412 + phase_change - 200;
    scanline = (scanline + 1) % lines_per_field;
    phase_change = phase_change ^ 1;
    if (line_zero_reached and (scanline == 256 or scanline == lines_per_field - 1)) {
        events.stop_frame();
    }
    if (scanline == lines_per_field - 1) {
        field = if (display_mode & 0x20 != 0) field ^ 1 else 0;
    }
    if (scanline == 0) {
        line_zero_reached = true;
        const total: u32 = if (display_mode & 0x08 != 0) 313 else 263;
        if (display_mode & 0x20 != 0) {
            lines_per_field = total - field;
        } else {
            field = 0;
            lines_per_field = if (display_mode & 0x08 != 0) 314 else 263;
        }
    }
    if (scanline == vertical_end and !in_vblank) {
        if (line_zero_reached and scanline >= 232) {
            events.stop_frame();
        }
        in_vblank = true;
        line_offset = 0;
        field_readout = if (display_mode & 0x24 == 0x24) field ^ 1 else 0;
    }
    if (scanline == vertical_start and in_vblank) {
        in_vblank = false;
    }
    irq.set(irq.VBLANK, in_vblank);
    timer.set_vblank(in_vblank);
    if (display_mode & 0x24 == 0x24) {
        line_readout = (display_y + (line_offset << 1) + (if (in_vblank) 0 else field_readout)) & 0x1ff;
    } else {
        line_readout = (display_y + line_offset) & 0x1ff;
    }
    update_line_skip();
    if (scanline >= FIRST_LINE and scanline < FIRST_LINE + LINES) {
        draw_line();
    }
    if (!in_vblank) {
        line_offset = (line_offset + 1) & 0x1ff;
    }
}

pub fn update(timestamp: i32) i32 {
    const clocks = timestamp - last_timestamp;
    if (clocks > 0) {
        raster.time = @min(256, raster.time +| (clocks << 1));
        process();
        clock_counter = clock_counter + @as(u64, @intCast(clocks)) * CLOCK_RATIO;
        var remaining: i32 = @intCast(clock_counter >> 16);
        clock_counter = clock_counter & 0xffff;
        for (0..4096) |_| {
            if (remaining <= 0) {
                break;
            }
            const chunk = @min(remaining, line_counter);
            remaining = remaining - chunk;
            line_counter = line_counter - chunk;
            dot_counter = dot_counter + @as(u32, @intCast(chunk));
            const ratio = dot_ratios[display_mode & 0x3];
            const dots = dot_counter / ratio;
            dot_counter = dot_counter - dots * ratio;
            timer.add_dot_clocks(dots);
            if (line_counter == 0) {
                events.set(events.TIMER, timer.update(timestamp));
                line_phase = line_phase ^ 1;
                if (line_phase != 0) {
                    timer.set_hretrace(true);
                    line_counter = 200;
                    timer.clock_hretrace();
                } else {
                    timer.set_hretrace(false);
                    advance_line();
                }
                events.set(events.TIMER, timer.update(timestamp));
            }
        }
    }
    last_timestamp = timestamp;
    const wanted = (@as(i64, line_counter) << 16) - @as(i64, @intCast(clock_counter)) + CLOCK_RATIO - 1;
    const next: i32 = @intCast(@max(1, @min(128, @divTrunc(wanted, CLOCK_RATIO))));
    return timestamp + next;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &pixels,
        &width,
        &height,
        &fifo,
        &fifo_read,
        &fifo_count,
        &command,
        &command_code,
        &quad_vertices,
        &previous_point,
        &read_buffer,
        &read_buffer_extra,
        &irq_pending,
        &dma_control,
        &transfer_x,
        &transfer_y,
        &transfer_width,
        &transfer_height,
        &cursor_x,
        &cursor_y,
        &semi,
        &window_width,
        &window_height,
        &window_x,
        &window_y,
        &texture_disable,
        &texture_disable_allowed,
        &display_x,
        &display_y,
        &horizontal_start,
        &horizontal_end,
        &vertical_start,
        &vertical_end,
        &display_mode,
        &display_off,
        &phase_change,
        &in_vblank,
        &line_zero_reached,
        &field,
        &field_readout,
        &line_offset,
        &line_readout,
        &clock_counter,
        &lines_per_field,
        &scanline,
        &dot_counter,
        &line_counter,
        &line_phase,
        &last_timestamp,
    });
}
