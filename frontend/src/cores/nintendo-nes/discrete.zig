const cart = @import("cart.zig");

var r: [8]u8 = @splat(0);
var latch: u8 = 0;
var command: u8 = 0;
var first_write: u32 = 0;
var bus_slot: u32 = 0;
var mirror_table: [8]u8 = @splat(0);
var nametable_latch: u32 = 0;
var bogus: [8192]u8 = @splat(0xff);

fn rom(addr: u16) u8 {
    if (cart.peek(addr)) |value| {
        return value;
    }
    return 0xff;
}

fn single(value: u32) void {
    cart.mirror(if (value != 0) .high else .low);
}

fn vertical_if_zero(value: u32) void {
    cart.mirror(if (value & 1 != 0) .horizontal else .vertical);
}

fn fixed_high(bank: u32) void {
    cart.prg16(0xc000, bank);
}

fn all_ones() u32 {
    return ~@as(u32, 0);
}

fn work_ram() void {
    cart.ram(0x6000, 0, 0x2000);
}

pub fn power() void {
    r = @splat(0);
    latch = 0;
    command = 0;
    first_write = 0x100;
    bus_slot = 0;
    mirror_table = @splat(0);
    nametable_latch = 0;
    switch (cart.mapper) {
        0, 3, 101 => {
            cart.prg16(0x8000, 0);
            fixed_high(1);
            cart.chr8(0);
        },
        2 => {
            cart.chr8(0);
            cart.prg16(0x8000, 0);
            fixed_high(all_ones());
        },
        7 => {
            cart.prg32(0xf);
            cart.chr8(0);
            cart.mirror(.low);
        },
        8 => {
            work_ram();
            fixed_high(0x1f);
            sync();
        },
        11, 144, 66, 38, 107 => {
            cart.prg32(0);
            cart.chr8(0);
        },
        13 => {
            cart.prg32(0);
            cart.chr4(0x0000, 0);
            cart.chr4(0x1000, 0);
        },
        15 => {
            sync();
            cart.chr8(0);
        },
        30 => {
            fixed_high(0x1f);
            sync();
        },
        34 => {
            r = .{ 0, 0, 1, 0, 0, 0, 0, 0 };
            work_ram();
            sync();
        },
        41, 46, 228 => sync(),
        51 => {
            cart.chr8(0);
            r[0] = 1;
            sync();
        },
        70 => {
            fixed_high(0x0f);
            sync();
        },
        71, 150 => {
            sync();
            cart.chr8(0);
            fixed_high(0xf);
        },
        72, 78 => {
            fixed_high(0x0f);
            sync();
        },
        76 => {
            r = .{ 0, 1, 2, 3, 0, 1, 0, 0 };
            fixed_high(0x7f);
            sync();
        },
        77 => {
            @memset(cart.chr_extra[0..8192], 0xff);
            sync();
            for (2..8) |i| {
                cart.chr_memory(@intCast(i * 0x400), cart.chr_extra[0..8192], @intCast(i), 1, true);
            }
        },
        79, 86, 113 => {
            cart.prg32(0);
            cart.chr8(0);
        },
        87 => {
            cart.prg32(0);
            cart.chr8(0);
        },
        88, 154 => {
            r = @splat(0xff);
            fixed_high(all_ones());
            sync();
        },
        89 => {
            fixed_high(7);
            sync();
        },
        92 => {
            r[0] = 0xff;
            sync();
            cart.prg16(0x8000, 0);
        },
        93 => {
            cart.chr8(0);
            fixed_high(0xf);
            sync();
        },
        94 => {
            cart.chr8(0);
            fixed_high(0x3f);
            sync();
        },
        95 => {
            r = .{ 0x1f, 0x1f, 0x3f, 0x3f, 0x3f, 0x3f, 0x3f, 0x3f };
            cart.prg8(0xc000, 0x3e);
            cart.prg8(0xe000, 0x3f);
            sync();
        },
        96 => {
            cart.mirror(.low);
            sync();
        },
        97 => {
            latch = 0xff;
            cart.prg16(0x8000, 0xf);
            cart.chr8(0);
            sync();
        },
        99 => {
            cart.prg32(0);
            sync();
        },
        112 => {
            r = @splat(0xff);
            vertical_if_zero(0);
            sync();
            fixed_high(0x7f);
            work_ram();
        },
        133, 134, 243 => {
            if (cart.mapper != 133) {
                r[1] = 3;
            }
            sync();
        },
        135 => sync(),
        140 => sync(),
        151 => {
            r = .{ 0xff, 0xff, 0xff, 0, 1, 0, 0, 0 };
            sync();
            cart.prg8(0xe000, all_ones());
        },
        152 => {
            fixed_high(0x07);
            sync();
        },
        156 => {
            for (0..8) |i| {
                r[i] = @intCast(i);
            }
            cart.mirror(.low);
            sync();
            fixed_high(0xff);
            work_ram();
        },
        180 => {
            cart.chr8(0);
            cart.prg16(0x8000, 0);
            latch = 0xf;
            sync();
        },
        184 => {
            cart.chr8(0);
            cart.prg32(all_ones());
            sync();
        },
        185 => {
            cart.prg32(0);
            sync();
        },
        193 => {
            r = .{ 0, 2, 3, 0xfc, 0, 0, 0, 0 };
            sync();
            cart.prg8(0xa000, 0xfd);
            cart.prg8(0xc000, 0xfe);
            cart.prg8(0xe000, 0xff);
        },
        206 => {
            cart.prg8(0xc000, 0xe);
            cart.prg8(0xe000, 0xf);
            sync();
        },
        232 => {
            r[0] = 0x18;
            sync();
            cart.chr8(0);
        },
        234 => {
            sync();
            cart.mirror(.vertical);
        },
        240 => {
            latch = 0xff;
            work_ram();
            sync();
        },
        241 => {
            work_ram();
            sync();
            cart.chr8(0);
        },
        242 => {
            sync();
            cart.chr8(0);
            work_ram();
        },
        244 => sync(),
        246 => {
            r = .{ 0, 1, 0xfe, 0xff, 0, 1, 2, 3 };
            cart.ram(0x6800, 0, 0x800);
            sync();
        },
        else => {},
    }
}

fn sync() void {
    const value: u32 = latch;
    switch (cart.mapper) {
        8 => {
            cart.prg16(0x8000, value >> 3);
            cart.chr8(value & 7);
        },
        11, 144 => {
            cart.prg32(value & 3);
            cart.chr8(value >> 4);
        },
        15 => sync_15(),
        30 => {
            cart.chr8((value >> 5) & 3);
            cart.prg16(0x8000, value & 0x1f);
            if (cart.mirroring == 2) {
                single(value & 0x80);
            }
        },
        34 => {
            cart.prg32(r[0]);
            cart.chr4(0x0000, r[1]);
            cart.chr4(0x1000, r[2]);
        },
        38 => {
            cart.prg32(value & 3);
            cart.chr8((value >> 2) & 3);
        },
        41 => {
            cart.prg32(r[0] & 7);
            cart.mirror(if (r[0] & 0x20 != 0) .horizontal else .vertical);
            cart.chr8(r[1]);
        },
        46 => {
            cart.prg32((r[1] & 1) + (@as(u32, r[0] & 0xf) << 1));
            cart.chr8(((r[1] >> 4) & 7) + ((r[0] & 0xf0) >> 1));
        },
        51 => sync_51(),
        66 => {
            cart.chr8(value & 3);
            cart.prg32((value >> 4) & 3);
        },
        70 => {
            cart.prg16(0x8000, (value >> 4) & 0x0f);
            cart.chr8(value & 0x0f);
        },
        71, 150 => {
            const mask: u32 = if (cart.mapper == 150) 7 else 0xf;
            cart.prg16(0x8000, r[0] & mask);
            if (cart.mapper == 150) {
                single(r[1]);
            }
        },
        72 => {
            cart.prg16(0x8000, value & 0xf);
            cart.chr8(value >> 4);
        },
        76 => {
            for (0..4) |i| {
                cart.chr2(@intCast(i * 0x800), r[i]);
            }
            const swapped = command & 0x40 != 0;
            cart.prg8(if (swapped) 0xc000 else 0x8000, r[4]);
            cart.prg8(if (swapped) 0x8000 else 0xc000, 0xfe);
            cart.prg8(0xa000, r[5]);
        },
        77 => {
            cart.prg32(value & 7);
            cart.chr2(0x0000, value >> 4);
        },
        78 => {
            cart.prg16(0x8000, value & 7);
            single(value & 8);
            cart.chr8(value >> 4);
        },
        79 => {
            cart.prg32((value >> 3) & 1);
            cart.chr8(value & 7);
        },
        86 => {
            cart.chr8((value & 3) | ((value >> 4) & 4));
            cart.prg32((value >> 4) & 3);
        },
        88, 154 => {
            if (cart.mapper == 154) {
                single(command & 0x40);
            }
            cart.chr2(0x0000, (r[0] & 0x3e) >> 1);
            cart.chr2(0x0800, (r[1] & 0x3e) >> 1);
            for (0..4) |i| {
                cart.chr1(@intCast(0x1000 + i * 0x400), (r[2 + i] & 0x3f) | 0x40);
            }
            cart.prg8(0x8000, r[6]);
            cart.prg8(0xa000, r[7]);
        },
        89 => {
            cart.chr8((value & 7) | ((value >> 4) & 8));
            cart.prg16(0x8000, (value >> 4) & 7);
            single(value & 8);
        },
        92 => {
            cart.prg16(0xc000, r[0]);
            cart.chr8(r[1]);
        },
        93 => {
            cart.mirror(if (value & 1 != 0) .horizontal else .vertical);
            cart.chr8(value & 0xf);
            cart.prg16(0x8000, value >> 4);
        },
        94 => cart.prg16(0x8000, value >> 2),
        95 => sync_95(),
        96 => {
            cart.prg32(value & 3);
            cart.chr_memory(0x0000, cart.chr_extra[0..32768], (value & 4) | nametable_latch, 4, true);
            cart.chr_memory(0x1000, cart.chr_extra[0..32768], (value & 4) | 3, 4, true);
        },
        97 => cart.prg16(0xc000, value & 0xf),
        99 => {
            cart.chr8((value >> 2) & 1);
            cart.prg8(0x8000, value & 4);
        },
        107 => {
            cart.prg32(value >> 1);
            cart.chr8(value & 7);
        },
        112 => {
            cart.prg8(0x8000, r[0]);
            cart.prg8(0xa000, r[1]);
            cart.chr2(0x0000, r[2] >> 1);
            cart.chr2(0x0800, r[3] >> 1);
            for (0..4) |i| {
                cart.chr1(@intCast(0x1000 + i * 0x400), r[4 + i]);
            }
        },
        133 => {
            cart.prg32((value >> 2) & 1);
            cart.chr8(value & 3);
        },
        134, 243 => {
            cart.prg32(r[0]);
            cart.chr8(r[1]);
            cart.mirror(if (r[2] & 1 != 0) .vertical else .horizontal);
        },
        135 => sync_135(),
        140 => {
            cart.chr8(value & 0xf);
            cart.prg32(value >> 4);
        },
        151 => {
            for (0..3) |i| {
                cart.prg8(@intCast(0x8000 + i * 0x2000), r[i]);
            }
            cart.chr4(0x0000, r[3]);
            cart.chr4(0x1000, r[4]);
        },
        152 => {
            cart.prg16(0x8000, (value >> 4) & 7);
            cart.chr8(value & 0xf);
            single(value >> 7);
        },
        156 => {
            cart.prg16(0x8000, command);
            for (0..8) |i| {
                cart.chr1(@intCast(i * 0x400), r[i]);
            }
        },
        180 => cart.prg16(0xc000, value & 0xf),
        184 => sync_184(),
        185 => sync_185(),
        193 => {
            cart.chr4(0x0000, r[0]);
            cart.chr2(0x1000, r[1]);
            cart.chr2(0x1800, r[2]);
            cart.prg8(0x8000, r[3]);
        },
        206 => {
            cart.chr2(0x0000, r[0]);
            cart.chr2(0x0800, r[1]);
            for (0..4) |i| {
                cart.chr1(@intCast(0x1000 + i * 0x400), r[2 + i]);
            }
            cart.prg8(0x8000, r[6]);
            cart.prg8(0xa000, r[7]);
        },
        228 => sync_228(),
        232 => {
            cart.prg16(0x8000, (r[1] & 3) | ((r[0] & 0x18) >> 1));
            cart.prg16(0xc000, 3 | ((r[0] & 0x18) >> 1));
        },
        234 => sync_234(),
        240 => {
            cart.prg32(value >> 4);
            cart.chr8(value & 0xf);
        },
        241 => cart.prg32(value),
        242 => {
            cart.prg32(r[0]);
            switch (r[1] & 3) {
                0 => cart.mirror(.vertical),
                1 => cart.mirror(.horizontal),
                2 => cart.mirror(.low),
                else => cart.mirror(.high),
            }
        },
        244 => {
            cart.prg32(r[0]);
            cart.chr8(r[1]);
        },
        246 => {
            for (0..4) |i| {
                cart.prg8(@intCast(0x8000 + i * 0x2000), r[i]);
                cart.chr2(@intCast(i * 0x800), r[4 + i]);
            }
        },
        else => {},
    }
}

fn sync_15() void {
    const bank: u32 = r[0] & 0x7f;
    const high: u32 = r[0] >> 7;
    cart.mirror(if (r[0] & 0x40 != 0) .horizontal else .vertical);
    for (0..4) |i| {
        const x: u32 = @intCast(i);
        var value: u32 = 0;
        switch (r[1] & 3) {
            0 => value = ((bank << 1) + x) ^ high,
            2 => value = (bank << 1) + high,
            else => {
                var b = bank;
                if (x >= 2 and r[1] & 2 == 0) {
                    b = 0x7f;
                }
                value = (x & 1) + ((b << 1) ^ high);
            },
        }
        cart.prg8(0x8000 + x * 0x2000, value);
    }
}

fn sync_51() void {
    const select: u32 = r[0];
    const page: u32 = r[1];
    cart.mirror(if (select <= 2) .vertical else .horizontal);
    for (0..5) |i| {
        const addr: u32 = @intCast(0x6000 + i * 0x2000);
        var bank = (page << 2) | ((addr >> 13) & 1);
        if (addr & 0x4000 != 0 and select & 1 == 0) {
            bank = bank | 0xc;
        }
        if (addr & 0x8000 == 0) {
            bank = bank | 0x20;
        }
        if (select == 2) {
            bank = bank | 2;
        } else {
            bank = bank | ((addr >> 13) & 2);
        }
        cart.prg8(addr, bank);
    }
}

fn sync_95() void {
    cart.chr2(0x0000, r[0]);
    cart.chr2(0x0800, r[1]);
    for (0..4) |i| {
        cart.chr1(@intCast(0x1000 + i * 0x400), r[2 + i]);
    }
    cart.prg8(0x8000, r[6]);
    cart.prg8(0xa000, r[7]);
    mirror_95();
}

fn mirror_95() void {
    mirror_table[0] = (r[0] >> 4) & 1;
    mirror_table[1] = mirror_table[0];
    mirror_table[2] = (r[1] >> 4) & 1;
    mirror_table[3] = mirror_table[2];
    for (0..4) |i| {
        mirror_table[4 + i] = (r[2 + i] >> 5) & 1;
    }
    single(mirror_table[bus_slot]);
}

fn sync_135() void {
    cart.prg32(r[5] & 7);
    if (!cart.chr_is_ram) {
        for (0..4) |i| {
            const x: u32 = @intCast(i);
            cart.chr2(x * 0x800, (x & 1) | (@as(u32, r[i] & 7) << 1) | (@as(u32, r[4] & 7) << 4));
        }
    }
    switch ((r[7] >> 1) & 3) {
        0 => {
            cart.mirror(.low);
            if (!cart.hard_nametables) {
                cart.nametable(3, cart.ciram_page(1), true);
            }
        },
        1 => cart.mirror(.horizontal),
        2 => cart.mirror(.vertical),
        else => cart.mirror(.low),
    }
}

fn sync_184() void {
    if (cart.chr_size <= 8192 and cart.prg_size > 32768) {
        cart.prg16(0x8000, latch & 7);
    } else {
        cart.chr4(0x0000, latch & 7);
        cart.chr4(0x1000, (latch >> 4) & 7);
    }
}

fn sync_185() void {
    var visible = true;
    if (cart.chr_size == 8192) {
        if (first_write & 0x200 != 0) {
            visible = latch & 3 == 1;
        } else {
            visible = latch != first_write;
        }
        if (visible) {
            cart.chr8(0);
        }
    } else if (cart.chr_size == 16384) {
        visible = latch & 2 != 0;
        if (visible) {
            cart.chr8(latch & 1);
        }
    } else {
        return;
    }
    if (!visible) {
        cart.chr_memory(0, &bogus, 0, 8, false);
    }
}

fn sync_228() void {
    const address: u32 = @as(u32, r[0]) | (@as(u32, r[1]) << 8);
    cart.mirror(if ((address >> 13) & 1 != 0) .horizontal else .vertical);
    var page = (address >> 7) & 0x3f;
    if (page & 0x30 == 0x30) {
        page = page - 0x10;
    }
    const low = (page << 1) + (((address >> 6) & 1) & ((address >> 5) & 1));
    const high = low + (((address >> 5) & 1) ^ 1);
    cart.prg16(0x8000, low);
    cart.prg16(0xc000, high);
    cart.chr8((r[2] & 3) | ((address & 0xf) << 2));
}

fn sync_234() void {
    if (r[0] & 0x40 != 0) {
        cart.prg32((r[0] & 0xe) | (r[1] & 1));
        cart.chr8((@as(u32, r[0] & 0xe) << 2) | ((r[1] >> 4) & 7));
    } else {
        cart.prg32(r[0] & 0xf);
        cart.chr8((@as(u32, r[0] & 0xf) << 2) | ((r[1] >> 4) & 3));
    }
}

fn set_234(index: usize, value: u8) void {
    if (index == 0) {
        if (r[0] != 0) {
            return;
        }
        r[0] = value;
        cart.mirror(if (value & 0x80 != 0) .horizontal else .vertical);
    } else {
        r[1] = value;
    }
    sync();
}

fn set(value: u8) void {
    latch = value;
    sync();
}

pub fn write(addr: u16, value: u8) bool {
    const high = addr >= 0x8000;
    const low6 = addr >= 0x6000 and addr < 0x8000;
    switch (cart.mapper) {
        2 => if (high) cart.prg16(0x8000, value),
        3 => if (high) cart.chr8(value & 3 & rom(addr)),
        7 => if (high) {
            cart.prg32(value & 0xf);
            single(value & 0x10);
        },
        8, 30, 72, 78, 89, 93, 97, 107, 180 => if (high) {
            if (cart.mapper == 72) {
                write_72(value);
            } else {
                if (cart.mapper == 97) {
                    if (value >> 6 == 1) {
                        cart.mirror(.horizontal);
                    } else if (value >> 6 == 2) {
                        cart.mirror(.vertical);
                    }
                }
                set(value);
            }
        },
        11 => if (high) set(value & rom(addr)),
        144 => if (high) set((value & 0xfe & rom(addr)) | (rom(addr) & 1)),
        13 => if (high) cart.chr4(0x1000, value & 3),
        15 => if (high) {
            r[0] = value;
            r[1] = @intCast(addr & 3);
            sync();
        },
        34 => {
            if (addr < 0x7ffd) {
                return false;
            }
            if (addr == 0x7ffd or high) {
                r[0] = value;
            } else if (addr == 0x7ffe) {
                r[1] = value;
            } else if (addr == 0x7fff) {
                r[2] = value;
            }
            sync();
        },
        38 => if (addr >= 0x7000 and addr < 0x8000) set(value),
        41 => if (high or (addr >= 0x6000 and addr < 0x6800)) {
            if (!high) {
                r[0] = @truncate(addr);
                r[1] = (r[1] & 3) | @as(u8, @truncate((addr >> 1) & 0xc));
            } else if (r[0] & 4 != 0) {
                r[1] = (r[1] & 0xc) | @as(u8, @truncate(addr & 3));
            }
            sync();
        },
        46 => if (addr >= 0x6000) {
            r[if (high) 1 else 0] = value;
            sync();
        },
        51 => if (addr >= 0x6000) {
            if (high) {
                r[1] = value & 0xf;
            } else {
                r[0] = (r[0] & 2) | ((value >> 1) & 1);
            }
            if (addr & 0x4000 != 0) {
                r[0] = (r[0] & 1) | ((value >> 3) & 2);
            }
            sync();
        },
        66 => if (high) set(value & 0x33),
        70, 152 => if (addr >= 0x6000) set(value),
        71, 150 => {
            if (addr >= 0xc000) {
                r[0] = value;
                sync();
            } else if (high and cart.mapper == 150) {
                r[1] = (value >> 4) & 1;
                sync();
            } else {
                return false;
            }
        },
        76 => if (high) {
            write_76(addr, value);
        },
        77 => if (addr >= 0x6000) set(value),
        79 => {
            if (addr == 0x4100) {
                set(value);
            } else if (high) {
                set((latch & ~@as(u8, 7)) | (value & 7));
            } else {
                return false;
            }
        },
        86 => if (addr >= 0x6000 and addr < 0x7000) set(value),
        87 => if (low6) cart.chr8(value >> 1),
        88, 154, 206 => if (high) {
            write_namco108(addr, value);
        },
        92 => if (high) {
            const select = (addr & 0xf0) >> 4;
            const bank: u8 = @intCast(addr & 0xf);
            const program: u16 = if (addr >= 0x9000) 0xd else 0xb;
            const character: u16 = if (addr >= 0x9000) 0xe else 0x7;
            if (select == program) {
                r[0] = bank;
            } else if (select == character) {
                r[1] = bank;
            }
            sync();
        },
        94 => if (high) set(value & rom(addr)),
        95 => if (high) {
            write_95(addr, value);
        },
        96 => if (high) set(value),
        99 => if (addr == 0x4016) set(value),
        101 => if (low6) cart.chr8(((value & 1) << 1) | ((value & 2) >> 1)),
        112 => {
            if (addr == 0xe000) {
                vertical_if_zero((value & 1) ^ 1);
            } else if (addr == 0x8000) {
                command = value & 7;
            } else if (addr == 0xa000) {
                r[command & 7] = value;
                sync();
            } else {
                return false;
            }
        },
        113 => {
            if (addr >= 0x4020 and addr < 0x8000) {
                cart.prg32((value >> 3) & 7);
                cart.chr8(value & 7);
            } else if (high) {
                cart.prg32(value & 7);
            }
        },
        133 => if (addr >= 0x4100 and addr < 0x6000 and addr & 0x100 != 0) set(value),
        134, 243 => if (addr >= 0x4100 and addr < 0x8000) {
            write_374(addr, value);
        },
        135 => if (addr >= 0x4100 and addr < 0x8000) {
            const select = addr & 0x4101;
            if (select == 0x4100) {
                command = value;
            } else {
                r[command & 7] = value;
                sync();
            }
        },
        140 => if (low6) set(value),
        151 => if (high) {
            switch (addr & 0xf000) {
                0x8000 => r[0] = value,
                0xa000 => r[1] = value,
                0xc000 => r[2] = value,
                0xe000 => r[3] = value,
                0xf000 => r[4] = value,
                else => {},
            }
            sync();
        },
        156 => {
            if (addr < 0xc000 or addr > 0xc010) {
                return false;
            }
            if (addr <= 0xc003) {
                r[addr & 3] = value;
            } else if (addr >= 0xc008 and addr <= 0xc00b) {
                r[4 + (addr & 3)] = value;
            }
            if (addr == 0xc010) {
                command = value;
            }
            sync();
        },
        184 => if (low6) set(value & 0x77),
        185 => if (high) {
            if (first_write & 0x100 != 0) {
                first_write = value;
            }
            set(value);
        },
        193 => if (addr >= 0x4018 and addr < 0x8000) {
            switch (addr & 3) {
                0 => r[0] = value >> 2,
                1 => r[1] = (value >> 1) & 0x3f,
                2 => r[2] = (value >> 1) & 0x3f,
                else => r[3] = value,
            }
            sync();
        },
        228 => if (high) {
            r[0] = @truncate(addr);
            r[1] = @truncate(addr >> 8);
            r[2] = value;
            sync();
        },
        232 => if (high) {
            r[if (addr <= 0x9fff) 0 else 1] = value;
            sync();
        },
        234 => {
            if (addr >= 0xff80 and addr <= 0xff9f) {
                set_234(0, value);
            } else if (addr >= 0xffe8 and addr <= 0xfff7) {
                set_234(1, value);
            } else {
                return false;
            }
        },
        240 => if (addr >= 0x4020 and addr < 0x6000) set(value),
        241 => if (high or (addr >= 0x5000 and addr < 0x6000)) {
            if (high) {
                set(value);
            }
        },
        242 => if (high) {
            r[0] = @intCast((addr >> 3) & 0xf);
            r[1] = value & 3;
            sync();
        },
        244 => {
            if (addr >= 0x8065 and addr <= 0x80a4) {
                r[0] = @intCast((addr - 0x8065) & 3);
            } else if (addr >= 0x80a5 and addr <= 0x80e4) {
                r[1] = @intCast((addr - 0x80a5) & 7);
            } else {
                return false;
            }
            sync();
        },
        246 => {
            if ((addr >= 0x4020 and addr < 0x6800) or high) {
                if (addr & 0xf000 == 0x6000) {
                    r[addr & 7] = value;
                    sync();
                }
            } else {
                return false;
            }
        },
        else => return false,
    }
    return true;
}

fn write_72(value: u8) void {
    if (value & 0x80 != 0) {
        latch = (latch & 0xf0) | (value & 0xf);
    }
    if (value & 0x40 != 0) {
        latch = (latch & 0x0f) | ((value & 0xf) << 4);
    }
    if (value & 0xc0 != 0) {
        sync();
    }
}

fn write_76(addr: u16, value: u8) void {
    switch (addr & 0xe001) {
        0x8000 => command = value,
        0x8001 => {
            const slot = command & 7;
            if (slot >= 2 and slot <= 5) {
                r[slot - 2] = value;
            } else if (slot >= 6) {
                r[slot - 2] = value;
            }
        },
        0xa000 => cart.mirror(if (value & 1 != 0) .horizontal else .vertical),
        else => return,
    }
    sync();
}

fn write_namco108(addr: u16, value: u8) void {
    const select = addr & 0x8001;
    if (select == 0x8000) {
        command = value;
    } else {
        var data = value;
        const slot = command & 7;
        if (cart.mapper == 206) {
            data = if (slot <= 5) data & 0x3f else data & 0x0f;
            if (slot <= 1) {
                data = data >> 1;
            }
        }
        r[slot] = data;
    }
    sync();
}

fn write_95(addr: u16, value: u8) void {
    switch (addr & 0xf001) {
        0x8000 => command = value,
        0x8001 => {
            const slot = command & 7;
            if (slot <= 1) {
                r[slot] = (value & 0x3f) >> 1;
                mirror_95();
                cart.chr2(@as(u32, slot) * 0x800, (value >> 1) & 0x1f);
            } else if (slot <= 5) {
                r[slot] = value & 0x3f;
                mirror_95();
                cart.chr1(0x1000 + @as(u32, slot - 2) * 0x400, value & 0x1f);
            } else {
                r[slot] = value & 0x3f;
                cart.prg8(if (slot == 6) 0x8000 else 0xa000, value);
            }
        },
        else => {},
    }
}

fn write_374(addr: u16, value: u8) void {
    if (addr & 0x4101 == 0x4100) {
        command = value & 7;
        return;
    }
    switch (command) {
        0 => {
            r[0] = 0;
            r[1] = 3;
        },
        4 => r[1] = (r[1] & 3) | (value << 2),
        5 => r[0] = value & 7,
        6 => r[1] = (r[1] & 0x1c) | (value & 3),
        7 => r[2] = value & 1,
        else => {},
    }
    sync();
}

pub fn read(addr: u16) ?u8 {
    switch (cart.mapper) {
        234 => {
            const first = addr >= 0xff80 and addr <= 0xff9f;
            const second = addr >= 0xffe8 and addr <= 0xfff7;
            if (first or second) {
                const value = rom(addr);
                set_234(if (first) 0 else 1, value);
                return value;
            }
        },
        241 => if (addr >= 0x5000 and addr < 0x6000) return 0,
        else => {},
    }
    return null;
}

pub fn ppu_fetch(addr: u32) void {
    switch (cart.mapper) {
        95 => {
            if (addr < 0x2000) {
                bus_slot = addr >> 10;
                single(mirror_table[bus_slot]);
            }
        },
        96 => {
            if (addr & 0x3000 == 0x2000) {
                nametable_latch = (addr >> 8) & 3;
                cart.chr_memory(0x0000, cart.chr_extra[0..32768], (latch & 4) | nametable_latch, 4, true);
            }
        },
        else => {},
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &r,
        &latch,
        &command,
        &first_write,
        &bus_slot,
        &mirror_table,
        &nametable_latch,
        &bogus,
    });
}

pub fn open_memory() []const u8 {
    return &bogus;
}
