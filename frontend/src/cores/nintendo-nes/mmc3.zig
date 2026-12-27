const cart = @import("cart.zig");
const cpu = @import("cpu/x86_64/m6502.zig");

var command: u8 = 0;
var mirror_register: u8 = 0;
var protect: u8 = 0;
var banks: [8]u8 = @splat(0);
var extra: [8]u8 = @splat(0);
var extra_index: usize = 0;
var command_pending = false;
var counter: u8 = 0;
var latch_value: u8 = 0;
var irq_enabled = false;
var reload = false;
var bus_slot: u32 = 0;
var mirror_table: [8]u8 = @splat(0);
pub var work_ram: u32 = 8 * 1024;

const permutation_215 = [8]u8{ 0, 2, 5, 3, 6, 1, 7, 4 };
const permutation_217 = [8]u8{ 0, 6, 3, 7, 5, 2, 4, 1 };

fn prg(addr: u32, value: u32) void {
    var bank = value;
    switch (cart.mapper) {
        37 => {
            const q: u32 = (extra[0] >> 2) & 1;
            const block: u32 = extra[0] & 3;
            bank = bank & ((q << 3) | 7);
            bank = bank | (q << 4) | ((block + 5) & 8);
        },
        44 => {
            bank = bank & @as(u32, if (extra[0] >= 6) 0x1f else 0x0f);
            bank = bank | (@as(u32, extra[0]) << 4);
        },
        45 => {
            bank = bank & (@as(u32, extra[3] & 0x3f) ^ 0x3f);
            bank = bank | extra[1];
        },
        47 => bank = (bank & 0xf) | (@as(u32, extra[0]) << 4),
        49 => {
            if (extra[0] & 1 == 0) {
                cart.prg32((extra[0] >> 4) & 3);
                return;
            }
            bank = (bank & 0xf) | ((@as(u32, extra[0]) & 0xc0) >> 2);
        },
        52 => {
            const value_0: u32 = extra[0];
            bank = bank & (0x1f ^ ((value_0 & 8) << 1));
            bank = bank | (((value_0 & 6) | ((value_0 >> 3) & value_0 & 1)) << 4);
        },
        74, 119, 245 => {
            bank = bank & 0x3f;
            if (cart.mapper == 245) {
                bank = bank | (@as(u32, extra[0] & 2) << 5);
            }
        },
        115 => {
            if (extra[0] & 0x80 != 0) {
                cart.prg32((extra[0] & 7) >> 1);
                return;
            }
        },
        116 => {
            cart.prg8(addr, bank & 0xff);
            if (extra[1] & 2 == 0) {
                cart.prg16(0x8000, 1);
            }
            return;
        },
        215 => {
            if (extra[1] & 0x08 != 0) {
                bank = (bank & 0x1f) | 0x20;
            } else {
                bank = (bank & 0x0f) | (extra[1] & 0x10);
            }
        },
        217 => {
            const block: u32 = @as(u32, extra[1] & 3) << 5;
            if (extra[1] & 0x08 != 0) {
                bank = (bank & 0x1f) | block;
            } else {
                bank = (bank & 0x0f) | block | (extra[1] & 0x10);
            }
        },
        249 => {
            if (extra[0] & 2 != 0) {
                var v: u32 = bank & 0xff;
                if (v < 0x20) {
                    v = (v & 1) | ((v >> 3) & 2) | ((v >> 1) & 4) | ((v << 2) & 8) | ((v << 2) & 0x10);
                } else {
                    v = v - 0x20;
                    v = (v & 3) | ((v >> 1) & 4) | ((v >> 4) & 8) | ((v >> 2) & 0x10) | ((v << 3) & 0x20) | ((v << 2) & 0xc0);
                }
                bank = v;
            }
        },
        else => bank = bank & 0x3f,
    }
    cart.prg8(addr, bank);
}

fn set_table(addr: u32, value: u32) void {
    mirror_table[addr >> 10] = @intCast(value >> 7);
    cart.chr1(addr, value & 0x7f);
    if (bus_slot == addr >> 10) {
        single(value >> 7);
    }
}

fn single(page: u32) void {
    cart.mirror(if (page & 1 != 0) .high else .low);
}

fn chr(addr: u32, value: u32) void {
    var bank = value;
    switch (cart.mapper) {
        12 => bank = bank + (@as(u32, extra[(addr & 0x1000) >> 12]) << 8),
        37 => bank = (bank & 0x7f) | (@as(u32, (extra[0] >> 2) & 1) << 7),
        44 => {
            if (extra[0] < 6) {
                bank = bank & 0x7f;
            }
            bank = bank | (@as(u32, extra[0]) << 7);
        },
        45 => {
            if (extra[2] & 8 != 0) {
                bank = bank & ((@as(u32, 1) << @intCast((extra[2] & 7) + 1)) - 1);
            } else {
                bank = 0;
            }
            bank = bank | extra[0] | (@as(u32, extra[2] & 0xf0) << 4);
        },
        47 => bank = (bank & 0x7f) | (@as(u32, extra[0]) << 7),
        49 => bank = (bank & 0x7f) | ((@as(u32, extra[0]) & 0xc0) << 1),
        52 => {
            const v: u32 = extra[0];
            bank = bank & (0xff ^ ((v & 0x40) << 1));
            bank = bank | ((((v >> 3) & 4) | ((v >> 1) & 2) | ((v >> 6) & (v >> 4) & 1)) << 7);
        },
        74 => {
            if (bank == 8 or bank == 9) {
                cart.chr_memory(addr, cart.chr_extra[0..2048], bank & 1, 1, true);
                return;
            }
        },
        115 => bank = bank | (@as(u32, extra[1] & 1) << 8),
        116 => bank = bank | (@as(u32, extra[0] & 4) << 6),
        118 => {
            set_table(addr, bank);
            return;
        },
        119 => {
            if (bank & 0x40 != 0) {
                cart.chr_memory(addr, cart.chr_extra[0..8192], bank & 0x3f, 1, true);
            } else {
                cart.chr1(addr, bank & 0x3f);
            }
            return;
        },
        215 => {
            if (extra[1] & 0x04 != 0) {
                bank = bank | 0x100;
            } else {
                bank = (bank & 0x7f) | (@as(u32, extra[1] & 0x10) << 3);
            }
        },
        217 => {
            const block: u32 = @as(u32, extra[1] & 3) << 8;
            if (extra[1] & 0x08 != 0) {
                bank = bank | block;
            } else {
                bank = (bank & 0x7f) | block | (@as(u32, extra[1] & 0x10) << 3);
            }
        },
        245 => {
            extra[0] = @truncate(bank);
            fix_prg();
            return;
        },
        249 => {
            if (extra[0] & 2 != 0) {
                bank = (bank & 3) | ((bank >> 1) & 4) | ((bank >> 4) & 8) | ((bank >> 2) & 0x10) | ((bank << 3) & 0x20) | ((bank << 2) & 0xc0);
                bank = bank & 0xff;
            }
        },
        else => {},
    }
    cart.chr1(addr, bank);
}

fn chr_base() u32 {
    return @as(u32, command & 0x80) << 5;
}

fn fix_prg() void {
    if (command & 0x40 != 0) {
        prg(0xc000, banks[6]);
        prg(0x8000, ~@as(u32, 1));
    } else {
        prg(0x8000, banks[6]);
        prg(0xc000, ~@as(u32, 1));
    }
    prg(0xa000, banks[7]);
    prg(0xe000, ~@as(u32, 0));
}

fn fix_chr() void {
    const base = chr_base();
    chr(base, banks[0] & 0xfe);
    chr(base ^ 0x400, banks[0] | 1);
    chr(base ^ 0x800, banks[1] & 0xfe);
    chr(base ^ 0xc00, banks[1] | 1);
    chr(base ^ 0x1000, banks[2]);
    chr(base ^ 0x1400, banks[3]);
    chr(base ^ 0x1800, banks[4]);
    chr(base ^ 0x1c00, banks[5]);
}

fn fix() void {
    fix_prg();
    fix_chr();
}

fn command_write(addr: u16, value: u8) void {
    switch (addr & 0xe001) {
        0x8000 => {
            const old = command;
            command = value;
            if ((old ^ value) & 0x40 != 0) {
                fix_prg();
            }
            if ((old ^ value) & 0x80 != 0) {
                fix_chr();
            }
        },
        0x8001 => {
            const base = chr_base();
            const slot: u32 = command & 7;
            banks[slot] = value;
            switch (slot) {
                0, 1 => {
                    chr(base ^ (slot * 0x800), value & 0xfe);
                    chr(base ^ (slot * 0x800 + 0x400), value | 1);
                },
                2, 3, 4, 5 => chr(base ^ (0x1000 + (slot - 2) * 0x400), value),
                6 => prg(if (command & 0x40 != 0) 0xc000 else 0x8000, value),
                else => prg(0xa000, value),
            }
        },
        0xa000 => {
            mirror_register = value & 1;
            if (cart.mapper != 118) {
                cart.mirror_bit(mirror_register ^ 1);
            }
        },
        0xa001 => protect = value,
        else => {},
    }
}

fn irq_write(addr: u16, value: u8) void {
    switch (addr & 0xe001) {
        0xc000 => latch_value = value,
        0xc001 => reload = true,
        0xe000 => {
            cpu.irq_end(cpu.IRQ_EXTERNAL);
            irq_enabled = false;
        },
        0xe001 => irq_enabled = true,
        else => {},
    }
}

fn standard_write(addr: u16, value: u8) void {
    if (addr >= 0xc000) {
        irq_write(addr, value);
    } else {
        command_write(addr, value);
    }
}

fn scrambled_215(addr: u16, value: u8) void {
    switch (addr & 0xe001) {
        0xe000 => {
            cpu.irq_end(cpu.IRQ_EXTERNAL);
            irq_enabled = false;
        },
        0xe001 => counter = value,
        0xc001 => irq_enabled = true,
        0xc000 => command_write(0xa000, value | (value >> 7)),
        0xa000 => {
            command_write(0x8000, (value & 0xc0) | permutation_215[value & 7]);
            command_pending = true;
        },
        0x8001 => scrambled_data(value),
        else => {},
    }
}

fn scrambled_data(value: u8) void {
    if (!command_pending or (extra[0] & 0x80 != 0 and (command & 7) >= 6)) {
        return;
    }
    command_write(0x8001, value);
    command_pending = false;
}

fn scrambled_217(addr: u16, value: u8) void {
    switch (addr & 0xe001) {
        0x8000 => counter = value,
        0xe000 => {
            cpu.irq_end(cpu.IRQ_EXTERNAL);
            irq_enabled = false;
        },
        0xc001 => irq_enabled = true,
        0xa001 => command_write(0xa000, value),
        0x8001 => {
            command_write(0x8000, (value & 0xc0) | permutation_217[value & 7]);
            command_pending = true;
        },
        0xa000 => scrambled_data(value),
        else => {},
    }
}

pub fn power() void {
    command = 0;
    protect = 0;
    mirror_register = 0;
    extra = @splat(0);
    extra_index = 0;
    command_pending = false;
    counter = 0;
    latch_value = 0;
    irq_enabled = false;
    reload = false;
    bus_slot = 0;
    mirror_table = @splat(0);
    banks = .{ 0, 2, 4, 5, 6, 7, 0, 1 };
    switch (cart.mapper) {
        116 => extra[1] = 2,
        215 => {
            extra[1] = 0xff;
            extra[2] = 4;
        },
        217 => {
            extra[1] = 0xff;
            extra[2] = 3;
        },
        else => {},
    }
    if (work_ram != 0) {
        cart.ram(0x6000, 0, work_ram);
    }
    switch (cart.mapper) {
        4 => {
            mirror_register = (cart.mirroring & 1) ^ 1;
            cart.mirror_bit(cart.mirroring & 1);
        },
        else => cart.mirror(.vertical),
    }
    fix();
}

pub fn write(addr: u16, value: u8) bool {
    switch (cart.mapper) {
        12 => {
            if (addr >= 0x4100 and addr < 0x6000) {
                extra[0] = value & 1;
                extra[1] = (value & 0x10) >> 4;
                return true;
            }
        },
        37 => {
            if (addr >= 0x6000 and addr < 0x8000) {
                extra[0] = value & 7;
                fix();
                return true;
            }
        },
        44 => {
            if (addr >= 0xa000 and addr < 0xc000 and addr & 1 != 0) {
                extra[0] = value & 7;
                fix();
                return true;
            }
        },
        45 => {
            if (addr >= 0x6000 and addr < 0x8000) {
                if (extra[3] & 0x40 != 0) {
                    cart.wram[addr - 0x6000] = value;
                } else {
                    extra[extra_index] = value;
                    extra_index = (extra_index + 1) & 3;
                    fix();
                }
                return true;
            }
        },
        47 => {
            if (addr >= 0x6000 and addr < 0x8000) {
                extra[0] = value & 1;
                fix();
                return true;
            }
        },
        49 => {
            if (addr >= 0x6000 and addr < 0x8000) {
                if (protect & 0x80 != 0) {
                    extra[0] = value;
                    fix();
                }
                return true;
            }
        },
        52 => {
            if (addr >= 0x6000 and addr < 0x8000) {
                if (extra[1] != 0) {
                    cart.wram[addr - 0x6000] = value;
                } else {
                    extra[1] = 1;
                    extra[0] = value;
                    fix();
                }
                return true;
            }
        },
        115 => {
            if (addr >= 0x6000 and addr < 0x8000) {
                if (addr == 0x6000) {
                    extra[0] = value;
                } else if (addr == 0x6001) {
                    extra[1] = value;
                }
                fix_prg();
                return true;
            }
        },
        116 => {
            if ((addr >= 0x4020 and addr < 0x8000) or (addr >= 0xa000 and addr < 0xc000)) {
                if (addr == 0x4100) {
                    extra[0] = value;
                    cart.mirror_bit(value & 1);
                } else if (addr == 0x4141) {
                    extra[1] = value;
                }
                if (addr < 0x8000) {
                    fix();
                }
                return true;
            }
        },
        215, 217 => {
            if (addr >= 0x5000 and addr < 0x8000) {
                special_register(addr, value);
                return true;
            }
            if (addr >= 0x8000 and extra[2] != 0) {
                if (cart.mapper == 215) {
                    scrambled_215(addr, value);
                } else {
                    scrambled_217(addr, value);
                }
                return true;
            }
        },
        249 => {
            if (addr == 0x5000) {
                extra[0] = value;
                fix();
                return true;
            }
        },
        250 => {
            if (addr >= 0x8000) {
                standard_write((addr & 0xe000) | ((addr & 0x400) >> 10), @truncate(addr));
                return true;
            }
        },
        else => {},
    }
    if (addr >= 0x8000) {
        standard_write(addr, value);
        return true;
    }
    return false;
}

fn special_register(addr: u16, value: u8) void {
    switch (addr) {
        0x5000 => {
            extra[0] = value;
            const block: u32 = if (cart.mapper == 215) extra[1] & 0x10 else @as(u32, extra[1] & 3) << 4;
            if (value & 0x80 != 0) {
                cart.prg16(0x8000, (value & 0x0f) | block);
                cart.prg16(0xc000, (value & 0x0f) | block);
            } else {
                fix_prg();
            }
        },
        0x5001 => {
            extra[1] = value;
            if (cart.mapper == 215) {
                fix_chr();
            } else {
                fix_prg();
            }
        },
        0x5007 => {
            extra[2] = value;
            if (cart.mapper == 215) {
                command = 0;
                counter = 0;
                latch_value = 0;
                irq_enabled = false;
                banks = .{ 0, 2, 4, 5, 6, 7, 0, 1 };
                fix();
            }
        },
        else => {},
    }
}

pub fn hblank() void {
    const before = counter;
    if (before == 0 or reload) {
        counter = latch_value;
        reload = false;
    } else {
        counter = counter - 1;
    }
    if (before != 0 and counter == 0 and irq_enabled) {
        cpu.irq_begin(cpu.IRQ_EXTERNAL);
    }
}

pub fn ppu_fetch(addr: u32) void {
    if (cart.mapper != 118) {
        return;
    }
    bus_slot = (addr & 0x1fff) >> 10;
    single(mirror_table[bus_slot]);
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &command,
        &mirror_register,
        &protect,
        &banks,
        &extra,
        &extra_index,
        &command_pending,
        &counter,
        &latch_value,
        &irq_enabled,
        &reload,
        &bus_slot,
        &mirror_table,
        &work_ram,
    });
}
