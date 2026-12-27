const std = @import("std");
const cart = @import("cart.zig");
const cpu = @import("cpu/x86_64/m6502.zig");
const machine = @import("machine.zig");
const mmc5 = @import("mmc5.zig");
const palette = @import("palette.zig");

pub const WIDTH: u32 = 256;
pub const HEIGHT: u32 = 240;

pub var video: [WIDTH * HEIGHT]u32 = @splat(0);
var colors: [512]u32 = @splat(0);

var control: u8 = 0;
var mask: u8 = 0;
var status: u8 = 0;
var oam_address: u8 = 0;
var oam_start: u8 = 0;
var latch: u8 = 0;
var buffer: u8 = 0;
var toggle = false;
var fine_x: u8 = 0;
var temp: u16 = 0;
var address: u16 = 0;
var palette_ram: [32]u8 = @splat(0);
var oam: [256]u8 = @splat(0);

pub var scanline: i32 = 0;
var line_origin: i64 = 0;
var drawing = false;
var first_pixel: u32 = 0;
var busy = false;
var dead = true;
var odd = false;

const Sprite = struct {
    low: u8,
    high: u8,
    attributes: u8,
    x: u8,
};

var sprites: [8]Sprite = undefined;
var sprite_count: u32 = 0;
var sprite_zero_loaded = false;
var sprite_line: [264]u8 = @splat(0x80);
var hit_x: u32 = 0x100;
var hit_data: u8 = 0;

var line: [256]u8 = @splat(0);
var emphasis: [256]u8 = @splat(0);

var name_byte: u8 = 0;
var extended_byte: u8 = 0;
var shift_low: u32 = 0;
var shift_high: u32 = 0;
var attribute_latch: u32 = 0;
var split_x: u32 = 0;
var split_y: u32 = 0;
var split_change: i32 = 0;

const red_gain = [8]f32{ 1, 1.239, 0.794, 1.019, 0.905, 1.023, 0.741, 0.75 };
const green_gain = [8]f32{ 1, 0.915, 1.086, 0.98, 1.026, 0.908, 0.987, 0.75 };
const blue_gain = [8]f32{ 1, 0.743, 0.882, 0.653, 1.277, 0.979, 0.101, 0.75 };

fn scaled(value: u32, gain: f32) u32 {
    const result: u32 = @intFromFloat(@as(f32, @floatFromInt(value)) * gain);
    return @min(result, 255);
}

fn build_colors() void {
    for (0..512) |i| {
        const base = palette.colors[i & 63];
        const tint = i >> 6;
        const red = scaled((base >> 16) & 0xff, red_gain[tint]);
        const green = scaled((base >> 8) & 0xff, green_gain[tint]);
        const blue = scaled(base & 0xff, blue_gain[tint]);
        colors[i] = (red << 16) | (green << 8) | blue;
    }
}

pub fn reset() void {
    buffer = 0;
    control = 0;
    mask = 0;
    status = 0;
    oam_address = 0;
    oam_start = 0;
    latch = 0;
    address = 0;
    temp = 0;
    fine_x = 0;
    toggle = false;
    dead = true;
    odd = false;
}

pub fn power() void {
    build_colors();
    palette_ram = @splat(0);
    oam = @splat(0);
    video = @splat(0);
    sprite_count = 0;
    sprite_zero_loaded = false;
    sprite_line = @splat(0x80);
    hit_x = 0x100;
    scanline = 0;
    drawing = false;
    reset();
}

pub fn rendering() bool {
    return mask & 0x18 != 0;
}

pub fn control_value() u8 {
    return control;
}

fn hook(addr: u32) void {
    machine.ppu_fetch(addr);
}

fn pattern(addr: u32) u8 {
    return cart.chr_pages[(addr >> 10) & 7][addr & 0x3ff];
}

fn name_read(addr: u32) u8 {
    return cart.nt_pages[(addr >> 10) & 3][addr & 0x3ff];
}

fn increment_y() void {
    var value = address;
    if (value & 0x7000 == 0x7000) {
        value = value ^ 0x7000;
        if (value & 0x3e0 == 0x3a0) {
            value = value ^ 0x3a0;
            value = value ^ 0x800;
        } else if (value & 0x3e0 == 0x3e0) {
            value = value ^ 0x3e0;
        } else {
            value = value +% 0x20;
        }
    } else {
        value = value +% 0x1000;
    }
    address = value;
}

fn increment_x() void {
    if (address & 0x1f == 0x1f) {
        address = address ^ 0x41f;
    } else {
        address = address +% 1;
    }
}

fn copy_x() void {
    address = (address & 0xfbe0) | (temp & 0x041f);
}

fn split_active() bool {
    if (!mmc5.active or mmc5.split_mode & 0x80 == 0 or mmc5.chr_mode > 1) {
        return false;
    }
    const right = mmc5.split_mode & 0x40 != 0;
    return (split_change <= 0 and right) or (split_change > 0 and !right);
}

fn extended() bool {
    return mmc5.active and mmc5.chr_mode == 1;
}

fn fetch_name() void {
    hook(@as(u32, address & 0xfff) | 0x2000);
    name_byte = name_read(address);
    if (extended()) {
        extended_byte = mmc5.exram[address & 0x3ff];
    }
    if (split_active()) {
        name_byte = mmc5.exram[(split_x | (split_y << 5)) & 0x3ff];
    }
}

fn fetch_attribute() void {
    const coarse: u32 = address & 0x1f;
    var value: u32 = 0;
    if (split_active()) {
        const entry: u32 = mmc5.exram[(0x3c0 + (split_x >> 2) + ((split_y & 0x1c) << 1)) & 0x3ff];
        value = (entry >> @intCast((split_x & 2) + ((split_y & 2) << 1))) & 3;
    } else if (extended()) {
        value = extended_byte >> 6;
    } else {
        const offset: u32 = 0x3c0 + (coarse >> 2) + ((address & 0x380) >> 4);
        const entry: u32 = name_read((address & 0xc00) | offset);
        value = (entry >> @intCast((coarse & 2) + ((address & 0x40) >> 4))) & 3;
    }
    attribute_latch = attribute_latch | (value << 4);
    increment_x();
    hook(address & 0x3fff);
}

fn background_address() u32 {
    const table: u32 = @as(u32, control & 0x10) << 8;
    return (@as(u32, name_byte) << 4) | table | ((address >> 12) & 7);
}

fn background_byte(addr: u32, plane: u32) u8 {
    if (!mmc5.active) {
        return pattern(addr + plane);
    }
    if (split_active()) {
        const tile: u32 = (@as(u32, name_byte) << 4) | ((address >> 12) & 7);
        const page: u32 = mmc5.split_page & 0x3f & mmc5.vrom_mask();
        return mmc5.vrom_read((page << 12) + tile + plane);
    }
    if (mmc5.chr_mode == 1) {
        const page: u32 = extended_byte & 0x3f & mmc5.vrom_mask();
        return mmc5.vrom_read((page << 12) + (addr & 0xfff) + plane);
    }
    return mmc5.background_read(addr + plane);
}

fn fetch_low() void {
    const addr = background_address();
    shift_low = shift_low | background_byte(addr, 0);
    hook(addr);
}

fn fetch_high() void {
    const addr = background_address();
    shift_high = shift_high | background_byte(addr, 8);
    if (mmc5.active and mmc5.split_mode & 0x80 != 0 and mmc5.chr_mode <= 1) {
        split_x = split_x +% 1;
        split_change = split_change - 1;
    }
    shift_low = shift_low << 8;
    shift_high = shift_high << 8;
    attribute_latch = attribute_latch >> 2;
    hook(addr | 8);
}

fn fetch_step(phase: u32) void {
    switch (phase) {
        1 => fetch_name(),
        3 => fetch_attribute(),
        5 => fetch_low(),
        7 => fetch_high(),
        else => {},
    }
}

fn backdrop_index() u8 {
    if (address & 0x3f00 == 0x3f00) {
        return @intCast(address & 0xf);
    }
    return 0;
}

fn background_pixel(x: u32) u8 {
    var index: u32 = 0;
    if (mask & 0x08 != 0 and (mask & 2 != 0 or x >= 8)) {
        const position: u32 = fine_x + (x & 7);
        const bit: u5 = @intCast(23 - position);
        const color = ((shift_low >> bit) & 1) | (((shift_high >> bit) & 1) << 1);
        const attribute = (attribute_latch >> @intCast(if (position >= 8) @as(u32, 2) else 0)) & 3;
        index = color | (attribute << 2);
    }
    if (index & 3 == 0) {
        return palette_ram[0] | 64;
    }
    return palette_ram[index];
}

fn render_dot(x: u32, pixel_mask: u8) void {
    if (x < 256 and scanline >= 0) {
        var value = background_pixel(x);
        emphasis[x] = mask >> 5;
        if (mask & 0x10 != 0 and (mask & 4 != 0 or x >= 8)) {
            if (hit_x != 0x100 and x >= hit_x and x < hit_x + 8 and x < 255) {
                if (hit_data & (@as(u8, 0x80) >> @intCast(x - hit_x)) != 0 and value & 64 == 0) {
                    status = status | 0x40;
                    hit_x = 0x100;
                }
            }
            const sprite = sprite_line[x];
            if (sprite & 0x80 == 0 and (sprite & 0x40 != 0 or value & 0x40 != 0)) {
                value = sprite;
            }
        }
        line[x] = value & pixel_mask;
        fetch_step(x & 7);
        if (x == 252) {
            increment_y();
        }
    }
    if (x == 257) {
        copy_x();
        split_x = 0;
        split_change = mmc5.split_mode & 0x1f;
    }
    if (x == 304 and scanline == -1) {
        address = temp;
    }
    if (x >= 321 and x < 337) {
        fetch_step((x - 320) & 7);
    }
}

fn render_tile(x: u32, pixel_mask: u8) void {
    const clear: u8 = palette_ram[0] | 64;
    var values: [8]u8 = @splat(clear);
    if (mask & 0x08 != 0 and (mask & 2 != 0 or x >= 8)) {
        const Lanes = @Vector(8, u32);
        const positions = @as(Lanes, @splat(fine_x)) + std.simd.iota(u32, 8);
        const bits: @Vector(8, u5) = @intCast(@as(Lanes, @splat(23)) - positions);
        const one: Lanes = @splat(1);
        const low = (@as(Lanes, @splat(shift_low)) >> bits) & one;
        const high = (@as(Lanes, @splat(shift_high)) >> bits) & one;
        const near: Lanes = @splat((attribute_latch & 3) << 2);
        const far: Lanes = @splat(((attribute_latch >> 2) & 3) << 2);
        const indexes: [8]u32 = low | (high << @splat(1)) | @select(u32, positions >= @as(Lanes, @splat(8)), far, near);
        inline for (0..8) |i| {
            values[i] = if (indexes[i] & 3 == 0) clear else palette_ram[indexes[i]];
        }
    }
    if (mask & 0x10 != 0 and (mask & 4 != 0 or x >= 8)) {
        if (hit_x != 0x100 and hit_x < x + 8 and hit_x + 8 > x) {
            for (@max(x, hit_x)..@min(x + 8, hit_x + 8, 255)) |dot| {
                if (hit_data & (@as(u8, 0x80) >> @intCast(dot - hit_x)) != 0 and values[dot - x] & 64 == 0) {
                    status = status | 0x40;
                    hit_x = 0x100;
                    break;
                }
            }
        }
        const front: @Vector(8, u8) = sprite_line[x..][0..8].*;
        const back: @Vector(8, u8) = values;
        const none: @Vector(8, u8) = @splat(0);
        const solid = (front & @as(@Vector(8, u8), @splat(0x80))) == none;
        const over = ((front & @as(@Vector(8, u8), @splat(0x40))) != none) | ((back & @as(@Vector(8, u8), @splat(0x40))) != none);
        values = @select(u8, solid & over, front, back);
    }
    const kept: @Vector(8, u8) = values;
    line[x..][0..8].* = kept & @as(@Vector(8, u8), @splat(pixel_mask));
    emphasis[x..][0..8].* = @splat(mask >> 5);
    fetch_name();
    fetch_attribute();
    if (x == 248) {
        increment_y();
    }
    fetch_low();
    fetch_high();
}

fn refresh(last: u32) void {
    if (busy or !drawing) {
        return;
    }
    busy = true;
    const end = @min(last, 341);
    if (end > first_pixel) {
        if (rendering()) {
            const pixel_mask: u8 = if (mask & 1 != 0) 0x30 else 0x3f;
            var x = first_pixel;
            for (first_pixel..end) |_| {
                if (x >= end) {
                    break;
                }
                if (x & 7 == 0 and x + 8 <= @min(end, 256) and scanline >= 0) {
                    render_tile(x, pixel_mask);
                    x += 8;
                } else {
                    render_dot(x, pixel_mask);
                    x += 1;
                }
            }
        } else {
            const stop = @min(end, 256);
            for (@min(first_pixel, stop)..stop) |x| {
                emphasis[x] = mask >> 5;
                line[x] = palette_ram[backdrop_index()];
            }
        }
        first_pixel = end;
    }
    busy = false;
}

pub fn update() void {
    if (!drawing) {
        return;
    }
    const position = (cpu.cycles * 48 - line_origin) >> 4;
    const dot = if (machine.pal) @divTrunc(position * 16, 15) else position;
    refresh(@intCast(@max(dot, 0)));
}

fn load_sprites() void {
    const height: u32 = if (control & 0x20 != 0) 16 else 8;
    const table: u32 = if (control & 0x20 == 0) @as(u32, control & 8) << 9 else 0;
    var found: u32 = 0;
    var zero = false;
    for (0..64) |n| {
        var start = n * 4;
        if (n < 2) {
            start = (n * 4 + oam_start) & 0xff;
        }
        const y: i32 = oam[start];
        const row = scanline - y;
        if (row < 0 or row >= height) {
            continue;
        }
        if (found >= 8) {
            status = status | 0x20;
            break;
        }
        if (n == 0) {
            zero = true;
        }
        const tile: u32 = oam[(start + 1) & 0xff];
        const attributes = oam[(start + 2) & 0xff];
        const t: i32 = row;
        var addr: i32 = 0;
        if (height == 16) {
            addr = @intCast(((tile & 1) << 12) + ((tile & 0xfe) << 4));
        } else {
            addr = @intCast((tile << 4) + table);
        }
        if (attributes & 0x80 != 0) {
            addr = addr + (7 - t);
            addr = addr + ((control & 0x20) >> 1);
            addr = addr - (t & 8);
        } else {
            addr = addr + t;
            addr = addr + (t & 8);
        }
        const location: u32 = @intCast(addr & 0x1fff);
        const separate = mmc5.active and height == 16;
        const low = if (separate) mmc5.sprite_read(location) else pattern(location);
        hook(0x2000);
        hook(location);
        const high = if (separate) mmc5.sprite_read(location + 8) else pattern(location + 8);
        hook(location | 8);
        sprites[found] = .{ .low = low, .high = high, .attributes = attributes, .x = oam[(start + 3) & 0xff] };
        found = found + 1;
    }
    for (found..8) |_| {
        hook(0x2000);
        hook(table);
    }
    sprite_count = found;
    sprite_zero_loaded = zero;
}

fn draw_sprites() void {
    sprite_line = @splat(0x80);
    var n = sprite_count;
    for (0..8) |_| {
        if (n == 0) {
            break;
        }
        n = n - 1;
        const sprite = sprites[n];
        const used = sprite.low | sprite.high;
        if (used == 0) {
            continue;
        }
        const flip = sprite.attributes & 0x40 != 0;
        if (n == 0 and sprite_zero_loaded and status & 0x40 == 0) {
            hit_x = sprite.x;
            hit_data = if (flip) @bitReverse(used) else used;
        }
        const base: usize = 0x10 + @as(usize, sprite.attributes & 3) * 4;
        const front: u8 = if (sprite.attributes & 0x20 != 0) 0 else 0x40;
        for (0..8) |column| {
            const bit: u3 = @intCast(if (flip) column else 7 - column);
            const color = ((sprite.low >> bit) & 1) | (((sprite.high >> bit) & 1) << 1);
            if (color != 0) {
                sprite_line[@as(usize, sprite.x) + column] = palette_ram[base + color] | front;
            }
        }
    }
    sprite_zero_loaded = false;
}

fn hblank_allowed() bool {
    return rendering() and control & 0x38 != 0x18;
}

fn do_line() void {
    if (mask & 0x10 != 0) {
        draw_sprites();
    } else {
        sprite_line = @splat(0x80);
    }
    drawing = true;
    first_pixel = 0;
    line_origin = cpu.cycles * 48 + cpu.count;
    if (scanline >= 0 and mmc5.active and rendering()) {
        mmc5.line(scanline);
    }
    if (mmc5.active) {
        split_y = (@as(u32, @intCast(@max(scanline, 0))) / 8 + mmc5.split_scroll) & 0x1f;
        if (split_y >= 0x1e) {
            split_y = split_y - 0x1e;
        }
    }
    machine.run_dots(256);
    refresh(256);
    if (scanline >= 0) {
        const row: usize = @intCast(scanline);
        for (0..256) |x| {
            const index: usize = @as(usize, line[x] & 0x3f) | (@as(usize, emphasis[x]) << 6);
            video[row * 256 + x] = colors[index];
        }
    }
    hit_x = 0x100;
    if (rendering()) {
        load_sprites();
    }
    if (hblank_allowed()) {
        machine.run_dots(10);
        machine.hblank();
        machine.run_dots(85 - 16 - 10);
    } else {
        machine.run_dots(85 - 16);
        if (hblank_allowed()) {
            machine.hblank();
        }
    }
    if (rendering()) {
        machine.hblank_late();
    }
    var tail: i64 = 16;
    if (scanline == -1 and !machine.pal) {
        odd = !odd;
        if (mask & 0x08 != 0 and odd) {
            tail = 15;
        }
    }
    machine.run_dots(tail);
    refresh(341);
    drawing = false;
    scanline = scanline + 1;
}

pub fn run_frame() void {
    if (dead) {
        video = @splat(0);
        machine.run_dots(27384 - 341);
        dead = false;
        return;
    }
    const lines: i64 = if (machine.pal) 312 else 262;
    machine.run_dots(341);
    status = status | 0x80;
    oam_address = 0;
    oam_start = 0;
    machine.run_dots(12);
    if (control & 0x80 != 0) {
        cpu.request_nmi();
    }
    machine.run_dots((lines - 242) * 341 - 12);
    status = status & 0x1f;
    scanline = -1;
    do_line();
    sprite_count = 0;
    scanline = 0;
    for (0..240) |_| {
        do_line();
    }
    if (mmc5.active and rendering()) {
        mmc5.line(scanline);
    }
}

fn increment_data_address() void {
    if (scanline >= 0 and scanline <= 239 and rendering()) {
        increment_x();
        increment_y();
    } else if (control & 4 != 0) {
        address = address +% 32;
    } else {
        address = address +% 1;
    }
}

fn palette_slot(addr: u32) usize {
    if (addr & 3 != 0) {
        return addr & 0x1f;
    }
    return addr & 0x0c;
}

pub fn read(register: u32) u8 {
    switch (register & 7) {
        2 => {
            if (hit_x != 0x100) {
                update();
            }
            const value = status | (latch & 0x1f);
            toggle = false;
            status = status & 0x7f;
            latch = value;
            return value;
        },
        4 => {
            if (drawing) {
                const dot = (cpu.cycles * 48 - line_origin) >> 4;
                if (dot > 320 and dot < 340) {
                    return 0;
                }
                return 0xff;
            }
            return oam[oam_address];
        },
        7 => {
            const target: u32 = address & 0x3fff;
            update();
            var value = buffer;
            hook(target);
            latch = buffer;
            if (target < 0x2000) {
                buffer = pattern(target);
            } else {
                buffer = name_read(target);
                if (target >= 0x3f00) {
                    value = palette_ram[palette_slot(target)];
                }
            }
            increment_data_address();
            hook(address & 0x3fff);
            return value;
        },
        else => {
            update();
            return latch;
        },
    }
}

pub fn write(register: u32, value: u8) void {
    switch (register & 7) {
        0 => {
            update();
            latch = value;
            if (control & 0x80 == 0 and value & 0x80 != 0 and status & 0x80 != 0) {
                cpu.request_nmi_delayed();
            }
            control = value;
            temp = (temp & 0xf3ff) | (@as(u16, value & 3) << 10);
        },
        1 => {
            update();
            latch = value;
            mask = value;
        },
        2 => latch = value,
        3 => {
            latch = value;
            oam_address = value;
            oam_start = value & 0xfc;
        },
        4 => {
            latch = value;
            oam[oam_address] = value;
            oam_address = oam_address +% 1;
        },
        5 => {
            update();
            latch = value;
            if (!toggle) {
                temp = (temp & 0xffe0) | (value >> 3);
                fine_x = value & 7;
            } else {
                temp = (temp & 0x8c1f) | (@as(u16, value & 0xf8) << 2) | (@as(u16, value & 7) << 12);
            }
            toggle = !toggle;
        },
        6 => {
            update();
            latch = value;
            if (!toggle) {
                temp = (temp & 0x00ff) | (@as(u16, value & 0x3f) << 8);
            } else {
                temp = (temp & 0xff00) | value;
                address = temp;
                hook(address);
            }
            toggle = !toggle;
        },
        else => {
            const target: u32 = address & 0x3fff;
            update();
            latch = value;
            if (target >= 0x3f00) {
                palette_ram[palette_slot(target)] = value & 0x3f;
            } else if (target < 0x2000) {
                if (cart.chr_writable[target >> 10]) {
                    cart.chr_pages[target >> 10][target & 0x3ff] = value;
                }
            } else {
                const slot = (target >> 10) & 3;
                if (cart.nt_writable[slot]) {
                    cart.nt_pages[slot][target & 0x3ff] = value;
                }
            }
            increment_data_address();
            hook(address & 0x3fff);
        },
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &video,
        &control,
        &mask,
        &status,
        &oam_address,
        &oam_start,
        &latch,
        &buffer,
        &toggle,
        &fine_x,
        &temp,
        &address,
        &palette_ram,
        &oam,
        &scanline,
        &line_origin,
        &drawing,
        &first_pixel,
        &busy,
        &dead,
        &odd,
        &sprites,
        &sprite_count,
        &sprite_zero_loaded,
        &sprite_line,
        &hit_x,
        &hit_data,
        &line,
        &emphasis,
        &name_byte,
        &extended_byte,
        &shift_low,
        &shift_high,
        &attribute_latch,
        &split_x,
        &split_y,
        &split_change,
    });
}
