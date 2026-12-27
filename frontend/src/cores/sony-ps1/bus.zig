const cdc = @import("cdc.zig");
const cpu = @import("cpu/x86_64/r3000.zig");
const dma = @import("dma.zig");
const events = @import("events.zig");
const gpu = @import("gpu.zig");
const irq = @import("irq.zig");
const mdec = @import("mdec.zig");
const pad = @import("pad.zig");
const sio = @import("sio.zig");
const spu = @import("spu.zig");
const timer = @import("timer.zig");

pub const RAM_SIZE: u32 = 0x200000;
pub const BIOS_SIZE: u32 = 0x80000;
const RAM_WINDOW: u32 = 0x800000;

const control_masks = [9]u32{ 0x00ffffff, 0x00ffffff, 0xffffffff, 0x2f1fffff, 0xffffffff, 0x2f1fffff, 0x2f1fffff, 0xffffffff, 0x0003ffff };
const control_fixed = [9]u32{ 0x1f000000, 0x1f000000, 0, 0, 0, 0, 0, 0, 0 };

pub var ram: [RAM_SIZE]u8 align(4) = @splat(0);
pub var bios: [BIOS_SIZE]u8 align(4) = @splat(0);
var system_control: [9]u32 = @splat(0);

pub fn power() void {
    ram = @splat(0);
    system_control = @splat(0);
}

fn gather(memory: []const u8, offset: u32, size: u32) u32 {
    var value: u32 = 0;
    for (0..size) |i| {
        const at = offset + @as(u32, @intCast(i));
        if (at < memory.len) {
            value = value | (@as(u32, memory[at]) << @intCast(i * 8));
        }
    }
    return value;
}

pub fn ram_word(address: u32) u32 {
    const offset = address & (RAM_SIZE - 4);
    const words: *[RAM_SIZE / 4]u32 = @ptrCast(&ram);
    return words[offset >> 2];
}

pub fn set_ram_word(address: u32, value: u32) void {
    const offset = address & (RAM_SIZE - 4);
    const words: *[RAM_SIZE / 4]u32 = @ptrCast(&ram);
    words[offset >> 2] = value;
}

pub fn code(address: u32) u32 {
    const physical = address & 0x1fffffff;
    if (physical < RAM_WINDOW) {
        return ram_word(physical);
    }
    if (physical >= 0x1fc00000 and physical < 0x1fc00000 + BIOS_SIZE) {
        const words: *const [BIOS_SIZE / 4]u32 = @ptrCast(&bios);
        return words[(physical - 0x1fc00000) >> 2];
    }
    return 0;
}

pub fn read(timestamp: *i32, address: u32, size: u32) u32 {
    timestamp.* = timestamp.* + dma.cycle_steal;
    if (address < RAM_WINDOW) {
        timestamp.* = timestamp.* + 3;
        return gather(&ram, address & (RAM_SIZE - 1), size);
    }
    if (address >= 0x1fc00000 and address < 0x1fc00000 + BIOS_SIZE) {
        return gather(&bios, address - 0x1fc00000, size);
    }
    events.catch_up(timestamp.*);
    if (address >= 0x1f801000 and address <= 0x1f802fff) {
        return device_read(timestamp, address, size);
    }
    if (address >= 0x1f000000 and address <= 0x1f7fffff) {
        return 0xffffffff;
    }
    if (address == 0xfffe0130) {
        return cpu.get_biu();
    }
    return 0;
}

fn device_read(timestamp: *i32, address: u32, size: u32) u32 {
    if (address >= 0x1f801c00 and address <= 0x1f801fff) {
        timestamp.* = timestamp.* + @as(i32, if (size >= 3) 36 else 16);
        events.catch_up(timestamp.*);
        if (size == 4) {
            const lower: u32 = spu.read(address);
            return lower | (@as(u32, spu.read(address | 2)) << 16);
        }
        return spu.read(address & ~@as(u32, 1));
    }
    if (address >= 0x1f801800 and address <= 0x1f80180f) {
        timestamp.* = timestamp.* + @as(i32, if (size == 1) 6 else if (size == 2) 12 else 24);
        return cdc.read(timestamp.*, address & 0x3);
    }
    timestamp.* = timestamp.* + 1;
    if (address >= 0x1f801810 and address <= 0x1f801817) {
        return gpu.read(timestamp.*, address);
    }
    if (address >= 0x1f801820 and address <= 0x1f801827) {
        return mdec.read(address);
    }
    if (address >= 0x1f801000 and address <= 0x1f801023) {
        const index = (address & 0x1f) >> 2;
        return (system_control[index] | control_fixed[index]) >> @intCast((address & 3) * 8);
    }
    if (address >= 0x1f801040 and address <= 0x1f80104f) {
        return pad.read(timestamp.*, address);
    }
    if (address >= 0x1f801050 and address <= 0x1f80105f) {
        return sio.read(address);
    }
    if (address >= 0x1f801070 and address <= 0x1f801077) {
        return irq.read(address);
    }
    if (address >= 0x1f801080 and address <= 0x1f8010ff) {
        return dma.read(address);
    }
    if (address >= 0x1f801100 and address <= 0x1f80113f) {
        return timer.read(timestamp.*, address);
    }
    return 0;
}

pub fn write(timestamp: i32, address: u32, value: u32, size: u32) void {
    if (address < RAM_WINDOW) {
        const offset = address & (RAM_SIZE - 1);
        for (0..size) |i| {
            ram[(offset + i) & (RAM_SIZE - 1)] = @truncate(value >> @intCast(i * 8));
        }
        return;
    }
    if (address >= 0x1fc00000 and address < 0x1fc00000 + BIOS_SIZE) {
        return;
    }
    events.catch_up(timestamp);
    if (address >= 0x1f801000 and address <= 0x1f802fff) {
        device_write(timestamp, address, value, size);
        return;
    }
    if (address == 0xfffe0130) {
        cpu.set_biu(value);
    }
}

fn device_write(timestamp: i32, address: u32, value: u32, size: u32) void {
    if (address >= 0x1f801c00 and address <= 0x1f801fff) {
        if (size == 4) {
            spu.write(address, @truncate(value));
            spu.write(address | 2, @truncate(value >> 16));
        } else {
            spu.write(address & ~@as(u32, 1), @truncate(value));
        }
    } else if (address >= 0x1f801800 and address <= 0x1f80180f) {
        cdc.write(timestamp, address & 0x3, value);
    } else if (address >= 0x1f801810 and address <= 0x1f801817) {
        gpu.write(timestamp, address, value);
    } else if (address >= 0x1f801820 and address <= 0x1f801827) {
        mdec.write(address, value);
    } else if (address >= 0x1f801000 and address <= 0x1f801023) {
        const index = (address & 0x1f) >> 2;
        system_control[index] = (value << @intCast((address & 3) * 8)) & control_masks[index];
    } else if (address >= 0x1f801040 and address <= 0x1f80104f) {
        pad.write(timestamp, address, value);
    } else if (address >= 0x1f801050 and address <= 0x1f80105f) {
        sio.write(address, value);
    } else if (address >= 0x1f801070 and address <= 0x1f801077) {
        irq.write(address, value);
    } else if (address >= 0x1f801080 and address <= 0x1f8010ff) {
        dma.write(timestamp, address, value);
    } else if (address >= 0x1f801100 and address <= 0x1f80113f) {
        timer.write(timestamp, address, value);
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &ram,
        &system_control,
    });
}
