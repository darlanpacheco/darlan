const cart = @import("cart.zig");
const cpu = @import("cpu/x86_64/m6502.zig");
const expansion = @import("expansion.zig");
const ppu = @import("ppu.zig");

pub var active = false;
pub var chr_mode: u8 = 0;
pub var exram: [1024]u8 = @splat(0);
pub var split_mode: u8 = 0;
pub var split_scroll: u8 = 0;
pub var split_page: u8 = 0;
pub var work_ram: u32 = 8 * 1024;

var fill: [1024]u8 = @splat(0);
var prg_banks: [4]u8 = @splat(0xff);
var chr_a: [8]u32 = @splat(0xff);
var chr_b: [4]u32 = @splat(0xff);
var ram_page: u8 = 0;
var protect: [2]u8 = @splat(0xff);
var sprite_set = true;
var irq_line: u8 = 0;
var irq_enabled = false;
var irq_status: u8 = 0;
var line_counter: u32 = 0;
var prg_size_mode: u8 = 3;
var chr_size_mode: u8 = 3;
var nametables: u8 = 0xff;
var fill_tile: u8 = 0xff;
var fill_attribute: u8 = 0xff;
var big_chr: u32 = 0;
var factors: [2]u8 = @splat(0);
var sprite_pages: [8]u32 = @splat(0);
var background_pages: [8]u32 = @splat(0);

pub fn vrom_mask() u32 {
    const count: u32 = @intCast(cart.chr_size / 4096);
    return if (count == 0) 0 else count - 1;
}

pub fn vrom_read(offset: u32) u8 {
    return cart.chr[offset % cart.chr_size];
}

pub fn sprite_read(addr: u32) u8 {
    return cart.chr[(sprite_pages[(addr >> 10) & 7] + (addr & 0x3ff)) % cart.chr_size];
}

pub fn background_read(addr: u32) u8 {
    return cart.chr[(background_pages[(addr >> 10) & 7] + (addr & 0x3ff)) % cart.chr_size];
}

fn set_pages(table: *[8]u32, slot: u32, bank: u32, pages: u32) void {
    const count: u32 = @intCast(cart.chr_size / 1024);
    var effective = bank;
    if (count >= pages) {
        effective = bank % (count / pages);
    }
    for (0..pages) |i| {
        const step: u32 = @intCast(i);
        table[(slot + step) & 7] = ((effective * pages + step) % count) * 1024;
    }
}

fn group_size() u32 {
    return @as(u32, 8) >> @intCast(chr_size_mode & 3);
}

fn apply_a() void {
    const pages = group_size();
    var slot: u32 = 0;
    for (0..8 / pages) |_| {
        const bank = chr_a[slot + pages - 1];
        switch (pages) {
            8 => cart.chr8(bank),
            4 => cart.chr4(slot * 0x400, bank),
            2 => cart.chr2(slot * 0x400, bank),
            else => cart.chr1(slot * 0x400, bank),
        }
        set_pages(&sprite_pages, slot, bank, pages);
        slot = slot + pages;
    }
}

fn apply_b() void {
    const pages = group_size();
    var slot: u32 = 0;
    for (0..8 / pages) |_| {
        var bank = chr_b[(slot + pages - 1) & 3];
        if (pages == 8) {
            bank = chr_b[3];
        }
        switch (pages) {
            8 => cart.chr8(bank),
            4 => cart.chr4(slot * 0x400, bank),
            2 => cart.chr2(slot * 0x400, bank),
            else => cart.chr1(slot * 0x400, bank),
        }
        set_pages(&background_pages, slot, bank, pages);
        slot = slot + pages;
    }
}

fn map_ram(addr: u32, value: u32) void {
    const select: u32 = value & 7;
    var bank: ?u32 = null;
    switch (work_ram / 8192) {
        1 => bank = if (select > 3) null else 0,
        2 => bank = (select & 4) >> 2,
        4 => bank = if (select > 3) null else select & 3,
        else => {},
    }
    if (bank) |found| {
        cart.ram(addr, found * 8192, 0x2000);
    } else {
        cart.unmap(addr, 0x2000);
    }
}

fn rom8(addr: u32, value: u32) void {
    cart.prg8(addr, value & 0x7f);
}

fn map_prg() void {
    switch (prg_size_mode & 3) {
        0 => cart.prg32((prg_banks[3] & 0x7f) >> 2),
        1 => {
            map_pair();
            cart.prg16(0xc000, (prg_banks[3] & 0x7f) >> 1);
        },
        2 => {
            map_pair();
            if (prg_banks[2] & 0x80 != 0) {
                rom8(0xc000, prg_banks[2]);
            } else {
                map_ram(0xc000, prg_banks[2]);
            }
            rom8(0xe000, prg_banks[3]);
        },
        else => {
            for (0..3) |i| {
                const addr: u32 = @intCast(0x8000 + i * 0x2000);
                if (prg_banks[i] & 0x80 != 0) {
                    rom8(addr, prg_banks[i]);
                } else {
                    map_ram(addr, prg_banks[i]);
                }
            }
            rom8(0xe000, prg_banks[3]);
        },
    }
}

fn map_pair() void {
    if (prg_banks[1] & 0x80 != 0) {
        cart.prg16(0x8000, (prg_banks[1] & 0x7f) >> 1);
    } else {
        map_ram(0x8000, prg_banks[1] & 6);
        map_ram(0xa000, (prg_banks[1] & 6) + 1);
    }
}

fn map_nametables() void {
    for (0..4) |i| {
        switch ((nametables >> @intCast(i * 2)) & 3) {
            0 => cart.nametable(i, cart.ciram_page(0), true),
            1 => cart.nametable(i, cart.ciram_page(1), true),
            2 => cart.nametable(i, &exram, true),
            else => cart.nametable(i, &fill, false),
        }
    }
}

fn fill_colors(value: u8) void {
    const pattern: u8 = (value & 3) *% 0x55;
    @memset(fill[0x3c0..], pattern);
}

pub fn power() void {
    exram = @splat(0);
    big_chr = 0;
    prg_banks = @splat(0xff);
    chr_a = @splat(0xff);
    chr_b = @splat(0xff);
    ram_page = 0;
    protect = @splat(0xff);
    sprite_set = true;
    irq_line = 0;
    irq_enabled = false;
    irq_status = 0;
    line_counter = 0;
    prg_size_mode = 3;
    chr_size_mode = 3;
    chr_mode = 0;
    nametables = 0xff;
    fill_tile = 0xff;
    fill_attribute = 0xff;
    split_mode = 0;
    split_scroll = 0;
    split_page = 0;
    factors = @splat(0);
    @memset(fill[0..0x3c0], fill_tile);
    fill_colors(fill_attribute);
    map_prg();
    map_nametables();
    map_ram(0x6000, 0);
    apply_b();
    apply_a();
    cpu.irq_end(cpu.IRQ_EXTERNAL);
}

pub fn write(addr: u16, value: u8) bool {
    if (addr >= 0x6000) {
        return protect[0] & 3 != 2 or protect[1] & 3 != 1;
    }
    if (addr >= 0x5c00) {
        if (chr_mode != 3) {
            exram[addr & 0x3ff] = value;
        }
        return true;
    }
    if (addr >= 0x5000 and addr <= 0x5015) {
        expansion.mmc5_write(addr, value);
        return true;
    }
    if (addr >= 0x5120 and addr <= 0x5127) {
        ppu.update();
        sprite_set = true;
        chr_a[addr & 7] = value | (big_chr << 8);
        apply_a();
        return true;
    }
    if (addr >= 0x5128 and addr <= 0x512b) {
        ppu.update();
        sprite_set = false;
        chr_b[addr & 3] = value | (big_chr << 8);
        apply_b();
        return true;
    }
    register_write(addr, value);
    return true;
}

fn register_write(addr: u16, value: u8) void {
    switch (addr) {
        0x5100 => {
            prg_size_mode = value;
            map_prg();
        },
        0x5101 => {
            ppu.update();
            chr_size_mode = value;
            if (sprite_set) {
                apply_b();
                apply_a();
            } else {
                apply_a();
                apply_b();
            }
        },
        0x5102 => protect[0] = value,
        0x5103 => protect[1] = value,
        0x5104 => {
            ppu.update();
            chr_mode = value & 3;
        },
        0x5105 => {
            ppu.update();
            nametables = value;
            map_nametables();
        },
        0x5106 => {
            ppu.update();
            fill_tile = value;
            @memset(fill[0..0x3c0], value);
        },
        0x5107 => {
            ppu.update();
            fill_attribute = value;
            fill_colors(value);
        },
        0x5113 => {
            ram_page = value;
            map_ram(0x6000, value);
        },
        0x5114, 0x5115, 0x5116, 0x5117 => {
            prg_banks[addr & 3] = value;
            map_prg();
        },
        0x5130 => big_chr = value & 3,
        0x5200 => split_mode = value,
        0x5201 => split_scroll = (value >> 3) & 0x1f,
        0x5202 => split_page = value & 0x3f,
        0x5203 => {
            cpu.irq_end(cpu.IRQ_EXTERNAL);
            irq_line = value;
        },
        0x5204 => {
            cpu.irq_end(cpu.IRQ_EXTERNAL);
            irq_enabled = value & 0x80 != 0;
        },
        0x5205 => factors[0] = value,
        0x5206 => factors[1] = value,
        else => {},
    }
}

pub fn read(addr: u16) ?u8 {
    if (addr >= 0x5c00 and addr < 0x6000) {
        return exram[addr & 0x3ff];
    }
    const product: u16 = @as(u16, factors[0]) * factors[1];
    switch (addr) {
        0x5204 => {
            cpu.irq_end(cpu.IRQ_EXTERNAL);
            const value = irq_status;
            irq_status = irq_status & 0x40;
            return value;
        },
        0x5205 => return @truncate(product),
        0x5206 => return @intCast(product >> 8),
        else => return null,
    }
}

pub fn line(current: i32) void {
    if (current == 240) {
        line_counter = 0;
        irq_status = 0x40;
        return;
    }
    if (line_counter < 240) {
        if (line_counter == irq_line) {
            irq_status = irq_status | 0x80;
            if (irq_enabled) {
                cpu.irq_begin(cpu.IRQ_EXTERNAL);
            }
        }
        line_counter = line_counter + 1;
    }
    if (line_counter == 240) {
        irq_status = 0;
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &active,
        &chr_mode,
        &exram,
        &split_mode,
        &split_scroll,
        &split_page,
        &work_ram,
        &fill,
        &prg_banks,
        &chr_a,
        &chr_b,
        &ram_page,
        &protect,
        &sprite_set,
        &irq_line,
        &irq_enabled,
        &irq_status,
        &line_counter,
        &prg_size_mode,
        &chr_size_mode,
        &nametables,
        &fill_tile,
        &fill_attribute,
        &big_chr,
        &factors,
        &sprite_pages,
        &background_pages,
    });
}

pub fn fill_memory() []const u8 {
    return &fill;
}
