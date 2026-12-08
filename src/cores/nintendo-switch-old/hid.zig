const kernel = @import("kernel.zig");

pub var buttons: u32 = 0;
pub var base: u64 = 0;
pub var style_set: u32 = 0;

const NPAD: u64 = 0x9A00;
const NPAD_ENTRY_SIZE: u64 = 0x5000;
const ENTRY_COUNT: u64 = 17;
const ENTRY_SIZE: u64 = 0x30;
const LIFO_SIZE: u64 = 0x350;
const HANDHELD_INDEX: u64 = 8;

const LIFO_FULLKEY: u64 = 0x28;
const LIFO_HANDHELD: u64 = 0x378;
const LIFO_JOY_DUAL: u64 = 0x6C8;
const LIFO_JOY_LEFT: u64 = 0xA18;
const LIFO_JOY_RIGHT: u64 = 0xD68;
const LIFO_SYSTEM_EXT: u64 = 0x1408;
const DEVICE_TYPE: u64 = 0x41A0;
const SYSTEM_PROPERTIES: u64 = 0x41A8;

const STYLE_FULLKEY: u32 = 1 << 0;
const STYLE_HANDHELD: u32 = 1 << 1;
const STYLE_JOY_DUAL: u32 = 1 << 2;
const STYLE_JOY_LEFT: u32 = 1 << 3;
const STYLE_JOY_RIGHT: u32 = 1 << 4;

const CONNECTED: u32 = 1 << 0;
const WIRED: u32 = 1 << 1;
const LEFT_CONNECTED: u32 = 1 << 2;
const LEFT_WIRED: u32 = 1 << 3;
const RIGHT_CONNECTED: u32 = 1 << 4;
const RIGHT_WIRED: u32 = 1 << 5;

const Layout = struct {
    style: u32,
    lifo: u64,
    connection: u32,
    device_type: u32,
    properties: u64,
};

const SYSTEM_VERTICAL: u64 = 1 << 11;
const SYSTEM_PLUS: u64 = 1 << 13;
const SYSTEM_MINUS: u64 = 1 << 14;
const SYSTEM_DIRECTIONAL: u64 = 1 << 15;

const layouts = [5]Layout{
    .{ .style = STYLE_FULLKEY, .lifo = LIFO_FULLKEY, .connection = CONNECTED | WIRED, .device_type = 1 << 0, .properties = SYSTEM_VERTICAL | SYSTEM_PLUS | SYSTEM_MINUS },
    .{ .style = STYLE_HANDHELD, .lifo = LIFO_HANDHELD, .connection = CONNECTED | WIRED | LEFT_CONNECTED | LEFT_WIRED | RIGHT_CONNECTED | RIGHT_WIRED, .device_type = (1 << 2) | (1 << 3), .properties = SYSTEM_VERTICAL | SYSTEM_PLUS | SYSTEM_MINUS | SYSTEM_DIRECTIONAL },
    .{ .style = STYLE_JOY_DUAL, .lifo = LIFO_JOY_DUAL, .connection = CONNECTED | LEFT_CONNECTED | RIGHT_CONNECTED, .device_type = (1 << 4) | (1 << 5), .properties = SYSTEM_VERTICAL | SYSTEM_PLUS | SYSTEM_MINUS | SYSTEM_DIRECTIONAL },
    .{ .style = STYLE_JOY_LEFT, .lifo = LIFO_JOY_LEFT, .connection = CONNECTED | LEFT_CONNECTED, .device_type = 1 << 4, .properties = SYSTEM_VERTICAL | SYSTEM_MINUS | SYSTEM_DIRECTIONAL },
    .{ .style = STYLE_JOY_RIGHT, .lifo = LIFO_JOY_RIGHT, .connection = CONNECTED | RIGHT_CONNECTED, .device_type = 1 << 5, .properties = SYSTEM_VERTICAL | SYSTEM_PLUS | SYSTEM_DIRECTIONAL },
};

const player_order = [4]usize{ 0, 2, 3, 4 };

fn slot(index: u64) u64 {
    return base + NPAD + index * NPAD_ENTRY_SIZE;
}

fn find_layout(style: u32) usize {
    for (0..layouts.len) |i| {
        if (layouts[i].style == style) {
            return i;
        }
    }
    return 0;
}

fn player_layout() ?usize {
    for (player_order) |i| {
        if ((style_set & layouts[i].style) != 0) {
            return i;
        }
    }
    return null;
}

pub fn start(address: u64) void {
    base = address;
}

fn mapped_buttons() u64 {
    const table = [16]u64{ 1 << 1, 1 << 3, 1 << 11, 1 << 10, 1 << 13, 1 << 15, 1 << 12, 1 << 14, 1 << 0, 1 << 2, 1 << 6, 1 << 7, 1 << 8, 1 << 9, 1 << 4, 1 << 5 };
    var result: u64 = 0;
    for (0..16) |i| {
        if (((buttons >> @intCast(i)) & 1) != 0) {
            result = result | table[i];
        }
    }
    return result;
}

fn stick(value: u32) u32 {
    const signed: i8 = @bitCast(@as(u8, @truncate(value)));
    const scaled: i32 = @as(i32, signed) * 258;
    return @bitCast(scaled);
}

fn write_state(address: u64, previous: u64, connection: u32) void {
    const sampling = previous + 1;
    kernel.memory.write(address, 8, sampling << 1);
    kernel.memory.write(address + 8, 8, sampling);
    kernel.memory.write(address + 0x10, 8, mapped_buttons());
    kernel.memory.write(address + 0x18, 4, stick(buttons >> 16));
    kernel.memory.write(address + 0x1C, 4, stick((buttons >> 24) & 0xFF));
    kernel.memory.write(address + 0x20, 4, 0);
    kernel.memory.write(address + 0x24, 4, 0);
    kernel.memory.write(address + 0x28, 4, connection);
    kernel.memory.write(address + 0x2C, 4, 0);
}

fn write_entry(entry: u64, lifo: u64, connection: u32) void {
    const address = entry + lifo;
    const count = kernel.memory.read(address + 0x18, 8);
    const tail = kernel.memory.read(address + 0x10, 8);
    const next = (tail + 1) % ENTRY_COUNT;
    const previous = kernel.memory.read(address + 0x20 + tail * ENTRY_SIZE + 8, 8);
    write_state(address + 0x20 + next * ENTRY_SIZE, previous, connection);
    kernel.memory.write(address + 8, 8, ENTRY_COUNT);
    kernel.memory.write(address + 0x10, 8, next);
    kernel.memory.write(address + 0x18, 8, if (count < ENTRY_COUNT - 1) count + 1 else count);
    kernel.memory.write(address, 8, kernel.ticks);
}

fn update_controller(index: u64, layout: Layout) void {
    const entry = slot(index);
    kernel.memory.write(entry, 4, layout.style);
    kernel.memory.write(entry + 4, 4, 0);
    kernel.memory.write(entry + 8, 4, 0);
    kernel.memory.write(entry + 0x14, 4, 0);
    kernel.memory.write(entry + DEVICE_TYPE, 4, layout.device_type);
    kernel.memory.write(entry + SYSTEM_PROPERTIES, 8, layout.properties);
    write_entry(entry, layout.lifo, layout.connection);
    write_entry(entry, LIFO_SYSTEM_EXT, CONNECTED | (layout.connection & (WIRED | LEFT_CONNECTED | LEFT_WIRED | RIGHT_CONNECTED | RIGHT_WIRED)));
}

pub fn update() void {
    if (base == 0 or style_set == 0) {
        return;
    }
    if (player_layout()) |found| {
        update_controller(0, layouts[found]);
    } else if ((style_set & STYLE_HANDHELD) != 0) {
        update_controller(0, layouts[find_layout(STYLE_HANDHELD)]);
    }
    if ((style_set & STYLE_HANDHELD) != 0) {
        update_controller(HANDHELD_INDEX, layouts[find_layout(STYLE_HANDHELD)]);
    }
}
