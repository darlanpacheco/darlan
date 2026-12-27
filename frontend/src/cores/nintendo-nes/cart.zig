pub const PRG_LIMIT: usize = 4 * 1024 * 1024;
pub const CHR_LIMIT: usize = 2 * 1024 * 1024;
pub const WRAM_SIZE: usize = 40 * 1024;

pub const Mirror = enum { horizontal, vertical, low, high };

pub var prg: [PRG_LIMIT]u8 = undefined;
pub var chr: [CHR_LIMIT]u8 = undefined;
pub var wram: [WRAM_SIZE]u8 = @splat(0);
pub var chr_extra: [32 * 1024]u8 = @splat(0);
pub var ciram: [2048]u8 = @splat(0);
pub var extra_ciram: [2048]u8 = @splat(0);
pub var prg_size: usize = 0;
pub var chr_size: usize = 0;
pub var chr_is_ram = false;
pub var mapper: u16 = 0;
pub var mirroring: u8 = 0;
pub var battery = false;
pub var four_screen = false;
pub var crc: u32 = 0;

pub var prg_pages: [32]?[*]u8 = @splat(null);
pub var prg_writable: [32]bool = @splat(false);
pub var chr_pages: [8][*]u8 = undefined;
pub var chr_writable: [8]bool = @splat(false);
pub var nt_pages: [4][*]u8 = undefined;
pub var nt_writable: [4]bool = @splat(true);
pub var hard_nametables = false;
pub var chr_changed: *const fn () void = no_change;

fn no_change() void {}

fn wrap(value: usize, count: usize) usize {
    if (count == 0) {
        return 0;
    }
    return value % count;
}

pub fn clear_pages() void {
    prg_pages = @splat(null);
    prg_writable = @splat(false);
}

pub fn map_prg_2k(addr: u32, bank: u32) void {
    const offset = wrap(bank, prg_size / 2048) * 2048;
    const page = (addr >> 11) & 31;
    prg_pages[page] = prg[offset..].ptr;
    prg_writable[page] = false;
}

fn prg_blocks(addr: u32, bank: u32, pages: u32) void {
    const size: usize = @as(usize, pages) * 2048;
    var effective: u32 = bank;
    if (prg_size >= size) {
        effective = @intCast(wrap(bank, prg_size / size));
    }
    for (0..pages) |i| {
        const step: u32 = @intCast(i);
        map_prg_2k(addr + step * 2048, effective *% pages +% step);
    }
}

pub fn prg8(addr: u32, bank: u32) void {
    prg_blocks(addr, bank, 4);
}

pub fn prg16(addr: u32, bank: u32) void {
    prg_blocks(addr, bank, 8);
}

pub fn prg32(bank: u32) void {
    prg_blocks(0x8000, bank, 16);
}

pub fn ram(addr: u32, offset: usize, size: u32) void {
    for (0..size / 2048) |i| {
        const page = ((addr >> 11) + i) & 31;
        const start = (offset + i * 2048) % WRAM_SIZE;
        prg_pages[page] = wram[start..].ptr;
        prg_writable[page] = true;
    }
}

pub fn unmap(addr: u32, size: u32) void {
    for (0..size / 2048) |i| {
        const page = ((addr >> 11) + i) & 31;
        prg_pages[page] = null;
        prg_writable[page] = false;
    }
}

pub fn peek(addr: u32) ?u8 {
    if (prg_pages[(addr >> 11) & 31]) |page| {
        return page[addr & 0x7ff];
    }
    return null;
}

fn set_chr(slot: usize, base: [*]u8, writable: bool) void {
    chr_pages[slot & 7] = base;
    chr_writable[slot & 7] = writable;
}

fn chr_blocks(addr: u32, bank: u32, pages: u32) void {
    chr_changed();
    const count = chr_size / 1024;
    var effective: usize = bank;
    if (count >= pages) {
        effective = wrap(bank, count / pages);
    }
    for (0..pages) |i| {
        const offset = wrap(effective * pages + i, count) * 1024;
        set_chr((addr >> 10) + i, chr[offset..].ptr, chr_is_ram);
    }
}

pub fn chr1(addr: u32, bank: u32) void {
    chr_blocks(addr, bank, 1);
}

pub fn chr2(addr: u32, bank: u32) void {
    chr_blocks(addr, bank, 2);
}

pub fn chr4(addr: u32, bank: u32) void {
    chr_blocks(addr, bank, 4);
}

pub fn chr8(bank: u32) void {
    chr_blocks(0, bank, 8);
}

pub fn chr_memory(addr: u32, memory: []u8, bank: u32, pages: u32, writable: bool) void {
    chr_changed();
    const count = memory.len / 1024;
    for (0..pages) |i| {
        const offset = wrap(@as(usize, bank) * pages + i, count) * 1024;
        set_chr((addr >> 10) + i, memory[offset..].ptr, writable);
    }
}

pub fn chr_pointer(bank: u32) [*]u8 {
    return chr[wrap(bank, chr_size / 1024) * 1024 ..].ptr;
}

pub fn nametable(slot: usize, memory: [*]u8, writable: bool) void {
    nt_pages[slot] = memory;
    nt_writable[slot] = writable;
}

pub fn ciram_page(index: u32) [*]u8 {
    return ciram[(index & 1) * 1024 ..].ptr;
}

pub fn mirror(mode: Mirror) void {
    chr_changed();
    if (hard_nametables) {
        return;
    }
    const layout: [4]u32 = switch (mode) {
        .horizontal => .{ 0, 0, 1, 1 },
        .vertical => .{ 0, 1, 0, 1 },
        .low => .{ 0, 0, 0, 0 },
        .high => .{ 1, 1, 1, 1 },
    };
    for (0..4) |i| {
        nametable(i, ciram_page(layout[i]), true);
    }
}

pub fn mirror_bit(value: u32) void {
    mirror(if (value != 0) .vertical else .horizontal);
}

pub fn mirror_two_bits(value: u32) void {
    mirror(switch (value & 3) {
        0 => .vertical,
        1 => .horizontal,
        2 => .low,
        else => .high,
    });
}

const State = @import("state");

// `more` are memories of the boards that a page can point into.
pub fn serialize(stream: *State.Stream, more: [3][]const u8) void {
    const regions = [_][]const u8{ &prg, &chr, &wram, &chr_extra, &ciram, &extra_ciram, more[0], more[1], more[2] };
    stream.fields(.{ &wram, &chr_extra, &ciram, &extra_ciram, &mirroring, &prg_writable, &chr_writable, &nt_writable, &hard_nametables });
    if (chr_is_ram) {
        stream.slice(chr[0..chr_size]);
    }
    for (&prg_pages) |*page| {
        stream.pointer(page, &regions);
    }
    for (&chr_pages) |*page| {
        stream.pointer(page, &regions);
    }
    for (&nt_pages) |*page| {
        stream.pointer(page, &regions);
    }
}
