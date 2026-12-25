const std = @import("std");
const boards = @import("boards.zig");
const cart = @import("cart.zig");
const database = @import("database.zig");
const eeprom = @import("eeprom.zig");
const machine = @import("machine.zig");
const mmc1 = @import("mmc1.zig");
const mmc3 = @import("mmc3.zig");
const mmc5 = @import("mmc5.zig");

var trainer: [512]u8 = @splat(0);
var has_trainer = false;

const Header = struct {
    mapper: u16,
    mirroring: u8,
    battery: bool,
    chr_units: usize,
};

fn contains(list: []const u32, value: u32) bool {
    for (list) |item| {
        if (item == value) {
            return true;
        }
    }
    return false;
}

fn apply(header: *Header, fix: database.Fix) void {
    if (fix.mapper >= 0) {
        if (fix.mapper & 0x800 != 0) {
            header.chr_units = 0;
        }
        header.mapper = @intCast(fix.mapper & 0xff);
    }
    if (fix.mirror >= 0) {
        if (fix.mirror == 8) {
            if (header.mirroring == 2) {
                header.mirroring = 0;
            }
        } else {
            header.mirroring = @intCast(fix.mirror);
        }
    }
}

fn correct(header: *Header, crc: u32, hash: u64) void {
    var found = false;
    for (database.by_crc) |fix| {
        if (fix.key == crc) {
            apply(header, fix);
            found = true;
            break;
        }
    }
    if (!found) {
        for (database.by_hash) |fix| {
            if (fix.key == hash) {
                apply(header, fix);
                break;
            }
        }
    }
    for (database.battery) |key| {
        if (key == hash) {
            header.battery = true;
        }
    }
    const mapper = header.mapper;
    if ((mapper == 118 or mapper == 24 or mapper == 26) and header.mirroring == 2) {
        header.mirroring = 0;
    }
    if (mapper == 99) {
        header.mirroring = 2;
    }
}

fn round_power(value: usize) usize {
    var result: usize = 1;
    for (0..24) |_| {
        if (result >= value) {
            break;
        }
        result = result * 2;
    }
    return result;
}

fn work_ram_sizes(mapper: u16, crc: u32) void {
    const large_mmc1 = [_]u32{ 0xc6182024, 0x2225c20f, 0x4642dda6, 0x29449ba9, 0x2b11e0b0 };
    mmc1.work_ram = if (mapper == 1 and contains(&large_mmc1, crc)) 16 * 1024 else 8 * 1024;
    const two_banks = [_]u32{ 0x9c18762b, 0x26533405, 0x6396b988, 0xaca15643, 0xfe3488d1, 0x15fe6d0f, 0x39f2ce4b, 0x8ce478db, 0xeee9a682, 0x1ced086f };
    const four_banks = [_]u32{ 0xf540677b, 0x6f4e4312, 0xf011e490, 0x184c2124 };
    mmc5.work_ram = 8 * 1024;
    if (contains(&two_banks, crc)) {
        mmc5.work_ram = 16 * 1024;
    }
    if (contains(&four_banks, crc)) {
        mmc5.work_ram = 32 * 1024;
    }
    mmc3.work_ram = 8 * 1024;
    switch (mapper) {
        37, 47, 49, 115, 116, 119, 215, 217 => mmc3.work_ram = 0,
        4 => {
            if (crc == 0x93991433 or crc == 0xaf65aa84) {
                mmc3.work_ram = 0;
            }
        },
        else => {},
    }
}

pub fn load(content: []const u8) bool {
    if (content.len < 16 or !std.mem.eql(u8, content[0..4], "NES\x1a")) {
        return false;
    }
    var head: [16]u8 = content[0..16].*;
    if (std.mem.eql(u8, head[7..15], "DiskDude") or std.mem.eql(u8, head[7..16], "demiforce")) {
        @memset(head[7..16], 0);
    }
    if (std.mem.eql(u8, head[10..14], "Ni03")) {
        if (std.mem.eql(u8, head[7..10], "Dis")) {
            @memset(head[7..16], 0);
        } else {
            @memset(head[10..16], 0);
        }
    }
    if (head[7] & 0x0c == 0x08 and head[8] & 0x0f != 0) {
        return false;
    }
    const prg_units: usize = if (head[4] != 0) head[4] else 256;
    const chr_units: usize = head[5];
    has_trainer = head[6] & 4 != 0;
    var offset: usize = 16;
    const needed = 16 + prg_units * 0x4000 + chr_units * 0x2000 + @as(usize, if (has_trainer) 512 else 0);
    if (content.len < needed) {
        return false;
    }
    if (has_trainer) {
        @memcpy(&trainer, content[offset .. offset + 512]);
        offset = offset + 512;
    }
    const prg_size = round_power(prg_units) * 0x4000;
    const chr_size = if (chr_units != 0) round_power(chr_units) * 0x2000 else 0;
    if (prg_size > cart.PRG_LIMIT or chr_size > cart.CHR_LIMIT) {
        return false;
    }
    @memset(cart.prg[0..prg_size], 0xff);
    @memcpy(cart.prg[0 .. prg_units * 0x4000], content[offset .. offset + prg_units * 0x4000]);
    offset = offset + (prg_units * 0x4000);
    @memset(cart.chr[0..chr_size], 0xff);
    @memcpy(cart.chr[0 .. chr_units * 0x2000], content[offset .. offset + chr_units * 0x2000]);

    var crc = std.hash.Crc32.init();
    crc.update(cart.prg[0..prg_size]);
    crc.update(cart.chr[0..chr_size]);
    var md5 = std.crypto.hash.Md5.init(.{});
    md5.update(cart.prg[0..prg_size]);
    md5.update(cart.chr[0..chr_size]);
    var digest: [16]u8 = undefined;
    md5.final(&digest);

    var header = Header{
        .mapper = (head[6] >> 4) | (head[7] & 0xf0),
        .mirroring = if (head[6] & 8 != 0) 2 else head[6] & 1,
        .battery = head[6] & 2 != 0,
        .chr_units = chr_units,
    };
    cart.crc = crc.final();
    correct(&header, cart.crc, std.mem.readInt(u64, digest[8..16], .big));
    if (!boards.choose(header.mapper)) {
        return false;
    }
    cart.prg_size = prg_size;
    cart.mirroring = header.mirroring;
    cart.battery = header.battery or header.mapper == 16 or header.mapper == 159;
    cart.chr_is_ram = header.chr_units == 0 or chr_size == 0;
    if (cart.chr_is_ram) {
        cart.chr_size = switch (header.mapper) {
            6, 13, 30 => 32 * 1024,
            else => 8 * 1024,
        };
        @memset(cart.chr[0..cart.chr_size], 0xff);
    } else {
        cart.chr_size = chr_size;
    }
    work_ram_sizes(header.mapper, cart.crc);
    const eeprom_cart = header.mapper == 16 or header.mapper == 159;
    @memset(&cart.wram, if (eeprom_cart) 0xff else 0);
    @memset(&cart.chr_extra, 0);
    @memset(&cart.ciram, 0);
    @memset(&cart.extra_ciram, 0xff);
    machine.pal = pal_name;
    return true;
}

var pal_name = false;

fn has(name: []const u8, tags: []const []const u8) bool {
    for (tags) |tag| {
        if (std.mem.indexOf(u8, name, tag) != null) {
            return true;
        }
    }
    return false;
}

pub fn set_name(name: []const u8) void {
    const ntsc = has(name, &.{ "(U)", "(USA)", "(J)", "(Japan)" });
    pal_name = !ntsc and has(name, &.{ "(E)", "(G)", "(F)", "(Europe)", "(Germany)", "(France)" });
}

pub fn save_size() usize {
    if (!cart.battery) {
        return 0;
    }
    return switch (cart.mapper) {
        16, 159 => eeprom.size(),
        19 => 8320,
        5 => mmc5.work_ram,
        1 => mmc1.work_ram,
        else => 8192,
    };
}

pub fn map_fixed() void {
    cart.four_screen = cart.mirroring == 2;
    cart.hard_nametables = false;
    if (cart.four_screen) {
        cart.nametable(0, cart.ciram_page(0), true);
        cart.nametable(1, cart.ciram_page(1), true);
        cart.nametable(2, cart.extra_ciram[0..].ptr, true);
        cart.nametable(3, cart.extra_ciram[1024..].ptr, true);
        cart.hard_nametables = true;
    } else if (cart.mirroring >= 0x10) {
        for (0..4) |i| {
            cart.nametable(i, cart.ciram_page(cart.mirroring & 1), true);
        }
        cart.hard_nametables = true;
    } else {
        cart.mirror_bit(cart.mirroring & 1);
        cart.hard_nametables = cart.mirroring & 4 != 0;
    }
    cart.chr8(0);
    const plain = cart.mapper == 0 or cart.mapper == 2 or cart.mapper == 3;
    if (plain and cart.battery) {
        cart.ram(0x6000, 0, 0x2000);
    }
    if (has_trainer) {
        @memcpy(cart.wram[0x1000..0x1200], &trainer);
    }
}
