const apu = @import("apu.zig");
const boards = @import("boards.zig");
const cart = @import("cart.zig");
const cpu = @import("cpu/x86_64/m6502.zig");
const expansion = @import("expansion.zig");
const mmc5 = @import("mmc5.zig");
const ppu = @import("ppu.zig");
const rom = @import("rom.zig");

pub var ram: [2048]u8 = @splat(0);
pub var pal = false;
pub var pads: [4]u8 = @splat(0);
pub var four_score = false;
var pad_position: [2]u32 = @splat(0);
var strobe = false;

pub fn clock_rate() u64 {
    return if (pal) 1662607 else 1789773;
}

pub fn frames_per_second() f64 {
    return if (pal) 50.00697796827 else 60.09881389744;
}

pub fn power() void {
    ram = @splat(0xff);
    ram[0x008] = 0xf7;
    ram[0x009] = 0xef;
    ram[0x00a] = 0xdf;
    ram[0x00f] = 0xbf;
    pads = @splat(0);
    pad_position = @splat(0);
    strobe = false;
    cart.clear_pages();
    cart.chr_changed = ppu.update;
    rom.map_fixed();
    mmc5.active = boards.family == .mmc5;
    expansion.power(switch (cart.mapper) {
        5 => .mmc5,
        19 => .namco,
        24, 26 => .vrc6,
        69 => .sunsoft,
        else => .none,
    });
    cpu.power();
    ppu.power();
    apu.power();
    boards.power();
}

pub fn read(addr: u16) u8 {
    if (addr < 0x2000) {
        return ram[addr & 0x7ff];
    }
    if (addr < 0x4000) {
        return ppu.read(addr);
    }
    if (addr == 0x4015) {
        return apu.read_status();
    }
    if (addr == 0x4016 or addr == 0x4017) {
        return read_pad(addr & 1);
    }
    if (boards.read(addr)) |value| {
        return value;
    }
    if (cart.peek(addr)) |value| {
        return value;
    }
    return cpu.data_bus;
}

pub fn write(addr: u16, value: u8) void {
    if (addr < 0x2000) {
        ram[addr & 0x7ff] = value;
        return;
    }
    if (addr < 0x4000) {
        ppu.write(addr, value);
        return;
    }
    if (addr == 0x4014) {
        sprite_transfer(value);
        return;
    }
    if (addr == 0x4016) {
        const next = value & 1 != 0;
        if (strobe and !next) {
            pad_position = @splat(0);
        }
        strobe = next;
        _ = boards.write(addr, value);
        return;
    }
    if (addr < 0x4018) {
        apu.write(addr, value);
    }
    if (boards.write(addr, value)) {
        return;
    }
    const page = (addr >> 11) & 31;
    if (cart.prg_writable[page]) {
        if (cart.prg_pages[page]) |memory| {
            memory[addr & 0x7ff] = value;
        }
    }
}

fn sprite_transfer(page: u8) void {
    const base: u16 = @as(u16, page) << 8;
    for (0..256) |i| {
        const value = cpu.read(base + @as(u16, @intCast(i)));
        cpu.write(0x2004, value);
    }
    cpu.stall = cpu.stall + 512;
}

fn read_pad(port: u16) u8 {
    const position = pad_position[port];
    var bit: u8 = 1;
    if (position < 8) {
        bit = (pads[port] >> @intCast(position)) & 1;
    } else if (four_score) {
        bit = 0;
        if (position < 16) {
            bit = (pads[2 + port] >> @intCast(position - 8)) & 1;
        } else if (position == 19 - port) {
            bit = 1;
        }
    }
    if (!strobe and position < 32) {
        pad_position[port] = position + 1;
    }
    return bit | (cpu.data_bus & 0xc0);
}

pub fn run_dots(dots: i64) void {
    const scale: i64 = if (pal) 15 else 16;
    cpu.run(dots * scale);
}

pub fn clock(cycles: u32) void {
    boards.clock(cycles);
    apu.clock(cycles);
}

pub fn ppu_fetch(addr: u32) void {
    boards.ppu_fetch(addr);
}

pub fn hblank() void {
    boards.hblank();
}

pub fn hblank_late() void {
    boards.hblank_late();
}

pub fn run_frame() void {
    ppu.run_frame();
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &ram,
        &pal,
        &pads,
        &four_score,
        &pad_position,
        &strobe,
    });
}
