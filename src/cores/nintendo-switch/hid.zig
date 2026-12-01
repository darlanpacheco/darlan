const kernel = @import("kernel.zig");

pub var buttons: u32 = 0;
pub var base: u64 = 0;
var sampling: u64 = 0;

const NPAD: u64 = 0x9A00;
const ENTRY_COUNT: u64 = 17;
const ENTRY_SIZE: u64 = 0x30;
const FULLKEY_LIFO: u64 = 0x28;
const HANDHELD_LIFO: u64 = 0x378;
const DUAL_LIFO: u64 = 0x6C8;
const STYLE_FULLKEY_HANDHELD_DUAL: u64 = 0x7;

pub fn start(address: u64) void {
    base = address;
    kernel.memory.write(base + NPAD, 4, STYLE_FULLKEY_HANDHELD_DUAL);
    const lifos = [3]u64{ FULLKEY_LIFO, HANDHELD_LIFO, DUAL_LIFO };
    for (lifos) |lifo| {
        kernel.memory.write(base + NPAD + lifo + 8, 8, ENTRY_COUNT);
    }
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

fn write_entry(lifo: u64, connection: u64) void {
    const address = base + NPAD + lifo;
    const count = kernel.memory.read(address + 0x18, 8);
    const tail = kernel.memory.read(address + 0x10, 8);
    const next = (tail + 1) % ENTRY_COUNT;
    const entry = address + 0x20 + next * ENTRY_SIZE;
    kernel.memory.write(entry, 8, sampling << 1);
    kernel.memory.write(entry + 8, 8, sampling);
    kernel.memory.write(entry + 0x10, 8, mapped_buttons());
    kernel.memory.write(entry + 0x18, 4, stick(buttons >> 16));
    kernel.memory.write(entry + 0x1C, 4, stick(buttons >> 24));
    kernel.memory.write(entry + 0x20, 4, 0);
    kernel.memory.write(entry + 0x24, 4, 0);
    kernel.memory.write(entry + 0x28, 4, connection);
    kernel.memory.write(entry + 0x2C, 4, 0);
    kernel.memory.write(address + 0x10, 8, next);
    kernel.memory.write(address + 0x18, 8, if (count < ENTRY_COUNT - 1) count + 1 else count);
    kernel.memory.write(address, 8, kernel.ticks);
}

pub fn update() void {
    if (base == 0) {
        return;
    }
    sampling = sampling + 1;
    write_entry(FULLKEY_LIFO, 0x3);
    write_entry(HANDHELD_LIFO, 0x3);
    write_entry(DUAL_LIFO, 0x15);
}
