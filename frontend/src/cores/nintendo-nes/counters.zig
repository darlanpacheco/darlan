const cart = @import("cart.zig");
const cpu = @import("cpu/x86_64/m6502.zig");
const eeprom = @import("eeprom.zig");
const expansion = @import("expansion.zig");
const ppu = @import("ppu.zig");

var r: [16]u8 = @splat(0);
var chr_banks: [8]u16 = @splat(0);
var command: u8 = 0;
var command_pending = false;
var mirror_value: u8 = 0;
var counter: u32 = 0;
var latch: u32 = 0;
var enabled = false;
var accumulator: u32 = 0;
var mode: u8 = 0;
var toggle = false;
var reload_mode = false;
var bus_slot: u32 = 0;
var last_bus: u32 = 0;
var rises: u32 = 0;
var mirror_table: [8]u8 = @splat(0);
var names: [4]u16 = @splat(0);
var factors: [2]u8 = @splat(0xff);
var spare: u8 = 0xff;
var jumper: u8 = 0;

const protection_208 = [256]u8{
    0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x49, 0x19, 0x09, 0x59, 0x49, 0x19, 0x09,
    0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x51, 0x41, 0x11, 0x01, 0x51, 0x41, 0x11, 0x01,
    0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x49, 0x19, 0x09, 0x59, 0x49, 0x19, 0x09,
    0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x51, 0x41, 0x11, 0x01, 0x51, 0x41, 0x11, 0x01,
    0x00, 0x10, 0x40, 0x50, 0x00, 0x10, 0x40, 0x50, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x08, 0x18, 0x48, 0x58, 0x08, 0x18, 0x48, 0x58, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x10, 0x40, 0x50, 0x00, 0x10, 0x40, 0x50, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x08, 0x18, 0x48, 0x58, 0x08, 0x18, 0x48, 0x58, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x58, 0x48, 0x18, 0x08, 0x58, 0x48, 0x18, 0x08,
    0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x50, 0x40, 0x10, 0x00, 0x50, 0x40, 0x10, 0x00,
    0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x58, 0x48, 0x18, 0x08, 0x58, 0x48, 0x18, 0x08,
    0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x59, 0x50, 0x40, 0x10, 0x00, 0x50, 0x40, 0x10, 0x00,
    0x01, 0x11, 0x41, 0x51, 0x01, 0x11, 0x41, 0x51, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x09, 0x19, 0x49, 0x59, 0x09, 0x19, 0x49, 0x59, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x01, 0x11, 0x41, 0x51, 0x01, 0x11, 0x41, 0x51, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x09, 0x19, 0x49, 0x59, 0x09, 0x19, 0x49, 0x59, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
};

fn irq() void {
    cpu.irq_begin(cpu.IRQ_EXTERNAL);
}

fn quiet() void {
    cpu.irq_end(cpu.IRQ_EXTERNAL);
}

fn ones() u32 {
    return ~@as(u32, 0);
}

fn work_ram() void {
    cart.ram(0x6000, 0, 0x2000);
}

fn single(value: u32) void {
    cart.mirror(if (value != 0) .high else .low);
}

fn horizontal_if_set(value: u32) void {
    cart.mirror(if (value != 0) .horizontal else .vertical);
}

fn chr_1k() void {
    for (0..8) |i| {
        cart.chr1(@intCast(i * 0x400), chr_banks[i]);
    }
}

fn prg_8k(count: usize) void {
    for (0..count) |i| {
        cart.prg8(@intCast(0x8000 + i * 0x2000), r[i]);
    }
}

fn identity() void {
    for (0..8) |i| {
        chr_banks[i] = @intCast(i);
    }
}

pub fn power() void {
    r = @splat(0);
    chr_banks = @splat(0);
    command = 0;
    command_pending = false;
    mirror_value = 0;
    counter = 0;
    latch = 0;
    enabled = false;
    accumulator = 0;
    mode = 0;
    toggle = false;
    reload_mode = false;
    bus_slot = 0;
    last_bus = 0;
    rises = 0;
    mirror_table = @splat(0);
    names = @splat(0);
    factors = @splat(0xff);
    spare = 0xff;
    jumper = 0;
    switch (cart.mapper) {
        6, 17 => {
            identity();
            r = .{ 0, 1, 0xfe, 0xff, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
            r[9] = ((cart.mirroring & 1) << 4) ^ 0x10;
            mode = 1;
            mirror_ffe();
            sync_ffe();
            work_ram();
        },
        16, 159 => {
            eeprom.power(if (cart.mapper == 16) 2 else 1);
            identity();
            bandai_chr();
            cart.prg16(0x8000, 0);
            cart.prg16(0xc000, 0xf);
            cart.mirror(.vertical);
        },
        153 => {
            identity();
            bandai_153();
            if (cart.chr_size <= 8192) {
                cart.chr8(0);
            }
            cart.mirror(.vertical);
            work_ram();
        },
        18 => {
            identity();
            r[0] = 0;
            r[1] = 1;
            r[2] = 0xfe;
            r[3] = 0xff;
            prg_8k(4);
            chr_1k();
            cart.mirror(.horizontal);
            work_ram();
        },
        19, 210 => {
            if (cart.mapper == 19) {
                names = @splat(0xff);
                for (0..4) |i| {
                    namco_nametable(i, 0xff);
                }
            }
            r[0] = 0;
            r[1] = 0;
            r[2] = 0;
            mode = 0xff;
            identity();
            for (0..8) |i| {
                namco_chr(i, @intCast(i));
            }
            prg_8k(3);
            cart.prg8(0xe000, 0x3f);
            work_ram();
            expansion.namco_ram = cart.wram[8192..8320];
            if (!cart.battery) {
                @memset(cart.wram[0..8320], 0);
            }
        },
        32 => {
            identity();
            r[0] = 0;
            r[1] = 1;
            cart.prg16(0xc000, 0x7f);
            irem_prg();
            chr_1k();
            cart.mirror(.vertical);
            work_ram();
        },
        33, 48 => {
            r[0] = 0;
            r[1] = 1;
            taito_prg();
            taito_chr();
            taito_mirror();
            cart.prg16(0xc000, if (cart.mapper == 48) 0x7f else 0x1f);
        },
        40 => {
            cart.chr8(0);
            cart.prg8(0x6000, 6);
            cart.prg8(0x8000, 4);
            cart.prg8(0xa000, 5);
            cart.prg8(0xc000, 0);
            cart.prg8(0xe000, 7);
            counter = 4095;
        },
        42 => {
            cart.prg8(0x8000, 0xc);
            cart.prg8(0xa000, 0xd);
            cart.prg8(0xc000, 0xe);
            cart.prg8(0xe000, 0xf);
            sync_42();
        },
        64, 158 => {
            for (0..11) |i| {
                r[i] = 0xff;
            }
            cart.mirror(.vertical);
            sync_rambo();
            cart.prg8(0xe000, 0xff);
        },
        65 => {
            identity();
            r[0] = 0;
            r[1] = 1;
            r[2] = 0xfe;
            prg_8k(3);
            chr_1k();
            cart.mirror_bit(cart.mirroring & 1);
            cart.prg8(0xe000, 0xff);
        },
        67 => {
            identity();
            cart.mirror(.vertical);
            cart.prg16(0x8000, 0);
            for (0..4) |i| {
                cart.chr2(@intCast(i * 0x800), @intCast(i));
            }
            cart.prg16(0xc000, ones());
        },
        68 => {
            r[0] = 0;
            r[1] = 1;
            r[2] = 2;
            r[3] = 3;
            cart.prg16(0x8000, 0);
            sync_68();
            cart.prg16(0xc000, ones());
            work_ram();
            if (!cart.battery) {
                @memset(cart.wram[0..8192], 0);
            }
        },
        69 => {
            identity();
            r[0] = 0x3f;
            r[1] = 0x3f;
            r[2] = 0x3f;
            chr_1k();
            sunsoft_prg();
            cart.mirror_bit(if (cart.mirroring != 0) 1 else 0);
            cart.prg8(0xe000, 0x3f);
        },
        80, 207 => {
            r[0] = 0;
            r[1] = 1;
            r[2] = 2;
            cart.prg8(0xe000, ones());
            prg_8k(3);
            taito_x1_chr();
            if (!cart.battery) {
                @memset(cart.wram[0..128], 0xff);
            }
        },
        82 => {
            r[0] = 0;
            r[1] = 1;
            r[2] = 2;
            cart.prg8(0xe000, 0xff >> 2);
            prg_8k(3);
            x1017_chr();
            work_ram();
        },
        90, 160, 209 => {
            @memset(r[0..4], 0xff);
            chr_banks = @splat(0xffff);
            mirror_value = 0xff;
            command = 0xff;
            r[8] = 0xff;
            r[9] = 0xff;
            r[10] = 0xff;
            r[11] = 0xff;
            tek_prg();
            tek_chr();
        },
        114 => {
            command = 0xff;
            @memset(r[0..8], 0xff);
            r[8] = 0xff;
            chr_114();
            prg_114();
            cart.prg16(0xc000, ones());
            cart.mirror(.horizontal);
        },
        117 => {
            counter = 0xff;
            latch = 0xff;
            mode = 3;
            @memset(r[0..4], 0xff);
            chr_banks = @splat(0xff);
            chr_1k();
            prg_8k(4);
        },
        163 => {
            r[0] = 0x8f;
            r[1] = 0;
            r[2] = 0;
            r[3] = 1;
            toggle = true;
            sync_163();
            work_ram();
        },
        182 => {
            @memset(r[0..8], 0xff);
            sync_182();
            cart.prg16(0xc000, ones());
        },
        187 => sync_187(),
        189 => {
            r = .{ 0, 2, 4, 5, 6, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
            sync_189();
        },
        190 => {
            r[0] = 0;
            r[1] = 1;
            r[2] = 2;
            r[3] = 3;
            sync_190();
            cart.prg16(0xc000, 0);
            work_ram();
        },
        208 => cart.prg32(3),
        222 => {
            identity();
            r[0] = 0;
            r[1] = 1;
            cart.prg16(0xc000, 0x7f);
            prg_8k(2);
            chr_1k();
        },
        248 => {
            r = .{ 0, 1, 4, 5, 6, 7, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0 };
            horizontal_if_set((cart.mirroring & 1) ^ 1);
            cart.prg16(0xc000, 0x7f);
            prg_248();
            chr_248();
        },
        else => {},
    }
}

fn mirror_ffe() void {
    if (toggle) {
        horizontal_if_set((r[9] >> 4) & 1);
    } else {
        single((r[8] >> 4) & 1);
    }
}

fn sync_ffe() void {
    if (mode == 0) {
        prg_8k(4);
        chr_1k();
    } else {
        cart.prg16(0x8000, (command >> 2) & 0x3f);
        cart.prg16(0xc000, 7);
        cart.chr8(command & 3);
    }
}

fn write_ffe(addr: u16, value: u8) void {
    if (addr >= 0x8000) {
        command = value;
        sync_ffe();
        return;
    }
    switch (addr) {
        0x42fe => {
            toggle = false;
            r[8] = value;
            mirror_ffe();
        },
        0x42ff => {
            toggle = true;
            r[9] = value;
            mirror_ffe();
        },
        0x4501 => {
            enabled = value & 1 != 0;
            quiet();
        },
        0x4502 => {
            counter = (counter & 0xff00) | value;
            quiet();
        },
        0x4503 => {
            counter = (counter & 0x00ff) | (@as(u32, value) << 8);
            enabled = true;
            quiet();
        },
        0x4504, 0x4505, 0x4506, 0x4507 => {
            r[addr - 0x4504] = value;
            sync_ffe();
        },
        0x4510, 0x4511, 0x4512, 0x4513, 0x4514, 0x4515, 0x4516, 0x4517 => {
            chr_banks[addr - 0x4510] = value;
            sync_ffe();
        },
        else => {},
    }
}

fn bandai_chr() void {
    if (cart.chr_size <= 8192) {
        cart.chr8(0);
    } else {
        chr_1k();
    }
}

fn bandai_153() void {
    const base: u32 = @as(u32, chr_banks[0] & 1) << 4;
    cart.prg16(0x8000, (r[0] & 0xf) | base);
    cart.prg16(0xc000, base | 0xf);
}

fn write_bandai(addr: u16, value: u8) void {
    const register = addr & 0xf;
    const large = cart.mapper == 153;
    switch (register) {
        0, 1, 2, 3, 4, 5, 6, 7 => {
            chr_banks[register] = value;
            if (large) {
                bandai_153();
            } else {
                bandai_chr();
            }
        },
        8 => {
            if (large) {
                r[0] = value;
                bandai_153();
            } else {
                cart.prg16(0x8000, value & 0xf);
            }
        },
        9 => cart.mirror_two_bits(value),
        0xa => {
            quiet();
            enabled = value & 1 != 0;
            counter = latch;
        },
        0xb => latch = (latch & 0xff00) | value,
        0xc => latch = (latch & 0x00ff) | (@as(u32, value) << 8),
        0xd => {
            if (!large) {
                const scl = value & 0x20 != 0;
                eeprom.bus(scl, value & 0x80 != 0 or value & 0x40 != 0);
            }
        },
        else => {},
    }
}

fn write_jaleco(addr: u16, value: u8) void {
    const a: u32 = addr & 0xf003;
    const shift: u3 = @intCast((a & 1) << 2);
    const keep: u8 = @as(u8, 0xf0) >> shift;
    if (a >= 0x8000 and a <= 0x9001) {
        const slot = (((a >> 1) & 1) | ((a - 0x8000) >> 11)) & 3;
        r[slot] = (r[slot] & keep) | ((value & 0xf) << shift);
        prg_8k(4);
    } else if (a >= 0xa000 and a <= 0xd003) {
        const slot = (((a >> 1) & 1) | ((a - 0xa000) >> 11)) & 7;
        chr_banks[slot] = (chr_banks[slot] & keep) | ((value & 0xf) << shift);
        chr_1k();
    } else {
        const digit: u32 = value & 0xf;
        switch (a) {
            0xe000 => latch = (latch & 0xfff0) | digit,
            0xe001 => latch = (latch & 0xff0f) | (digit << 4),
            0xe002 => latch = (latch & 0xf0ff) | (digit << 8),
            0xe003 => latch = (latch & 0x0fff) | (digit << 12),
            0xf000 => counter = latch,
            0xf001 => {
                enabled = value & 1 != 0;
                quiet();
            },
            0xf002 => {
                if (value & 2 != 0) {
                    cart.mirror(.low);
                } else {
                    cart.mirror_bit(value & 1);
                }
            },
            else => {},
        }
    }
}

fn namco_nametable(slot: usize, value: u8) void {
    names[slot] = value;
    if (value >= 0xe0) {
        cart.nametable(slot, cart.ciram_page(value & 1), true);
    } else {
        cart.nametable(slot, cart.chr_pointer(value), false);
    }
}

fn namco_chr(slot: usize, value: u8) void {
    chr_banks[slot] = value;
    const low_half = slot >> 2;
    const allowed = (mode >> @intCast(low_half + 6)) & 1 != 0;
    if (cart.mapper == 19 and !allowed and value >= 0xe0) {
        return;
    }
    cart.chr1(@intCast(slot * 0x400), value);
}

fn write_namco(addr: u16, value: u8) void {
    const a: u32 = addr & 0xf800;
    const full = cart.mapper == 19;
    if (full and addr >= 0xc000 and addr < 0xe000) {
        namco_nametable((a - 0xc000) >> 11, value);
        return;
    }
    if (a >= 0x8000 and a <= 0xb800) {
        namco_chr((a - 0x8000) >> 11, value);
        return;
    }
    switch (a) {
        0x4800 => {
            if (command & 0x40 != 0) {
                expansion.namco_write(command, value);
            }
            expansion.namco_ram[command & 0x7f] = value;
            step_namco();
        },
        0xf800 => command = value,
        0x5000 => {
            counter = (counter & 0xff00) | value;
            quiet();
        },
        0x5800 => {
            counter = (counter & 0x00ff) | (@as(u32, value & 0x7f) << 8);
            enabled = value & 0x80 != 0;
            quiet();
        },
        0xe000 => {
            r[0] = value & 0x3f;
            prg_8k(3);
        },
        0xe800 => {
            mode = value & 0xc0;
            for (0..8) |i| {
                namco_chr(i, @truncate(chr_banks[i]));
            }
            r[1] = value & 0x3f;
            prg_8k(3);
        },
        0xf000 => {
            r[2] = value & 0x3f;
            prg_8k(3);
        },
        else => {},
    }
}

fn step_namco() void {
    if (command & 0x80 != 0) {
        command = (command & 0x80) | ((command +% 1) & 0x7f);
    }
}

fn irem_prg() void {
    if (mirror_value & 2 != 0) {
        cart.prg8(0xc000, r[0]);
        cart.prg8(0x8000, 0xfe);
    } else {
        cart.prg8(0x8000, r[0]);
        cart.prg8(0xc000, 0xfe);
    }
    cart.prg8(0xa000, r[1]);
}

fn taito_prg() void {
    const mask: u8 = if (cart.mapper == 48) 0xff else 0x3f;
    cart.prg8(0x8000, r[0] & mask);
    cart.prg8(0xa000, r[1] & mask);
}

fn taito_chr() void {
    for (0..4) |i| {
        cart.chr1(@intCast(0x1000 + i * 0x400), chr_banks[i]);
    }
    cart.chr2(0x0000, chr_banks[4]);
    cart.chr2(0x0800, chr_banks[5]);
}

fn taito_mirror() void {
    const source = if (cart.mapper == 48) mirror_value else r[0];
    horizontal_if_set((source >> 6) & 1);
}

fn write_taito(addr: u16, value: u8) void {
    const a: u32 = addr & 0xf003;
    if (cart.mapper == 48 and addr >= 0xc000) {
        switch (a) {
            0xc000 => latch = value,
            0xc001 => counter = latch,
            0xc002 => enabled = true,
            0xc003 => {
                enabled = false;
                quiet();
            },
            0xe000 => {
                mirror_value = value;
                taito_mirror();
            },
            else => {},
        }
        return;
    }
    if (a >= 0xa000 and a <= 0xa003) {
        chr_banks[a & 3] = value;
        taito_chr();
        return;
    }
    switch (a) {
        0x8000 => {
            r[0] = value;
            taito_prg();
            taito_mirror();
        },
        0x8001 => {
            r[1] = value;
            taito_prg();
        },
        0x8002 => {
            chr_banks[4] = value;
            taito_chr();
        },
        0x8003 => {
            chr_banks[5] = value;
            taito_chr();
        },
        else => {},
    }
}

fn sync_42() void {
    cart.chr8(command);
    cart.prg8(0x6000, r[0] & 0xf);
    horizontal_if_set(r[1] & 8);
}

fn rambo_chr(addr: u32, value: u8) void {
    if (cart.mapper == 158) {
        mirror_table[addr >> 10] = value >> 7;
        if (bus_slot == addr >> 10) {
            single(value >> 7);
        }
    }
    cart.chr1(addr, value);
}

fn sync_rambo() void {
    if (command & 0x20 != 0) {
        rambo_chr(0x0000, r[0]);
        rambo_chr(0x0800, r[1]);
        rambo_chr(0x0400, r[8]);
        rambo_chr(0x0c00, r[9]);
    } else {
        rambo_chr(0x0000, r[0] & 0xfe);
        rambo_chr(0x0400, (r[0] & 0xfe) | 1);
        rambo_chr(0x0800, r[1] & 0xfe);
        rambo_chr(0x0c00, (r[1] & 0xfe) | 1);
    }
    for (0..4) |i| {
        rambo_chr(@intCast(0x1000 + i * 0x400), r[2 + i]);
    }
    cart.prg8(0x8000, r[6]);
    cart.prg8(0xa000, r[7]);
    cart.prg8(0xc000, r[10]);
}

fn write_rambo(addr: u16, value: u8) void {
    switch (addr & 0xf001) {
        0xa000 => {
            if (cart.mapper != 158) {
                cart.mirror_bit((value & 1) ^ 1);
            }
        },
        0x8000 => command = value,
        0x8001 => {
            const slot = command & 0xf;
            if (slot < 10) {
                r[slot] = value;
            } else if (slot == 0xf) {
                r[10] = value;
            }
            sync_rambo();
        },
        0xc000 => {
            latch = value;
            if (reload_mode) {
                counter = latch;
            }
        },
        0xc001 => {
            reload_mode = true;
            counter = latch;
            mode = value & 1;
        },
        0xe000 => {
            enabled = false;
            quiet();
            if (reload_mode) {
                counter = latch;
            }
        },
        0xe001 => {
            enabled = true;
            if (reload_mode) {
                counter = latch;
            }
        },
        else => {},
    }
}

fn sync_68() void {
    if (mirror_value & 0x10 == 0) {
        cart.mirror_two_bits(mirror_value);
    } else {
        const layout = [4][4]u1{ .{ 0, 1, 0, 1 }, .{ 0, 0, 1, 1 }, .{ 0, 0, 0, 0 }, .{ 1, 1, 1, 1 } };
        for (0..4) |i| {
            const bank: u32 = @as(u32, r[4 + @as(usize, layout[mirror_value & 3][i])]) | 0x80;
            cart.nametable(i, cart.chr_pointer(bank), false);
        }
    }
    for (0..4) |i| {
        cart.chr2(@intCast(i << 11), r[i]);
    }
}

fn sunsoft_prg() void {
    if (mode & 0x40 != 0) {
        if (mode & 0x80 != 0) {
            work_ram();
        } else {
            cart.unmap(0x6000, 0x2000);
        }
    } else {
        cart.prg8(0x6000, mode);
    }
    prg_8k(3);
}

fn write_sunsoft(addr: u16, value: u8) void {
    switch (addr & 0xe000) {
        0x8000 => command = value,
        0xa000 => {
            const register = command & 0xf;
            if (register < 8) {
                chr_banks[register] = value;
                chr_1k();
                return;
            }
            switch (register) {
                8 => {
                    mode = value;
                    sunsoft_prg();
                },
                9, 10, 11 => {
                    r[register - 9] = value & 0x3f;
                    sunsoft_prg();
                },
                12 => cart.mirror_two_bits(value),
                13 => {
                    mirror_value = value;
                    quiet();
                },
                14 => counter = (counter & 0xff00) | value,
                else => counter = (counter & 0x00ff) | (@as(u32, value) << 8),
            }
        },
        0xc000 => expansion.sunsoft_address(value),
        0xe000 => expansion.sunsoft_data(value),
        else => {},
    }
}

fn taito_x1_chr() void {
    cart.chr2(0x0000, (r[3] >> 1) & 0x3f);
    cart.chr2(0x0800, (r[4] >> 1) & 0x3f);
    for (0..4) |i| {
        cart.chr1(@intCast(0x1000 + i * 0x400), r[5 + i]);
    }
    if (cart.mapper == 207) {
        mirror_table[0] = r[3] >> 7;
        mirror_table[1] = r[3] >> 7;
        mirror_table[2] = r[4] >> 7;
        mirror_table[3] = r[4] >> 7;
        for (0..4) |i| {
            mirror_table[4 + i] = r[5 + i] >> 7;
        }
        single(mirror_table[bus_slot]);
    } else {
        cart.mirror_bit(mirror_value & 1);
    }
}

fn write_x1(addr: u16, value: u8) void {
    if (addr >= 0x7f00 and addr < 0x8000) {
        if (command == 0xa3) {
            cart.wram[addr & 0x7f] = value;
        }
        return;
    }
    if (addr < 0x7ef0 or addr > 0x7eff) {
        return;
    }
    const register = addr & 0xf;
    switch (register) {
        0, 1, 2, 3, 4, 5 => {
            r[3 + register] = value;
            taito_x1_chr();
        },
        6, 7 => {
            mirror_value = value & 1;
            taito_x1_chr();
        },
        8, 9 => command = value,
        else => {
            r[(register - 0xa) >> 1] = value;
            prg_8k(3);
        },
    }
}

fn x1017_chr() void {
    cart.mirror_bit(mirror_value & 1);
    const flip: u32 = @as(u32, mirror_value & 2) << 11;
    for (0..2) |i| {
        cart.chr2(@as(u32, @intCast(i << 11)) | flip, r[3 + i] >> 1);
    }
    for (0..4) |i| {
        cart.chr1(@as(u32, @intCast(i << 10)) | (flip ^ 0x1000), r[5 + i]);
    }
}

fn write_x1017(addr: u16, value: u8) void {
    if (addr >= 0x7ef0 and addr <= 0x7ef5) {
        r[3 + (addr - 0x7ef0)] = value;
        x1017_chr();
        return;
    }
    switch (addr) {
        0x7ef6 => {
            mirror_value = value & 3;
            x1017_chr();
        },
        0x7efa, 0x7efb, 0x7efc => {
            r[addr - 0x7efa] = value >> 2;
            prg_8k(3);
        },
        else => {},
    }
}

fn tek_mirror() void {
    const control = r[8];
    if (control & 0x20 != 0 and cart.mapper == 209) {
        for (0..4) |i| {
            const name: u32 = names[i];
            const from_rom = control & 0x40 != 0 or (r[10] & 0x80) != (name & 0x80);
            if (from_rom) {
                cart.nametable(i, cart.chr_pointer(name), false);
            } else {
                cart.nametable(i, cart.ciram_page(name & 1), true);
            }
        }
    } else {
        cart.mirror_two_bits(r[9]);
    }
}

fn tek_prg() void {
    switch (r[8] & 3) {
        1 => {
            cart.prg16(0x8000, r[0]);
            cart.prg16(0xc000, r[2]);
        },
        2 => {
            if (r[8] & 4 != 0) {
                prg_8k(4);
            } else {
                if (r[8] & 0x80 != 0) {
                    cart.prg8(0x6000, r[3]);
                }
                prg_8k(3);
                cart.prg8(0xe000, ones());
            }
        },
        else => prg_8k(4),
    }
}

fn tek_chr() void {
    switch (r[8] & 0x18) {
        0x00 => cart.chr8(chr_banks[0]),
        0x08 => {
            cart.chr4(0x0000, chr_banks[0]);
            cart.chr4(0x1000, chr_banks[4]);
        },
        0x10 => {
            for (0..4) |i| {
                cart.chr2(@intCast(i * 0x800), chr_banks[i * 2]);
            }
        },
        else => chr_1k(),
    }
}

fn write_tek(addr: u16, value: u8) void {
    if (addr == 0x5800) {
        factors[0] = value;
    } else if (addr == 0x5801) {
        factors[1] = value;
    } else if (addr == 0x5803) {
        spare = value;
    }
    const a: u32 = addr & 0xf007;
    if (a >= 0x8000 and a <= 0x8003) {
        r[a & 3] = value;
        tek_prg();
    } else if (a >= 0x9000 and a <= 0x9007) {
        chr_banks[a & 7] = (chr_banks[a & 7] & 0xff00) | value;
        tek_chr();
    } else if (a >= 0xa000 and a <= 0xa007) {
        chr_banks[a & 7] = (chr_banks[a & 7] & 0x00ff) | (@as(u16, value) << 8);
        tek_chr();
    } else if (a >= 0xb000 and a <= 0xb007) {
        if (a & 4 != 0) {
            names[a & 3] = (names[a & 3] & 0x00ff) | (@as(u16, value) << 8);
        } else {
            names[a & 3] = (names[a & 3] & 0xff00) | value;
        }
        tek_mirror();
    } else if (a >= 0xd000 and a <= 0xdfff) {
        r[8 + (a & 3)] = value;
        tek_prg();
        tek_chr();
        tek_mirror();
    } else {
        switch (a) {
            0xc000 => {
                enabled = value & 1 != 0;
                if (!enabled) {
                    quiet();
                }
            },
            0xc002 => {
                enabled = false;
                quiet();
            },
            0xc003 => enabled = true,
            0xc001 => mode = value,
            0xc004 => accumulator = value ^ jumper,
            0xc005 => counter = value ^ jumper,
            0xc006 => jumper = value,
            else => {},
        }
    }
}

fn tek_count() void {
    if (mode >> 6 == 1) {
        counter = (counter + 1) & 0xff;
        if (counter == 0 and enabled) {
            irq();
        }
    } else if (mode >> 6 == 2) {
        counter = (counter -% 1) & 0xff;
        if (counter == 0xff and enabled) {
            irq();
        }
    }
}

fn tek_clock() void {
    const premask: u32 = if (mode & 4 != 0) 7 else 0xff;
    if (mode >> 6 == 1) {
        accumulator = (accumulator + 1) & 0xff;
        if (accumulator & premask == 0) {
            tek_count();
        }
    } else if (mode >> 6 == 2) {
        accumulator = (accumulator -% 1) & 0xff;
        if (accumulator & premask == premask) {
            tek_count();
        }
    }
}

fn chr_114() void {
    cart.chr2(0x0000, r[0] >> 1);
    cart.chr2(0x0800, r[2] >> 1);
    cart.chr1(0x1000, r[6]);
    cart.chr1(0x1400, r[1]);
    cart.chr1(0x1800, r[7]);
    cart.chr1(0x1c00, r[3]);
}

fn prg_114() void {
    if (r[8] & 0x80 != 0) {
        cart.prg16(0x8000, r[8] & 0x1f);
    } else {
        cart.prg8(0x8000, r[4]);
        cart.prg8(0xa000, r[5]);
    }
}

fn write_114(addr: u16, value: u8) void {
    if (addr <= 0x7fff) {
        r[8] = value;
        prg_114();
    } else if (addr == 0xe003) {
        counter = value;
    } else if (addr == 0xe002) {
        quiet();
    } else {
        switch (addr & 0xe000) {
            0x8000 => cart.mirror_bit((value & 1) ^ 1),
            0xa000 => {
                command = value;
                command_pending = true;
            },
            0xc000 => {
                if (!command_pending) {
                    return;
                }
                const slot = command & 7;
                r[slot] = value;
                if (slot == 4 or slot == 5) {
                    prg_114();
                } else {
                    chr_114();
                }
                command_pending = false;
            },
            else => {},
        }
    }
}

fn write_117(addr: u16, value: u8) void {
    const a: u32 = addr & 0xf00f;
    if (a >= 0xa000 and a <= 0xa007) {
        chr_banks[a & 7] = value;
        chr_1k();
    } else if (a >= 0x8000 and a <= 0x8003) {
        r[a & 3] = value;
        prg_8k(4);
    } else {
        switch (a) {
            0xc001 => latch = value,
            0xc003 => {
                counter = latch;
                mode = mode | 2;
            },
            0xe000 => {
                mode = (mode & ~@as(u8, 1)) | (value & 1);
                quiet();
            },
            0xc002 => quiet(),
            else => {},
        }
    }
}

fn sync_163() void {
    cart.prg32(@as(u32, r[0] & 0xf) | (@as(u32, r[1] & 0xf) << 4));
    cart.chr4(0x0000, r[2]);
    cart.chr4(0x1000, r[3]);
}

fn write_163(addr: u16, value: u8) void {
    switch (addr & 0xf300) {
        0x5000 => {
            r[0] = value;
            if (value & 0x80 == 0 and ppu.scanline < 128) {
                r[2] = 0;
                r[3] = 1;
            }
            sync_163();
        },
        0x5100 => {
            if (addr & 1 != 0) {
                if (toggle and value == 0) {
                    reload_mode = !reload_mode;
                }
                toggle = value != 0;
            } else if (value == 6) {
                r[0] = (r[0] & ~@as(u8, 0x0f)) | 3;
                r[1] = r[1] & ~@as(u8, 0x0f);
                sync_163();
            }
        },
        0x5200 => {
            r[1] = value;
            sync_163();
        },
        0x5300 => command = value,
        else => {},
    }
}

fn sync_182() void {
    cart.mirror_bit((mirror_value & 1) ^ 1);
    cart.chr2(0x0000, r[0] >> 1);
    cart.chr1(0x1400, r[1]);
    cart.chr2(0x0800, r[2] >> 1);
    cart.chr1(0x1c00, r[3]);
    cart.prg8(0x8000, r[4]);
    cart.prg8(0xa000, r[5]);
    cart.chr1(0x1000, r[6]);
    cart.chr1(0x1800, r[7]);
}

fn write_182(addr: u16, value: u8) void {
    switch (addr & 0xf003) {
        0xe003 => {
            counter = value;
            enabled = true;
            quiet();
        },
        0x8001 => {
            mirror_value = value & 1;
            sync_182();
        },
        0xa000 => command = value,
        0xc000 => {
            r[command & 7] = value;
            sync_182();
        },
        else => {},
    }
}

fn sync_187() void {
    const base: u32 = if (command & 0x80 != 0) 0x1000 else 0;
    cart.chr2(base, (0x100 | @as(u32, r[0])) >> 1);
    cart.chr2(0x0800 ^ base, (0x100 | @as(u32, r[1])) >> 1);
    for (0..4) |i| {
        cart.chr1((0x1000 ^ base) + @as(u32, @intCast(i * 0x400)), r[2 + i]);
    }
    if (mode & 0x80 != 0) {
        if (mode & 0x20 != 0) {
            cart.prg32((mode & 0x1f) >> 1);
        } else {
            cart.prg16(0x8000, mode & 0x1f);
            cart.prg16(0xc000, mode & 0x1f);
        }
    } else {
        cart.prg8(0x8000, r[6]);
        cart.prg8(0xc000, ~@as(u32, 1));
        cart.prg8(0xa000, r[7]);
        cart.prg8(0xe000, ones());
    }
}

fn write_187(addr: u16, value: u8) void {
    spare = value;
    if (addr < 0x8000) {
        if (addr == 0x5000) {
            mode = value;
        }
        sync_187();
        return;
    }
    if (addr == 0x8003) {
        if (value == 0x28 or value == 0x2a) {
            jumper = value;
        }
    } else if (addr == 0x8000) {
        jumper = 0;
    }
    switch (addr) {
        0xc000 => {
            latch = value;
            counter = value;
        },
        0xc001 => {
            counter = latch;
            last_bus = 0;
            rises = 0;
        },
        0xe000 => {
            enabled = false;
            quiet();
        },
        0xe001 => enabled = true,
        0xa000 => cart.mirror_bit((value & 1) ^ 1),
        0x8000 => {
            command = value;
            command_pending = true;
        },
        0x8001 => {
            if (command_pending) {
                r[command & 7] = value;
                sync_187();
                command_pending = false;
            }
            if (jumper == 0x28) {
                cart.prg8(0xc000, 0x17);
            }
        },
        else => {},
    }
}

fn sync_189() void {
    cart.prg32(r[8]);
    cart.chr2(0x0000, r[0] >> 1);
    cart.chr2(0x0800, r[1] >> 1);
    for (0..4) |i| {
        cart.chr1(@intCast(0x1000 + i * 0x400), r[2 + i]);
    }
    horizontal_if_set(mirror_value & 1);
}

fn write_189(addr: u16, value: u8) void {
    if (addr & 0xf100 == 0x4100) {
        r[8] = value >> 4;
        sync_189();
    } else if (addr & 0xf100 == 0x6100) {
        r[8] = value & 3;
        sync_189();
    } else {
        switch (addr & 0xe001) {
            0xa000 => {
                mirror_value = value & 1;
                sync_189();
            },
            0x8000 => command = value,
            0x8001 => {
                r[command & 7] = value;
                sync_189();
            },
            0xc000 => latch = value,
            0xc001 => counter = latch,
            0xe000 => {
                enabled = false;
                quiet();
            },
            0xe001 => enabled = true,
            else => {},
        }
    }
}

fn sync_190() void {
    cart.prg16(0x8000, command);
    for (0..4) |i| {
        cart.chr2(@intCast(i * 2048), r[i]);
    }
}

fn write_208(addr: u16, value: u8) void {
    if (addr >= 0x4800 and addr < 0x5000) {
        cart.prg32((value & 1) | ((value >> 3) & 2));
    } else if (addr >= 0x5000 and addr < 0x6000) {
        if (addr <= 0x57ff) {
            command = value;
        } else {
            r[8 + (addr & 3)] = value ^ protection_208[command];
        }
    } else if (addr >= 0x8000) {
        switch (addr & 0xe001) {
            0xc000 => {
                latch = value;
                counter = value;
            },
            0xc001 => {
                counter = latch;
                last_bus = 0;
                rises = 0;
            },
            0xe000 => {
                enabled = false;
                quiet();
            },
            0xe001 => enabled = true,
            0x8000 => mode = value,
            0x8001 => {
                r[mode & 7] = value;
                cart.chr2(0x0000, r[0] >> 1);
                cart.chr2(0x0800, r[1] >> 1);
                for (0..4) |i| {
                    cart.chr1(@intCast(0x1000 + i * 0x400), r[2 + i]);
                }
            },
            else => {},
        }
    }
}

fn write_222(addr: u16, value: u8) void {
    const a: u32 = addr & 0xf003;
    if (a & 0xf000 == 0x8000) {
        r[0] = value;
    } else if (a & 0xf000 == 0xa000) {
        r[1] = value;
    } else {
        switch (a) {
            0xb000 => chr_banks[0] = value,
            0xb002 => chr_banks[1] = value,
            0xc000 => chr_banks[2] = value,
            0xc002 => chr_banks[3] = value,
            0xd000 => chr_banks[4] = value,
            0xd002 => chr_banks[5] = value,
            0xe000 => chr_banks[6] = value,
            0xe002 => chr_banks[7] = value,
            0xf000 => latch = value,
            0xf001 => {
                quiet();
                enabled = false;
                counter = latch;
            },
            0xf002 => enabled = true,
            else => {},
        }
    }
    prg_8k(2);
    chr_1k();
}

fn prg_248() void {
    if (mode & 0x80 != 0) {
        cart.prg16(0x8000, mode & 0xf);
    } else {
        cart.prg8(0x8000, r[6] & 0x1f);
        cart.prg8(0xa000, r[7] & 0x1f);
    }
}

fn chr_248() void {
    cart.chr2(0x0000, r[0]);
    cart.chr2(0x0800, r[1]);
    for (0..4) |i| {
        cart.chr1(@intCast(0x1000 + i * 0x400), r[2 + i]);
    }
}

fn write_248(addr: u16, value: u8) void {
    if (addr < 0x8000) {
        mode = value;
        prg_248();
        return;
    }
    switch (addr & 0xf001) {
        0xa000 => horizontal_if_set(value & 1),
        0xc000 => latch = value,
        0xc001 => counter = latch,
        0xe000 => {
            enabled = false;
            quiet();
        },
        0xe001 => enabled = true,
        0x8000 => command = value,
        0x8001 => {
            const slot = command & 7;
            r[slot] = if (slot < 2) value >> 1 else value;
            if (slot >= 6) {
                prg_248();
            } else {
                chr_248();
            }
        },
        else => {},
    }
}

fn write_40(addr: u16, value: u8) void {
    switch (addr & 0xe000) {
        0x8000 => {
            enabled = false;
            counter = 4095;
            quiet();
        },
        0xa000 => enabled = true,
        0xe000 => cart.prg8(0xc000, value & 7),
        else => {},
    }
}

pub fn write(addr: u16, value: u8) bool {
    const high = addr >= 0x8000;
    switch (cart.mapper) {
        6, 17 => {
            if (!high and (addr < 0x4020 or addr >= 0x6000)) {
                return false;
            }
            write_ffe(addr, value);
        },
        16, 159 => {
            if (addr < 0x6000) {
                return false;
            }
            write_bandai(addr, value);
        },
        153 => {
            if (!high) {
                return false;
            }
            write_bandai(addr, value);
        },
        18 => {
            if (!high) {
                return false;
            }
            write_jaleco(addr, value);
        },
        19, 210 => {
            if (addr >= 0x6000 and !high) {
                return false;
            }
            write_namco(addr, value);
        },
        32 => {
            if (!high) {
                return false;
            }
            switch (addr >> 12) {
                8 => {
                    r[0] = value;
                    irem_prg();
                },
                9 => {
                    mirror_value = value;
                    irem_prg();
                    horizontal_if_set(value & 1);
                },
                0xa => {
                    r[1] = value;
                    irem_prg();
                },
                0xb => {
                    chr_banks[addr & 7] = value;
                    chr_1k();
                },
                else => {},
            }
        },
        33, 48 => {
            if (!high) {
                return false;
            }
            write_taito(addr, value);
        },
        40 => {
            if (!high) {
                return false;
            }
            write_40(addr, value);
        },
        42 => {
            if (addr >= 0x8000 and addr < 0xa000) {
                command = value;
                sync_42();
            } else if (addr >= 0xe000) {
                r[addr & 3] = value;
                if (addr & 3 == 2 and value & 2 == 0) {
                    quiet();
                    counter = 0;
                }
                sync_42();
            } else {
                return false;
            }
        },
        64, 158 => {
            if (!high) {
                return false;
            }
            write_rambo(addr, value);
        },
        65 => {
            if (!high) {
                return false;
            }
            write_65(addr, value);
        },
        67 => {
            if (!high) {
                return false;
            }
            write_67(addr, value);
        },
        68 => {
            if (!high) {
                return false;
            }
            write_68(addr, value);
        },
        69 => {
            if (addr >= 0x6000 and !high) {
                return mode & 0xc0 != 0xc0;
            }
            if (!high) {
                return false;
            }
            write_sunsoft(addr, value);
        },
        80, 207 => write_x1(addr, value),
        82 => {
            if (addr < 0x7ef0 or addr > 0x7efc) {
                return false;
            }
            write_x1017(addr, value);
        },
        90, 160, 209 => {
            if (addr < 0x5000) {
                return false;
            }
            write_tek(addr, value);
        },
        114 => {
            if (addr < 0x6000) {
                return false;
            }
            write_114(addr, value);
        },
        117 => {
            if (!high) {
                return false;
            }
            write_117(addr, value);
        },
        163 => {
            if (addr < 0x5000 or addr >= 0x6000) {
                return false;
            }
            write_163(addr, value);
        },
        182 => {
            if (!high) {
                return false;
            }
            write_182(addr, value);
        },
        187 => {
            if (addr < 0x5000) {
                return false;
            }
            write_187(addr, value);
        },
        189 => {
            if (addr < 0x4120) {
                return false;
            }
            write_189(addr, value);
        },
        190 => {
            if ((addr >= 0x8000 and addr < 0xa000) or (addr >= 0xc000 and addr < 0xe000)) {
                command = @intCast(((addr >> 11) & 8) | (value & 7));
                sync_190();
            } else if (addr >= 0xa000 and addr < 0xc000) {
                r[addr & 3] = value;
                sync_190();
            } else {
                return false;
            }
        },
        208 => write_208(addr, value),
        222 => {
            if (!high) {
                return false;
            }
            write_222(addr, value);
        },
        248 => {
            if (addr < 0x6000 or (addr >= 0x7000 and !high)) {
                return false;
            }
            write_248(addr, value);
        },
        else => return false,
    }
    return true;
}

fn write_65(addr: u16, value: u8) void {
    const a: u32 = addr & 0xf007;
    if (a >= 0xb000 and a <= 0xb007) {
        chr_banks[a & 7] = value;
        chr_1k();
        return;
    }
    switch (a) {
        0x8000 => {
            r[0] = value;
            prg_8k(3);
        },
        0x9001 => cart.mirror_bit((value >> 7) ^ 1),
        0x9003 => {
            enabled = value & 0x80 != 0;
            quiet();
        },
        0x9004 => counter = latch,
        0x9005 => latch = (latch & 0x00ff) | (@as(u32, value) << 8),
        0x9006 => latch = (latch & 0xff00) | value,
        0xa000 => {
            r[1] = value;
            prg_8k(3);
        },
        0xc000 => {
            r[2] = value;
            prg_8k(3);
        },
        else => {},
    }
}

fn write_67(addr: u16, value: u8) void {
    const a: u32 = addr & 0xf800;
    if (a & 0x800 != 0 and a <= 0xb800) {
        cart.chr2(((a - 0x8800) >> 12) * 0x800, value);
        return;
    }
    switch (a) {
        0xc800, 0xc000 => {
            if (!toggle) {
                counter = (counter & 0xff) | (@as(u32, value) << 8);
            } else {
                counter = (counter & 0xff00) | value;
            }
            toggle = !toggle;
        },
        0xd800 => {
            toggle = false;
            enabled = value & 0x10 != 0;
            quiet();
        },
        0xe800 => cart.mirror_two_bits(value),
        0xf800 => cart.prg16(0x8000, value),
        else => {},
    }
}

fn write_68(addr: u16, value: u8) void {
    switch (addr & 0xf000) {
        0x8000, 0x9000, 0xa000, 0xb000 => {
            r[(addr - 0x8000) >> 12] = value;
            sync_68();
        },
        0xc000 => {
            r[4] = value;
            sync_68();
        },
        0xd000 => {
            r[5] = value;
            sync_68();
        },
        0xe000 => {
            mirror_value = value;
            sync_68();
        },
        0xf000 => cart.prg16(0x8000, value),
        else => {},
    }
}

pub fn read(addr: u16) ?u8 {
    switch (cart.mapper) {
        16, 159 => if (addr >= 0x6000 and addr < 0x8000) {
            return @as(u8, @intFromBool(eeprom.data())) << 4;
        },
        19 => {
            if (addr >= 0x4800 and addr < 0x5000) {
                const value = expansion.namco_ram[command & 0x7f];
                step_namco();
                return value;
            }
            if (addr >= 0x5000 and addr < 0x5800) {
                return @truncate(counter);
            }
            if (addr >= 0x5800 and addr < 0x6000) {
                return @truncate(counter >> 8);
            }
        },
        80, 207 => if (addr >= 0x7f00 and addr < 0x8000) {
            return if (command == 0xa3) cart.wram[addr & 0x7f] else cpu.data_bus;
        },
        90, 160, 209 => if (addr >= 0x5000 and addr < 0x6000) {
            const product: u16 = @as(u16, factors[0]) * factors[1];
            return switch (addr) {
                0x5000 => 0,
                0x5800 => @truncate(product),
                0x5801 => @intCast(product >> 8),
                0x5803 => spare,
                else => cpu.data_bus,
            };
        },
        163 => if (addr >= 0x5000 and addr < 0x6000) {
            return switch (addr & 0xf700) {
                0x5100 => command,
                0x5500 => if (reload_mode) command else 0,
                else => 4,
            };
        },
        187 => if (addr >= 0x5000 and addr < 0x6000) {
            return switch (spare & 3) {
                0, 1 => 0x80,
                2 => 0x42,
                else => 0,
            };
        },
        208 => if (addr >= 0x5800 and addr < 0x6000) {
            return r[8 + (addr & 3)];
        },
        else => {},
    }
    return null;
}

fn down(cycles: u32) bool {
    const before = counter & 0xffff;
    counter = (before -% cycles) & 0xffff;
    return counter > before;
}

pub fn clock(cycles: u32) void {
    switch (cart.mapper) {
        6, 17 => if (enabled) {
            counter = counter + cycles;
            if (counter > 0xffff) {
                enabled = false;
                counter = 0;
                irq();
            }
        },
        16, 153, 159 => if (enabled and down(cycles)) {
            enabled = false;
            irq();
        },
        18 => if (enabled and counter != 0) {
            if (down(cycles) or counter == 0) {
                enabled = false;
                counter = 0;
                irq();
            }
        },
        19, 210 => if (enabled) {
            counter = counter + cycles;
            if (counter >= 0x7fff) {
                enabled = false;
                counter = 0x7fff;
                irq();
            }
        },
        40 => if (enabled) {
            if (counter < cycles) {
                counter = 4095;
                enabled = false;
                irq();
            } else {
                counter = counter - cycles;
            }
        },
        42 => if (r[2] & 2 != 0) {
            counter = (counter + cycles) & 0x7fff;
            if (counter >= 0x6000) {
                irq();
            } else {
                quiet();
            }
        },
        64, 158 => if (mode != 0) {
            accumulator = accumulator + cycles;
            for (0..256) |_| {
                if (accumulator < 4) {
                    break;
                }
                accumulator = accumulator - 4;
                counter = (counter -% 1) & 0xff;
                if (counter == 0xff and enabled) {
                    irq();
                }
            }
        },
        65 => if (enabled and down(cycles)) {
            enabled = false;
            counter = 0xffff;
            irq();
        },
        67 => if (enabled and down(cycles)) {
            enabled = false;
            irq();
        },
        69 => if (mirror_value & 1 != 0) {
            if (down(cycles) and mirror_value & 0x80 != 0) {
                irq();
            }
        },
        222 => if (enabled) {
            accumulator = accumulator + (cycles * 3);
            for (0..256) |_| {
                if (accumulator < 341) {
                    break;
                }
                accumulator = accumulator - 341;
                counter = (counter + 1) & 0xff;
                if (counter == 0) {
                    irq();
                    enabled = false;
                }
            }
        },
        else => {},
    }
}

fn count_down() void {
    if (enabled and counter != 0) {
        counter = counter - 1;
        if (counter == 0) {
            irq();
        }
    }
}

pub fn hblank() void {
    switch (cart.mapper) {
        48 => if (enabled) {
            counter = (counter + 1) & 0xff;
            if (counter == 0) {
                irq();
                enabled = false;
            }
        },
        64, 158 => if (mode == 0 and ppu.scanline != 240) {
            counter = (counter -% 1) & 0xff;
            if (counter == 0xff and enabled) {
                irq();
            }
        },
        114 => if (counter != 0) {
            counter = counter - 1;
            if (counter == 0) {
                irq();
            }
        },
        117 => if (mode == 3 and counter != 0) {
            counter = counter - 1;
            if (counter == 0) {
                mode = mode & 1;
                irq();
            }
        },
        182 => if (enabled and counter != 0) {
            counter = counter - 1;
            if (counter == 0) {
                enabled = false;
                irq();
            }
        },
        189 => count_down(),
        248 => if (enabled) {
            counter = (counter -% 1) & 0xff;
            if (counter == 0xff) {
                irq();
                counter = latch;
            }
        },
        else => {},
    }
}

pub fn hblank_late() void {
    switch (cart.mapper) {
        90, 160, 209 => {
            for (0..8) |_| {
                tek_clock();
            }
        },
        163 => {
            if (r[0] & 0x80 != 0) {
                if (ppu.scanline == 127) {
                    r[2] = 1;
                    r[3] = 1;
                } else if (ppu.scanline == 239) {
                    r[2] = 0;
                    r[3] = 0;
                }
            }
            sync_163();
        },
        else => {},
    }
}

fn rising_edge(addr: u32) void {
    if (addr & 0x2000 != 0 and last_bus & 0x2000 == 0) {
        rises = rises + 1;
        if (rises == 42) {
            if (enabled and counter != 0xffffffff) {
                if (counter == 0) {
                    counter = 0xffffffff;
                    irq();
                } else {
                    counter = counter - 1;
                }
            }
            rises = 0;
        }
    }
    last_bus = addr;
}

pub fn ppu_fetch(addr: u32) void {
    switch (cart.mapper) {
        158, 207 => {
            if (addr < 0x2000) {
                bus_slot = addr >> 10;
                single(mirror_table[bus_slot]);
            }
        },
        187, 208 => rising_edge(addr),
        else => {},
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &r,
        &chr_banks,
        &command,
        &command_pending,
        &mirror_value,
        &counter,
        &latch,
        &enabled,
        &accumulator,
        &mode,
        &toggle,
        &reload_mode,
        &bus_slot,
        &last_bus,
        &rises,
        &mirror_table,
        &names,
        &factors,
        &spare,
        &jumper,
    });
}
