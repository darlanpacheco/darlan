const cart = @import("cart.zig");
const cpu = @import("cpu/x86_64/m6502.zig");

var registers: [4]u8 = @splat(0);
var shift: u8 = 0;
var shift_count: u8 = 0;
var last_reset: i64 = 0;
var tournament_count: u32 = 0;
var tournament_control: u8 = 0;
var latches: [2]u8 = @splat(1);
var banks: [4]u8 = @splat(0x1f);
pub var work_ram: u32 = 8 * 1024;

fn mirroring() void {
    switch (registers[0] & 3) {
        0 => cart.mirror(.low),
        1 => cart.mirror(.high),
        2 => cart.mirror(.vertical),
        else => cart.mirror(.horizontal),
    }
}

fn update_chr() void {
    if (work_ram > 8 * 1024) {
        const bank: u32 = if (registers[0] & 0x10 != 0) (registers[1] >> 4) & 1 else (registers[1] >> 3) & 1;
        cart.ram(0x6000, bank * 8192, 0x2000);
    }
    if (cart.mapper == 105) {
        tournament(registers[1]);
        if (registers[0] & 0x10 != 0) {
            tournament(registers[2]);
        }
        return;
    }
    if (registers[0] & 0x10 != 0) {
        cart.chr4(0x0000, registers[1]);
        cart.chr4(0x1000, registers[2]);
    } else {
        cart.chr8(registers[1] >> 1);
    }
}

fn tournament(value: u8) void {
    if (value & 0x10 != 0) {
        tournament_count = 0;
        cpu.irq_end(cpu.IRQ_EXTERNAL);
    }
    tournament_control = value;
    if (value & 0x08 != 0) {
        update_prg();
    } else {
        cart.prg32((value >> 1) & 3);
    }
}

fn prg_bank(addr: u32, value: u32) void {
    if (cart.mapper != 105) {
        cart.prg16(addr, value);
        return;
    }
    if (tournament_control & 0x8 != 0) {
        cart.prg16(addr, 8 | (value & 7));
    } else {
        cart.prg32((tournament_control >> 1) & 3);
    }
}

fn update_prg() void {
    const offset: u32 = registers[1] & 0x10;
    const selected: u32 = registers[3];
    switch (registers[0] & 0xc) {
        0xc => {
            prg_bank(0x8000, selected + offset);
            prg_bank(0xc000, 0xf + offset);
        },
        0x8 => {
            prg_bank(0xc000, selected + offset);
            prg_bank(0x8000, offset);
        },
        else => {
            prg_bank(0x8000, (selected & ~@as(u32, 1)) + offset);
            prg_bank(0xc000, (selected & ~@as(u32, 1)) + offset + 1);
        },
    }
}

fn latch_banks() void {
    cart.chr4(0x0000, banks[if (latches[0] == 0) 0 else 1]);
    cart.chr4(0x1000, banks[if (latches[1] == 0) 2 else 3]);
}

pub fn power() void {
    registers = .{ 0x1f, 0, 0, 0 };
    shift = 0;
    shift_count = 0;
    last_reset = -2;
    tournament_count = 0;
    tournament_control = 0;
    latches = @splat(1);
    banks = @splat(0x1f);
    switch (cart.mapper) {
        9 => {
            latch_banks();
            cart.prg8(0x8000, 0);
            cart.prg8(0xa000, 0x0d);
            cart.prg8(0xc000, 0x0e);
            cart.prg8(0xe000, 0x0f);
        },
        10 => {
            latch_banks();
            cart.prg16(0x8000, 0);
            cart.prg16(0xc000, 0xf);
            cart.ram(0x6000, 0, 0x2000);
        },
        else => {
            if (work_ram != 0) {
                cart.ram(0x6000, 0, 0x2000);
            }
            mirroring();
            update_chr();
            update_prg();
            if (cart.mapper == 105) {
                cart.chr8(0);
            }
        },
    }
}

fn serial_write(addr: u16, value: u8) void {
    const register: usize = (addr >> 13) - 4;
    if (cpu.cycles < last_reset + 2) {
        return;
    }
    if (value & 0x80 != 0) {
        registers[0] = registers[0] | 0xc;
        shift = 0;
        shift_count = 0;
        update_prg();
        last_reset = cpu.cycles;
        return;
    }
    shift = shift | ((value & 1) << @intCast(shift_count));
    shift_count = shift_count + 1;
    if (shift_count != 5) {
        return;
    }
    registers[register] = shift;
    shift = 0;
    shift_count = 0;
    if (register == 0) {
        mirroring();
    }
    if (register != 3) {
        update_chr();
    }
    if (register != 2) {
        update_prg();
    }
}

fn latch_write(addr: u16, value: u8) void {
    switch (addr & 0xf000) {
        0xa000 => {
            if (cart.mapper == 9) {
                cart.prg8(0x8000, value & 0xf);
            } else {
                cart.prg16(0x8000, value & 0xf);
            }
        },
        0xb000, 0xc000, 0xd000, 0xe000 => {
            banks[(addr >> 12) - 0xb] = value & 0x1f;
            latch_banks();
        },
        0xf000 => cart.mirror_bit((value & 1) ^ 1),
        else => {},
    }
}

pub fn write(addr: u16, value: u8) bool {
    if (cart.mapper == 9 or cart.mapper == 10) {
        if (addr >= 0xa000) {
            latch_write(addr, value);
            return true;
        }
        return false;
    }
    if (addr >= 0x8000) {
        serial_write(addr, value);
        return true;
    }
    return addr >= 0x6000 and registers[3] & 0x10 != 0 and cart.mapper != 155;
}

pub fn read(addr: u16) ?u8 {
    if (cart.mapper == 9 or cart.mapper == 10 or cart.mapper == 155) {
        return null;
    }
    if (addr >= 0x6000 and addr < 0x8000 and registers[3] & 0x10 != 0 and work_ram != 0) {
        return cpu.data_bus;
    }
    return null;
}

pub fn clock(cycles: u32) void {
    if (cart.mapper != 105 or tournament_control & 0x10 != 0) {
        return;
    }
    tournament_count = tournament_count +% cycles;
    if (tournament_count | (0xe << 25) >= 0x3e000000) {
        tournament_count = 0;
        cpu.irq_begin(cpu.IRQ_EXTERNAL);
    }
}

pub fn ppu_fetch(addr: u32) void {
    if (cart.mapper != 9 and cart.mapper != 10) {
        return;
    }
    const high = addr >> 8;
    if (high >= 0x20 or high & 0xf != 0xf) {
        return;
    }
    const low = addr & 0xf8;
    const side: usize = if (high < 0x10) 0 else 1;
    if (low == 0xd8) {
        latches[side] = 0;
        cart.chr4(@intCast(side * 0x1000), banks[side * 2]);
    } else if (low == 0xe8) {
        latches[side] = 1;
        cart.chr4(@intCast(side * 0x1000), banks[side * 2 + 1]);
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &registers,
        &shift,
        &shift_count,
        &last_reset,
        &tournament_count,
        &tournament_control,
        &latches,
        &banks,
        &work_ram,
    });
}
