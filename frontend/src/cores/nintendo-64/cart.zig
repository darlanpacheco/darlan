const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const rdram = @import("rdram.zig");
const pi = @import("pi.zig");
const si = @import("si.zig");
const vi = @import("vi.zig");
const joybus = @import("joybus.zig");
const overrides = @import("overrides.zig");

pub const ROM_SIZE_MAX: usize = 0x4000000;
pub const HEADER_SIZE: usize = 0x1000;
pub const EEPROM_SIZE_4K: usize = 0x200;
pub const EEPROM_SIZE_16K: usize = 0x800;
pub const SRAM_SIZE: usize = 0x8000;
pub const FLASH_SIZE: usize = 0x20000;

const MM_CART_ROM: u32 = 0x10000000;
const MM_CART_DOM3: u32 = 0x1FD00000;
const MM_DOM2_ADDR1: u32 = 0x05000000;
const MM_DOM2_ADDR2: u32 = 0x08000000;
const ROM_ADDRESS_MASK: u32 = 0xEFFFFFFF;
const ROM_DMA_CYCLES: u32 = 0x1000;
const EEPROM_BLOCK_SIZE: usize = 8;

const FLASH_TYPE_ID: u32 = 0x11118001;
const FLASH_ID: u32 = 0x00C2001E;
const FLASH_PAGE_SIZE: usize = 128;

const FlashMode = enum { read_array, read_silicon_id, status, sector_erase, chip_erase, page_program };
const Dom2 = enum { unknown, sram, flash };

pub const SaveKind = enum { none, eeprom, sram, flash };

pub const System = enum { ntsc, pal };

var rom: [ROM_SIZE_MAX]u8 = @splat(0);
var eeprom: [EEPROM_SIZE_16K]u8 = @splat(0xFF);
var sram: [SRAM_SIZE]u8 = @splat(0xFF);
var flash: [FLASH_SIZE]u8 = @splat(0xFF);

pub var rom_size: usize = 0;
pub var system: System = .ntsc;
pub var save_kind: SaveKind = .none;
pub var save_changed: bool = false;

var eeprom_type: u16 = joybus.TYPE_NONE;
var eeprom_size: usize = 0;
var dom2: Dom2 = .unknown;
var flash_mode: FlashMode = .read_array;
var flash_status: u32 = 0;
var flash_erase_page: u32 = 0;
var flash_page_buffer: [FLASH_PAGE_SIZE]u8 = @splat(0xFF);
var last_write: u32 = 0;

pub fn get_rom() []const u8 {
    return rom[0..rom_size];
}

pub fn rom_word(offset: usize) u32 {
    if (offset + 4 > rom_size) {
        return 0;
    }

    return (@as(u32, rom[offset]) << 24) | (@as(u32, rom[offset + 1]) << 16) | (@as(u32, rom[offset + 2]) << 8) | rom[offset + 3];
}

pub fn load(content: []const u8, save: []const u8) bool {
    if (content.len < HEADER_SIZE or content.len > ROM_SIZE_MAX) {
        return false;
    }

    @memcpy(rom[0..content.len], content);
    rom_size = content.len;

    if (rom_word(0) != 0x80371240) {
        rom_size = 0;
        return false;
    }

    const crc1 = rom_word(0x10);
    const crc2 = rom_word(0x14);
    var save_type = overrides.DEFAULT_SAVE;

    if (overrides.find(crc1, crc2)) |entry| {
        save_type = entry.save;
    }

    switch (rom[0x3E]) {
        0x44, 0x46, 0x49, 0x50, 0x53, 0x55, 0x58, 0x59 => {
            system = .pal;
        },
        else => {
            system = .ntsc;
        },
    }

    @memset(&eeprom, 0xFF);
    @memset(&sram, 0xFF);
    @memset(&flash, 0xFF);

    eeprom_type = joybus.TYPE_NONE;
    eeprom_size = 0;
    dom2 = .unknown;
    save_kind = .none;
    save_changed = false;

    switch (save_type) {
        .eeprom_4k => {
            eeprom_type = joybus.TYPE_EEPROM_4K;
            eeprom_size = EEPROM_SIZE_4K;
            save_kind = .eeprom;
        },
        .eeprom_16k => {
            eeprom_type = joybus.TYPE_EEPROM_16K;
            eeprom_size = EEPROM_SIZE_16K;
            save_kind = .eeprom;
        },
        .sram => {
            dom2 = .sram;
            save_kind = .sram;
        },
        .flash => {
            dom2 = .flash;
            save_kind = .flash;
        },
        .none => {},
    }

    load_save(save);
    return true;
}

fn load_save(save: []const u8) void {
    if (save.len == 0) {
        return;
    }

    if (save_kind == .eeprom) {
        const size = @min(save.len, eeprom_size);
        @memcpy(eeprom[0..size], save[0..size]);
    } else if (save.len == SRAM_SIZE) {
        @memcpy(&sram, save);
        save_kind = .sram;
        dom2 = .sram;
    } else if (save.len == FLASH_SIZE) {
        @memcpy(&flash, save);
        save_kind = .flash;
        dom2 = .flash;
    }
}

pub fn get_save() []const u8 {
    return switch (save_kind) {
        .none => &.{},
        .eeprom => eeprom[0..eeprom_size],
        .sram => &sram,
        .flash => &flash,
    };
}

pub fn take_save_changed() bool {
    const changed = save_changed;
    save_changed = false;
    return changed;
}

pub fn poweron() void {
    flash_mode = .read_array;
    flash_status = 0;
    flash_erase_page = 0;
    @memset(&flash_page_buffer, 0xFF);
    last_write = 0;
}

pub fn map() void {
    if (rom_size == 0) {
        return;
    }

    const last: u32 = @intCast(@min(rom_size - 1, 0xFBFFFFF));
    memory.map(MM_CART_ROM, MM_CART_ROM + last, .{ .read = read_rom, .write = write_rom });
    memory.map(MM_DOM2_ADDR2, MM_DOM2_ADDR2 | 0x1FFFF, .{ .read = read_dom2, .write = write_dom2 });
    pi.dma_handler_for = dma_handler_for;
}

fn mark_changed() void {
    save_changed = true;
}

fn read_rom(address: u32) u32 {
    if ((pi.regs[pi.STATUS_REG] & pi.STATUS_IO_BUSY) != 0) {
        return last_write;
    }

    return rom_word(address & 0x0FFFFFFC);
}

fn write_rom(_: u32, value: u32, mask: u32) void {
    last_write = value & mask;

    if ((pi.regs[pi.STATUS_REG] & (pi.STATUS_DMA_BUSY | pi.STATUS_IO_BUSY)) != 0) {
        pi.regs[pi.STATUS_REG] = pi.regs[pi.STATUS_REG] | pi.STATUS_ERROR;
        return;
    }

    pi.regs[pi.STATUS_REG] = pi.regs[pi.STATUS_REG] | pi.STATUS_IO_BUSY;
    cpu.cp0_update_count();
    cpu.interrupt.add_event(cpu.interrupt.PI_INT, 0x1000);
}

fn rom_dma_read(_: u32, _: u32, _: u32) u32 {
    return ROM_DMA_CYCLES;
}

fn rom_dma_write(dram_address: u32, cart_address: u32, length: u32) u32 {
    defer invalidate_code(dram_address, length);

    const base = cart_address & ROM_ADDRESS_MASK;
    var available: u32 = 0;

    if (base < rom_size) {
        available = @intCast(@min(rom_size - base, length));
    }

    for (0..length) |index| {
        const target = dram_address +% @as(u32, @intCast(index));

        if (target >= rdram.DRAM_SIZE) {
            break;
        }

        if (index < available) {
            rdram.write_byte(target, rom[base + index]);
        } else {
            rdram.write_byte(target, 0);
        }
    }

    return (length / 8) + si.random_delay();
}

fn invalidate_code(dram_address: u32, length: u32) void {
    cpu.invalidate(0x80000000 +% dram_address, length);
    cpu.invalidate(0xa0000000 +% dram_address, length);
}

fn sram_dma_read(dram_address: u32, cart_address: u32, length: u32) u32 {
    const base = cart_address & 0xFFFF;

    for (0..length) |index| {
        const target = base + index;

        if (target >= SRAM_SIZE or dram_address + index >= rdram.DRAM_SIZE) {
            break;
        }

        sram[target] = rdram.read_byte(dram_address + @as(u32, @intCast(index)));
    }

    mark_changed();
    return ROM_DMA_CYCLES;
}

fn sram_dma_write(dram_address: u32, cart_address: u32, length: u32) u32 {
    const base = cart_address & 0xFFFF;

    for (0..length) |index| {
        const source = base + index;

        if (dram_address + index >= rdram.DRAM_SIZE) {
            break;
        }

        var value: u8 = 0xFF;

        if (source < SRAM_SIZE) {
            value = sram[source];
        }

        rdram.write_byte(dram_address + @as(u32, @intCast(index)), value);
    }

    return ROM_DMA_CYCLES;
}

fn flash_dma_write(dram_address: u32, cart_address: u32, length: u32) u32 {
    if ((cart_address & 0x1FFFF) == 0 and length == 8 and flash_mode == .read_silicon_id) {
        if (dram_address / 4 + 1 < rdram.dram.len) {
            rdram.dram[dram_address / 4] = FLASH_TYPE_ID;
            rdram.dram[dram_address / 4 + 1] = FLASH_ID;
        }
    } else if ((cart_address & 0x1FFFF) < 0x10000 and flash_mode == .read_array) {
        const base = (cart_address & 0xFFFF) * 2;

        for (0..length) |index| {
            const source = base + index;

            if (dram_address + index >= rdram.DRAM_SIZE) {
                break;
            }

            var value: u8 = 0xFF;

            if (source < FLASH_SIZE) {
                value = flash[source];
            }

            rdram.write_byte(dram_address + @as(u32, @intCast(index)), value);
        }
    }

    return ROM_DMA_CYCLES;
}

fn flash_dma_read(dram_address: u32, cart_address: u32, length: u32) u32 {
    if ((cart_address & 0x1FFFF) == 0 and length == FLASH_PAGE_SIZE and flash_mode == .page_program) {
        for (0..FLASH_PAGE_SIZE) |index| {
            if (dram_address + index >= rdram.DRAM_SIZE) {
                break;
            }

            flash_page_buffer[index] = rdram.read_byte(dram_address + @as(u32, @intCast(index)));
        }
    }

    return ROM_DMA_CYCLES;
}

fn dom2_dma_read(dram_address: u32, cart_address: u32, length: u32) u32 {
    if (dom2 != .flash) {
        dom2 = .sram;
        return sram_dma_read(dram_address, cart_address, length);
    }

    return flash_dma_read(dram_address, cart_address, length);
}

fn dom2_dma_write(dram_address: u32, cart_address: u32, length: u32) u32 {
    if (dom2 != .flash) {
        dom2 = .sram;
        return sram_dma_write(dram_address, cart_address, length);
    }

    return flash_dma_write(dram_address, cart_address, length);
}

fn dma_handler_for(address: u32) ?pi.DmaHandler {
    if (address >= MM_CART_DOM3) {
        return .{ .read = rom_dma_read, .write = rom_dma_write };
    }

    if (address >= MM_CART_ROM) {
        return .{ .read = rom_dma_read, .write = rom_dma_write };
    }

    if (address >= MM_DOM2_ADDR2) {
        return .{ .read = dom2_dma_read, .write = dom2_dma_write };
    }

    return null;
}

fn flash_command(command: u32) void {
    switch (command & 0xFF000000) {
        0x3C000000 => {
            flash_mode = .chip_erase;
        },
        0x4B000000 => {
            flash_mode = .sector_erase;
            flash_erase_page = command & 0xFFFF;
        },
        0x78000000 => {
            flash_status = flash_status | 0x02;

            if (flash_mode == .sector_erase) {
                const offset = (flash_erase_page & 0xFF80) * 128;
                const end = @min(offset + 128 * 128, FLASH_SIZE);

                if (offset < end) {
                    @memset(flash[offset..end], 0xFF);
                }
            } else if (flash_mode == .chip_erase) {
                @memset(&flash, 0xFF);
            }

            mark_changed();
            flash_status = flash_status & ~@as(u32, 0x02);
            flash_status = flash_status | 0x08;
            flash_mode = .status;
        },
        0xA5000000 => {
            flash_status = flash_status | 0x01;

            const offset = (command & 0xFFFF) * 128;

            for (0..FLASH_PAGE_SIZE) |index| {
                if (offset + index < FLASH_SIZE) {
                    flash[offset + index] = flash_page_buffer[index];
                }
            }

            mark_changed();
            flash_status = flash_status & ~@as(u32, 0x01);
            flash_status = flash_status | 0x04;
            flash_mode = .status;
        },
        0xB4000000 => {
            flash_mode = .page_program;
        },
        0xD2000000 => {
            flash_mode = .status;
        },
        0xE1000000 => {
            flash_mode = .read_silicon_id;
            flash_status = flash_status | 0x01;
        },
        0xF0000000 => {
            flash_mode = .read_array;
        },
        else => {},
    }
}

fn read_dom2(address: u32) u32 {
    if (dom2 == .sram) {
        const offset = address & 0xFFFF;

        if (offset + 4 > SRAM_SIZE) {
            return 0;
        }

        return (@as(u32, sram[offset]) << 24) | (@as(u32, sram[offset + 1]) << 16) | (@as(u32, sram[offset + 2]) << 8) | sram[offset + 3];
    }

    if ((address & 0xFFFF) != 0) {
        return 0;
    }

    dom2 = .flash;

    if ((address & 0x1FFFF) == 0 and flash_mode == .status) {
        return flash_status;
    }

    return 0;
}

fn write_dom2(address: u32, value: u32, mask: u32) void {
    if (dom2 == .sram) {
        const offset = address & 0xFFFF;

        if (offset + 4 > SRAM_SIZE) {
            return;
        }

        var word = (@as(u32, sram[offset]) << 24) | (@as(u32, sram[offset + 1]) << 16) | (@as(u32, sram[offset + 2]) << 8) | sram[offset + 3];
        memory.masked_write(&word, value, mask);
        sram[offset] = @truncate(word >> 24);
        sram[offset + 1] = @truncate(word >> 16);
        sram[offset + 2] = @truncate(word >> 8);
        sram[offset + 3] = @truncate(word);
        mark_changed();
        return;
    }

    if ((address & 0xFFFF) != 0) {
        return;
    }

    dom2 = .flash;

    if ((address & 0x1FFFF) == 0 and flash_mode == .status) {
        flash_status = (value & mask) & 0xFF;
    } else if ((address & 0x1FFFF) == 0x10000) {
        flash_command(value & mask);
    }
}

pub fn joybus_process(buf: []u8) void {
    const command = buf[2];
    const rx = joybus.rx_offset(buf);

    switch (command) {
        joybus.CMD_RESET, joybus.CMD_STATUS => {
            if (joybus.format_ok(buf, 1, 3)) {
                if (eeprom_type != joybus.TYPE_NONE) {
                    buf[rx] = @truncate(eeprom_type);
                    buf[rx + 1] = @truncate(eeprom_type >> 8);
                    buf[rx + 2] = 0;
                } else {
                    buf[1] = buf[1] | joybus.NO_RESPONSE;
                }
            }
        },
        joybus.CMD_EEPROM_READ => {
            if (joybus.format_ok(buf, 2, 8)) {
                const address = @as(usize, buf[3]) * EEPROM_BLOCK_SIZE;

                if (address < eeprom_size) {
                    @memcpy(buf[rx .. rx + EEPROM_BLOCK_SIZE], eeprom[address .. address + EEPROM_BLOCK_SIZE]);
                }
            }
        },
        joybus.CMD_EEPROM_WRITE => {
            if (joybus.format_ok(buf, 10, 1)) {
                const address = @as(usize, buf[3]) * EEPROM_BLOCK_SIZE;

                if (address < eeprom_size) {
                    @memcpy(eeprom[address .. address + EEPROM_BLOCK_SIZE], buf[4 .. 4 + EEPROM_BLOCK_SIZE]);
                    buf[rx] = 0;
                    mark_changed();
                }
            }
        },
        else => {},
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &eeprom, &sram, &flash, &eeprom_type, &eeprom_size, &dom2, &flash_mode, &flash_status, &flash_erase_page, &flash_page_buffer, &last_write });
}
