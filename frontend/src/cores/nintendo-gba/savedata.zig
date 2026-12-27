const gba = @import("gba.zig");
const timing = @import("timing.zig");

pub const Kind = enum { autodetect, none, sram, sram512, flash512, flash1m, eeprom, eeprom512 };

pub const FLASH_BASE: u32 = 0x0E005555;

const FLASH_BASE_HIGH: u32 = 0x5555;
const FLASH_BASE_LOW: u32 = 0x2AAA;

const SIZE_SRAM: usize = 0x8000;
const SIZE_SRAM512: usize = 0x10000;
const SIZE_FLASH512: usize = 0x10000;
const SIZE_FLASH1M: usize = 0x20000;
const SIZE_EEPROM: usize = 0x2000;
const SIZE_EEPROM512: usize = 0x200;

const FLASH_ERASE_CYCLES: i32 = 30000;
const FLASH_PROGRAM_CYCLES: i32 = 650;
const EEPROM_SETTLE_CYCLES: i32 = 115000;

const EEPROM_COMMAND_NULL: u32 = 0;
const EEPROM_COMMAND_PENDING: u32 = 1;
const EEPROM_COMMAND_WRITE: u32 = 2;
const EEPROM_COMMAND_READ_PENDING: u32 = 3;
const EEPROM_COMMAND_READ: u32 = 4;

const FLASH_COMMAND_START: u32 = 0xAA;
const FLASH_COMMAND_CONTINUE: u32 = 0x55;
const FLASH_COMMAND_ERASE_CHIP: u32 = 0x10;
const FLASH_COMMAND_ERASE_SECTOR: u32 = 0x30;
const FLASH_COMMAND_NONE: u32 = 0;
const FLASH_COMMAND_ERASE: u32 = 0x80;
const FLASH_COMMAND_ID: u32 = 0x90;
const FLASH_COMMAND_PROGRAM: u32 = 0xA0;
const FLASH_COMMAND_SWITCH_BANK: u32 = 0xB0;
const FLASH_COMMAND_TERMINATE: u32 = 0xF0;

const FLASH_STATE_RAW: u32 = 0;
const FLASH_STATE_START: u32 = 1;
const FLASH_STATE_CONTINUE: u32 = 2;

const FLASH_ID_PANASONIC: u32 = 0x1B32;
const FLASH_ID_SANYO: u32 = 0x1362;

pub var kind: Kind = .autodetect;
pub var data: [SIZE_FLASH1M]u8 = @splat(0xFF);

var loaded: [SIZE_FLASH1M]u8 = @splat(0);
var loaded_size: usize = 0;

var command: u32 = EEPROM_COMMAND_NULL;
var flash_state: u32 = FLASH_STATE_RAW;
var read_bits_remaining: i32 = 0;
var read_address: u32 = 0;
var write_address: u32 = 0;
var current_bank: usize = 0;
var settling: u32 = 0;
var dirty: bool = false;

var dust: timing.Event = .{ .callback = &on_settled, .priority = 0x70 };

fn on_settled(_: *timing.Timing, _: ?*anyopaque, _: u32) void {}

pub fn load(bytes: []const u8) void {
    loaded_size = @min(bytes.len, loaded.len);
    @memcpy(loaded[0..loaded_size], bytes[0..loaded_size]);
    kind = .autodetect;
    dirty = false;
}

pub fn reset() void {
    command = EEPROM_COMMAND_NULL;
    flash_state = FLASH_STATE_RAW;
}

pub fn force_kind(target: Kind) void {
    if (kind == target) {
        return;
    }

    kind = .autodetect;

    switch (target) {
        .flash512, .flash1m => {
            kind = target;
            start_flash();
        },
        .eeprom, .eeprom512 => {
            kind = target;
            start_eeprom();
        },
        .sram => start_sram(),
        .sram512 => start_sram512(),
        .none => kind = .none,
        .autodetect => {},
    }
}

fn fill_from_loaded(size: usize) usize {
    @memset(data[0..size], 0);
    const end = @min(loaded_size, size);
    @memcpy(data[0..end], loaded[0..end]);
    return end;
}

pub fn start_flash() void {
    if (kind == .autodetect) {
        kind = .flash512;
    }
    if (kind != .flash512 and kind != .flash1m) {
        return;
    }

    var size = SIZE_FLASH512;
    if (kind == .flash1m) {
        size = SIZE_FLASH1M;
    }

    const end = fill_from_loaded(size);
    current_bank = 0;

    if (end < SIZE_FLASH512) {
        @memset(data[end..size], 0xFF);
    }
}

pub fn start_eeprom() void {
    if (kind == .autodetect) {
        kind = .eeprom512;
    } else if (kind != .eeprom512 and kind != .eeprom) {
        return;
    }

    const end = fill_from_loaded(SIZE_EEPROM);

    if (end < SIZE_EEPROM512) {
        @memset(data[end..SIZE_EEPROM512], 0xFF);
    }
}

pub fn start_sram() void {
    if (kind != .autodetect) {
        return;
    }
    kind = .sram;

    const end = fill_from_loaded(SIZE_SRAM);
    if (end < SIZE_SRAM) {
        @memset(data[end..SIZE_SRAM], 0xFF);
    }
}

pub fn start_sram512() void {
    if (kind != .autodetect) {
        return;
    }
    kind = .sram512;

    const end = fill_from_loaded(SIZE_SRAM512);
    if (end < SIZE_SRAM512) {
        @memset(data[end..SIZE_SRAM512], 0xFF);
    }
}

pub fn is_eeprom() bool {
    return kind == .eeprom or kind == .eeprom512;
}

pub fn mark_dirty() void {
    dirty = true;
}

pub fn get_size() usize {
    return switch (kind) {
        .sram => SIZE_SRAM,
        .sram512 => SIZE_SRAM512,
        .flash512 => SIZE_FLASH512,
        .flash1m => SIZE_FLASH1M,
        .eeprom => SIZE_EEPROM,
        .eeprom512 => SIZE_EEPROM512,
        else => 0,
    };
}

pub fn take_dirty() bool {
    const result = dirty;
    dirty = false;
    return result;
}

pub fn clean(_: u32) void {}

fn is_settling() bool {
    return timing.is_scheduled(&gba.timing_state, &dust);
}

fn schedule_settle(cycles: i32) void {
    timing.deschedule(&gba.timing_state, &dust);
    timing.schedule(&gba.timing_state, &dust, cycles);
}

pub fn read_flash(full_address: u32) u32 {
    const address = full_address & 0xFFFF;

    if (command == FLASH_COMMAND_ID and address < 2) {
        if (kind == .flash512) {
            return (FLASH_ID_PANASONIC >> @intCast(address * 8)) & 0xFF;
        }
        if (kind == .flash1m) {
            return (FLASH_ID_SANYO >> @intCast(address * 8)) & 0xFF;
        }
    }

    const value: u32 = data[current_bank + address];

    if (is_settling() and (address >> 12) == settling) {
        return (value ^ 0x80) & 0x80;
    }

    return value;
}

pub fn write_flash(full_address: u32, value: u8) void {
    const address = full_address & 0xFFFF;
    const byte: u32 = value;

    if (flash_state == FLASH_STATE_RAW) {
        if (command == FLASH_COMMAND_PROGRAM) {
            dirty = true;
            data[current_bank + address] = value;
            command = FLASH_COMMAND_NONE;
            schedule_settle(FLASH_PROGRAM_CYCLES);
        } else if (command == FLASH_COMMAND_SWITCH_BANK) {
            if (address == 0 and byte < 2) {
                switch_bank(byte);
            }
            command = FLASH_COMMAND_NONE;
        } else if (address == FLASH_BASE_HIGH and byte == FLASH_COMMAND_START) {
            flash_state = FLASH_STATE_START;
        }
        return;
    }

    if (flash_state == FLASH_STATE_START) {
        if (address == FLASH_BASE_LOW and byte == FLASH_COMMAND_CONTINUE) {
            flash_state = FLASH_STATE_CONTINUE;
        } else {
            flash_state = FLASH_STATE_RAW;
        }
        return;
    }

    flash_state = FLASH_STATE_RAW;

    if (address == FLASH_BASE_HIGH) {
        if (command == FLASH_COMMAND_NONE) {
            if (byte == FLASH_COMMAND_ERASE or byte == FLASH_COMMAND_ID or byte == FLASH_COMMAND_PROGRAM or byte == FLASH_COMMAND_SWITCH_BANK) {
                command = byte;
            }
        } else if (command == FLASH_COMMAND_ERASE) {
            if (byte == FLASH_COMMAND_ERASE_CHIP) {
                erase_flash();
            }
            command = FLASH_COMMAND_NONE;
        } else if (command == FLASH_COMMAND_ID) {
            if (byte == FLASH_COMMAND_TERMINATE) {
                command = FLASH_COMMAND_NONE;
            }
        } else {
            command = FLASH_COMMAND_NONE;
        }
    } else if (command == FLASH_COMMAND_ERASE and byte == FLASH_COMMAND_ERASE_SECTOR) {
        erase_flash_sector(address);
        command = FLASH_COMMAND_NONE;
    }
}

fn switch_bank(bank: u32) void {
    if (bank > 0 and kind == .flash512) {
        kind = .flash1m;
        if (loaded_size < SIZE_FLASH1M) {
            @memset(data[SIZE_FLASH512..SIZE_FLASH1M], 0xFF);
        }
    }

    current_bank = @as(usize, bank) << 16;
}

fn erase_flash() void {
    dirty = true;

    var size = SIZE_FLASH512;
    if (kind == .flash1m) {
        size = SIZE_FLASH1M;
    }

    @memset(data[0..size], 0xFF);
}

fn erase_flash_sector(sector_start: u32) void {
    dirty = true;
    settling = sector_start >> 12;
    schedule_settle(FLASH_ERASE_CYCLES);

    const start = current_bank + (sector_start & ~@as(u32, 0xFFF));
    @memset(data[start .. start + 0x1000], 0xFF);
}

fn ensure_eeprom(size: u32) void {
    if (size < SIZE_EEPROM512) {
        return;
    }
    if (kind == .eeprom) {
        return;
    }

    kind = .eeprom;

    if (loaded_size < SIZE_EEPROM) {
        const start = @max(loaded_size, SIZE_EEPROM512);
        @memset(data[start..SIZE_EEPROM], 0xFF);
    }
}

pub fn write_eeprom(value: u32, write_size: u32) void {
    if (command == EEPROM_COMMAND_PENDING) {
        command = (command << 1) | (value & 1);
        if (command == EEPROM_COMMAND_WRITE) {
            write_address = 0;
        } else {
            read_address = 0;
        }
        return;
    }

    if (command == EEPROM_COMMAND_WRITE) {
        if (write_size > 65) {
            write_address = (write_address << 1) | ((value & 1) << 6);
        } else if (write_size == 1) {
            command = EEPROM_COMMAND_NULL;
        } else if ((write_address >> 3) < SIZE_EEPROM) {
            ensure_eeprom(write_address >> 3);
            const shift: u3 = @intCast(7 - (write_address & 7));
            var current = data[write_address >> 3];
            current = current & ~(@as(u8, 1) << shift);
            current = current | (@as(u8, @intCast(value & 1)) << shift);
            dirty = true;
            data[write_address >> 3] = current;
            schedule_settle(EEPROM_SETTLE_CYCLES);
            write_address = write_address + 1;
        }
        return;
    }

    if (command == EEPROM_COMMAND_READ_PENDING) {
        if (write_size > 1) {
            read_address = read_address << 1;
            if (value & 1 != 0) {
                read_address = read_address | 0x40;
            }
        } else {
            read_bits_remaining = 68;
            command = EEPROM_COMMAND_READ;
        }
        return;
    }

    command = value & 1;
}

pub fn read_eeprom() u32 {
    if (command != EEPROM_COMMAND_READ) {
        if (!is_settling()) {
            return 1;
        }
        return 0;
    }

    read_bits_remaining = read_bits_remaining - 1;

    if (read_bits_remaining < 64) {
        const step: u32 = @intCast(63 - read_bits_remaining);
        const address = (read_address + step) >> 3;
        ensure_eeprom(address);

        if (address >= SIZE_EEPROM) {
            return 0xFF;
        }

        const value = data[address] >> @intCast(7 - (step & 7));

        if (read_bits_remaining == 0) {
            command = EEPROM_COMMAND_NULL;
        }

        return value & 1;
    }

    return 0;
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &kind,
        &data,
        &command,
        &flash_state,
        &read_bits_remaining,
        &read_address,
        &write_address,
        &current_bank,
        &settling,
        &dirty,
    });
}

pub fn scheduled_event() *timing.Event {
    return &dust;
}
