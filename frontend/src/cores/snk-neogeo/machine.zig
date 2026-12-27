const std = @import("std");
const cpu_module = @import("cpu.zig");
const rom = @import("rom.zig");
const video = @import("video.zig");
const rtc = @import("rtc.zig");
const ym2610 = @import("ym2610.zig");

const m68000 = cpu_module.m68000;
const z80 = cpu_module.z80;

pub const CYCLES_PER_FRAME: i64 = 202752;
pub const CYCLES_PER_LINE: i64 = 768;
const NO_IRQ: i64 = 0x7FFFFFFF;
const WATCHDOG_CYCLES: i64 = CYCLES_PER_FRAME * 8;

pub var cpu: m68000.Cpu = undefined;
pub var sound_cpu: z80.Cpu = undefined;

pub var work_ram: [0x10000]u8 = @splat(0);
pub var backup_ram: [0x10000]u8 = @splat(0);
pub var backup_dirty: bool = false;
pub var inputs: [32]u8 = @splat(0);

var vector_bios: bool = true;
var backup_writable: bool = false;
var sound_bios: bool = false;
var code_bank: usize = 0x100000;
var sma_random: u32 = 0x2345;
var kof98_protection: u32 = 0;
var pvc_ram: [0x2000]u8 = @splat(0);

var irq_control: u32 = 0;
var irq_offset: u32 = 0;
var irq_cycles: i64 = NO_IRQ;
var irq_pending: u32 = 0;
var input_select: u32 = 0;

var sound_latch: u32 = 0;
var sound_reply: u32 = 0;
var sound_status: u32 = 1;
var nmi_enabled: bool = false;
var z80_banks: [4]u32 = .{ 2, 6, 0xE, 0x1E };
var z80_ram: [0x800]u8 = @splat(0);

var total_cycles: i64 = 0;
var base_cycles: i64 = 0;
var slice_budget: i32 = 0;
var frame_start: i64 = 0;
var z80_cycles_run: i64 = 0;
var sprite_timer: u32 = 0;
var sprite_speed: u32 = 4;
var sprite_frame_value: u32 = 0;
var watchdog: i64 = 0;

pub fn now_cycles() i64 {
    return base_cycles + @as(i64, slice_budget - cpu.cycles);
}

pub fn current_line() i64 {
    return @divTrunc(now_cycles() - frame_start, CYCLES_PER_LINE);
}

fn neo_line() i64 {
    return @mod(current_line() + 248, 264);
}

fn game_byte(address: u32) u32 {
    return rom.code[address ^ 1];
}

fn bios_byte(address: u32) u32 {
    return rom.bios[address ^ 1];
}

fn vector_byte(address: u32) u32 {
    if (vector_bios) {
        if (address < 0x80) {
            return bios_byte(address);
        }
        return game_byte(address);
    }
    return game_byte(address);
}

fn bios_window_byte(address: u32) u32 {
    if (address < 0x400) {
        if (vector_bios) {
            if (address < 0x80) {
                return game_byte(address);
            }
            return bios_byte(address);
        }
        return bios_byte(address);
    }
    return bios_byte(address);
}

fn read_input(offset: u32) u32 {
    switch (offset) {
        0x00 => return ~@as(u32, inputs[0]) & 0xFF,
        0x01 => return ~@as(u32, inputs[4]) & 0xFF,
        0x81 => return ~@as(u32, inputs[5]) & 0xFF,
        else => return 0xFF,
    }
}

fn read_byte_io(address: u32) u32 {
    switch (address & 0xFE0000) {
        0x300000 => return read_input(address & 0xFF),
        0x320000 => {
            if ((address & 1) == 0) {
                var reply = sound_reply;
                if ((sound_status & 1) == 0) {
                    reply = reply & 0x7F;
                }
                return reply;
            }
            return (~@as(u32, inputs[3]) & 0x3F) | (rtc_read() << 6);
        },
        0x340000 => {
            if ((address & 1) == 0) {
                return ~@as(u32, inputs[1]) & 0xFF;
            }
            return 0xFF;
        },
        0x380000 => {
            if ((address & 1) == 0) {
                return ~@as(u32, inputs[2]) & 0xFF;
            }
            return 0xFF;
        },
        else => return 0xFF,
    }
}

fn rtc_read() u32 {
    return rtc.read(now_cycles());
}

fn read_video(address: u32) u32 {
    switch (address & 6) {
        0, 2 => return video.read_data(),
        4 => return @as(u32, @bitCast(@as(i32, video.modulo))) & 0xFFFF,
        else => {
            const line: u32 = @intCast(neo_line() + 0xF8);
            return ((line << 7) | (sprite_frame_value & 7)) & 0xFFFF;
        },
    }
}

fn is_sma() bool {
    return rom.game_id >= rom.GAME_KOF99 and rom.game_id <= rom.GAME_KOF2000 and rom.game_id != rom.GAME_KOF2002;
}

fn window_byte(a: u32) u32 {
    return rom.code[(code_bank + (a - 0x200000)) ^ 1];
}

fn sma_next() u32 {
    const value = sma_random;
    const bit = ((sma_random >> 2) ^ (sma_random >> 3) ^ (sma_random >> 5) ^ (sma_random >> 6) ^ (sma_random >> 7) ^ (sma_random >> 11) ^ (sma_random >> 12) ^ (sma_random >> 15)) & 1;
    sma_random = ((sma_random << 1) | bit) & 0x0FFFFF;
    return value;
}

fn sma_is_random(a: u32) bool {
    if (rom.sma_game.rng_first == 0 and rom.sma_game.rng_second == 0) {
        return false;
    }
    return a == rom.sma_game.rng_first or a == rom.sma_game.rng_second;
}

fn read_cart_window(a: u32) u32 {
    if (rom.code_length <= 0x100000) {
        return 0xFF;
    }
    if (is_sma()) {
        if (a == 0x2FE446) {
            return 0x9A;
        }
        if (a == 0x2FE447) {
            return 0x37;
        }
        if (a >= 0x2FFC00 and sma_is_random(a & ~@as(u32, 1))) {
            const value = sma_next();
            if ((a & 1) != 0) {
                return value & 0xFF;
            }
            return (value >> 8) & 0xFF;
        }
        return window_byte(a);
    }
    if (rom.game_id == rom.GAME_MSLUG5) {
        if (a >= 0x2FE000) {
            return pvc_ram[(a & 0x1FFF) ^ 1];
        }
        return window_byte(a);
    }
    return rom.code[(code_bank + (a & 0xFFFFF)) ^ 1];
}

fn read_cart_word(a: u32) u32 {
    if (is_sma() and rom.code_length > 0x100000) {
        if (a == 0x2FE446) {
            return 0x9A37;
        }
        if (a >= 0x2FFC00 and sma_is_random(a)) {
            return sma_next() & 0xFFFF;
        }
        return (window_byte(a) << 8) | window_byte(a + 1);
    }
    return (read8(a) << 8) | read8(a + 1);
}

fn read8(address: u32) u32 {
    const a = address & 0xFFFFFF;
    if (a < 0x100000) {
        if (a < 0x400) {
            return vector_byte(a);
        }
        return game_byte(a);
    }
    if (a < 0x200000) {
        return work_ram[a & 0xFFFF];
    }
    if (a < 0x300000) {
        return read_cart_window(a);
    }
    if (a < 0x3C0000) {
        return read_byte_io(a);
    }
    if (a < 0x3E0000) {
        if ((a & 1) != 0) {
            return 0xFF;
        }
        return read_video(a) >> 8;
    }
    if (a >= 0x400000 and a < 0x800000) {
        if (a < 0x402000) {
            return video.palette_ram[video.palette_bank][(a & 0x1FFF)];
        }
        return video.palette_ram[0][a & 0x1FFF];
    }
    if (a >= 0xC00000 and a < 0xC80000) {
        return bios_window_byte(a & 0x7FFFF);
    }
    if (a >= 0xD00000 and a < 0xE00000) {
        return backup_ram[a & 0xFFFF];
    }
    if (a >= 0x800000 and a < 0xC00000) {
        return 0xFF;
    }
    return 0xFF;
}

fn read16(address: u32) u32 {
    const a = address & 0xFFFFFE;
    if (a < 0x100000 and a >= 0x400) {
        return (@as(u32, rom.code[a + 1]) << 8) | rom.code[a];
    }
    if (a >= 0x3C0000 and a < 0x3E0000) {
        return read_video(a);
    }
    if (a >= 0x200000 and a < 0x300000) {
        return read_cart_word(a);
    }
    return (read8(a) << 8) | read8(a + 1);
}

fn fetch16(address: u32) u32 {
    return read16(address);
}

fn write_palette(address: u32, value: u32) void {
    video.write_palette_byte(address & 0x1FFF, @intCast(value & 0xFF));
}

fn write_io1(offset: u32, value: u32) void {
    switch (offset) {
        0x01 => input_select = value,
        0x51, 0xD1 => rtc_write((value & 2) != 0, (value & 1) != 0, (value & 4) != 0),
        else => {},
    }
}

fn rtc_write(clock: bool, data: bool, strobe: bool) void {
    rtc.write(now_cycles(), clock, strobe, data);
}

fn write_io2(offset: u32) void {
    switch (offset) {
        0x01 => video.set_dark(false),
        0x11 => video.set_dark(true),
        0x03 => vector_bios = true,
        0x0B => {
            video.bios_text = true;
            sound_bios = true;
        },
        0x0D => backup_writable = false,
        0x0F => video.set_palette_bank(1),
        0x13 => vector_bios = false,
        0x1B => {
            video.bios_text = false;
            sound_bios = false;
        },
        0x1D => backup_writable = true,
        0x1F => video.set_palette_bank(0),
        else => {},
    }
}

fn send_sound(command: u32) void {
    sync_sound();
    sound_status = sound_status & ~@as(u32, 1);
    sound_latch = command & 0xFF;
    if (nmi_enabled) {
        z80.set_nmi(&sound_cpu, true);
        z80.set_nmi(&sound_cpu, false);
    }
}

fn update_irq_ack(value: u32) void {
    irq_pending = irq_pending & ~(value & 7);
    update_irq_line();
}

fn update_irq_line() void {
    var level: u32 = 0;
    if ((irq_pending & 1) != 0) {
        level = 3;
    } else if ((irq_pending & 2) != 0) {
        level = 2;
    } else if ((irq_pending & 4) != 0) {
        level = 1;
    }
    m68000.set_irq(&cpu, level);
}

fn convert_position(offset: u32) i64 {
    return @as(i64, offset) * 2;
}

fn write_video(address: u32, value: u32) void {
    switch (address & 14) {
        0x00 => video.set_address(value),
        0x02 => video.write_data(value),
        0x04 => video.set_modulo(value),
        0x06 => {
            sprite_speed = value >> 8;
            irq_control = value;
        },
        0x08 => irq_offset = (irq_offset & 0xFFFF) | ((value & 0x7FFF) << 16),
        0x0A => {
            irq_offset = (irq_offset & 0xFFFF0000) | value;
            if ((irq_control & 0x20) != 0) {
                irq_cycles = now_cycles() - frame_start + convert_position(irq_offset + 8);
                if (irq_cycles < 0) {
                    irq_cycles = NO_IRQ;
                }
            }
        },
        0x0C => update_irq_ack(value),
        else => {},
    }
}

fn write8(address: u32, value: u32) void {
    const a = address & 0xFFFFFF;
    const byte = value & 0xFF;
    if (a >= 0x100000 and a < 0x200000) {
        work_ram[a & 0xFFFF] = @intCast(byte);
        return;
    }
    if (a >= 0x300000 and a < 0x3C0000) {
        switch (a & 0xFF0000) {
            0x300000 => {
                if ((a & 1) == 1) {
                    watchdog = frame_start - now_cycles();
                }
            },
            0x320000 => {
                if ((a & 1) == 0) {
                    send_sound(byte);
                }
            },
            0x380000 => write_io1(a & 0xFF, byte),
            0x3A0000 => write_io2(a & 0x1F),
            else => {},
        }
        return;
    }
    if (a >= 0x3C0000 and a < 0x3E0000) {
        if ((a & 1) == 0) {
            write_video(a, byte | (byte << 8));
        }
        return;
    }
    if (a >= 0x400000 and a < 0x800000) {
        write_palette(a, byte);
        return;
    }
    if (a >= 0xD00000 and a < 0xE00000) {
        if (backup_writable) {
            backup_ram[a & 0xFFFF] = @intCast(byte);
            backup_dirty = true;
        }
        return;
    }
    if (a >= 0x200000 and a < 0x300000) {
        write_cart_byte(a, byte);
    }
}

fn kof98_patch() void {
    if (kof98_protection == 0x0090) {
        patch_long(0x00C200FD);
    } else if (kof98_protection == 0x00F0) {
        patch_long(0x4E454F2D);
    }
}

fn patch_long(value: u32) void {
    rom.code[0x400] = @intCast(value & 0xFF);
    rom.code[0x401] = @intCast((value >> 8) & 0xFF);
    rom.code[0x402] = @intCast((value >> 16) & 0xFF);
    rom.code[0x403] = @intCast((value >> 24) & 0xFF);
    rom.code[0x101] = @intCast((value >> 24) & 0xFF);
    rom.code[0x100] = @intCast((value >> 16) & 0xFF);
    rom.code[0x103] = @intCast((value >> 8) & 0xFF);
    rom.code[0x102] = @intCast(value & 0xFF);
}

fn pvc_trigger(a: u32) void {
    if (a >= 0x2FFFE0 and a <= 0x2FFFE1) {
        const b1: u32 = pvc_ram[0x1FE1];
        const b2: u32 = pvc_ram[0x1FE0];
        pvc_ram[0x1FE2] = @intCast(((b2 & 0xF) << 1) | ((b1 >> 4) & 1));
        pvc_ram[0x1FE3] = @intCast((((b2 >> 4) & 0xF) << 1) | ((b1 >> 5) & 1));
        pvc_ram[0x1FE4] = @intCast(((b1 & 0xF) << 1) | ((b1 >> 6) & 1));
        pvc_ram[0x1FE5] = @intCast(b1 >> 7);
    } else if (a >= 0x2FFFE8 and a <= 0x2FFFEB) {
        const b1: u32 = pvc_ram[0x1FE9];
        const b2: u32 = pvc_ram[0x1FE8];
        const b3: u32 = pvc_ram[0x1FEB];
        const b4: u32 = pvc_ram[0x1FEA];
        pvc_ram[0x1FEC] = @intCast((b2 >> 1) | ((b1 >> 1) << 4));
        pvc_ram[0x1FED] = @intCast((b4 >> 1) | ((b2 & 1) << 4) | ((b1 & 1) << 5) | ((b4 & 1) << 6) | ((b3 & 1) << 7));
    } else if (a >= 0x2FFFF0 and a <= 0x2FFFF3) {
        var bank: usize = (@as(usize, pvc_ram[0x1FF3]) << 16) | (@as(usize, pvc_ram[0x1FF2]) << 8) | pvc_ram[0x1FF1];
        bank = bank + ((@as(usize, rom.code[0x108]) & 0x10) << 16);
        code_bank = bank;
        pvc_ram[0x1FF0] = 0xA0;
        pvc_ram[0x1FF1] = pvc_ram[0x1FF1] & 0xFE;
        pvc_ram[0x1FF3] = pvc_ram[0x1FF3] & 0x7F;
    }
}

fn write_cart_byte(a: u32, byte: u32) void {
    if (rom.game_id == rom.GAME_KOF98 and a < 0x2FFC00) {
        if (a == 0x20AAAA) {
            kof98_protection = (kof98_protection & 0x00FF) | (byte << 8);
            kof98_patch();
            kof98_protection = (kof98_protection & 0xFF00) | byte;
            kof98_patch();
        } else if (a == 0x20AAAB) {
            kof98_protection = (kof98_protection & 0xFF00) | byte;
            kof98_patch();
        }
        return;
    }
    if (is_sma()) {
        return;
    }
    if (rom.game_id == rom.GAME_MSLUG5) {
        if (a >= 0x2FE000) {
            pvc_ram[(a & 0x1FFF) ^ 1] = @intCast(byte);
            pvc_trigger(a);
        }
        return;
    }
    if (rom.code_length > 0x100000 and a >= 0x2FFFF0) {
        code_bank = bank_offset(byte);
    }
}

fn write_cart_word(a: u32, value: u32) void {
    if (rom.game_id == rom.GAME_KOF98 and a < 0x2FFC00) {
        if (a == 0x20AAAA) {
            kof98_protection = value & 0xFFFF;
            kof98_patch();
        }
        return;
    }
    if (is_sma()) {
        if (a == rom.sma_game.bank_address) {
            var index: usize = 0;
            for (0..6) |bit| {
                index = index | (@as(usize, (value >> rom.sma_game.bits[bit]) & 1) << @intCast(bit));
            }
            if (index < rom.sma_game.offsets.len) {
                code_bank = rom.sma_game.offsets[index];
            } else {
                code_bank = 0;
            }
        }
        return;
    }
    if (rom.game_id == rom.GAME_MSLUG5) {
        if (a >= 0x2FE000) {
            pvc_ram[a & 0x1FFE] = @intCast(value & 0xFF);
            pvc_ram[(a & 0x1FFE) + 1] = @intCast((value >> 8) & 0xFF);
            pvc_trigger(a);
        }
        return;
    }
    if (rom.code_length > 0x100000 and a >= 0x2FFFF0) {
        code_bank = bank_offset(value);
    }
}

fn bank_offset(value: u32) usize {
    var bank: usize = 0x100000 + ((value & 7) << 20);
    if (bank >= rom.code_length) {
        bank = 0x100000;
    }
    return bank;
}

fn write16(address: u32, value: u32) void {
    const a = address & 0xFFFFFE;
    if (a >= 0x3C0000 and a < 0x3E0000) {
        write_video(a, value);
        return;
    }
    if (a >= 0x400000 and a < 0x800000) {
        video.write_palette_word(a & 0x1FFF, value);
        return;
    }
    if (a >= 0x200000 and a < 0x300000) {
        write_cart_word(a, value);
        return;
    }
    write8(a, value >> 8);
    write8(a + 1, value & 0xFF);
}

fn acknowledge(level: u32) u32 {
    _ = level;
    return m68000.AUTOVECTOR;
}

fn bus_reset() void {}

fn z80_rom_byte(address: u32) u32 {
    if (address < 0x8000) {
        if (sound_bios) {
            return rom.bios_sound[address];
        }
        return rom.sound[address];
    }
    var offset: u32 = 0;
    if (address < 0xC000) {
        offset = (z80_banks[0] << 14) + (address - 0x8000);
    } else if (address < 0xE000) {
        offset = (z80_banks[1] << 13) + (address - 0xC000);
    } else if (address < 0xF000) {
        offset = (z80_banks[2] << 12) + (address - 0xE000);
    } else {
        offset = (z80_banks[3] << 11) + (address - 0xF000);
    }
    return rom.sound[offset & 0x7FFFF];
}

fn z80_read(address: u32) u32 {
    const a = address & 0xFFFF;
    if (a >= 0xF800) {
        return z80_ram[a - 0xF800];
    }
    return z80_rom_byte(a);
}

fn z80_write(address: u32, value: u32) void {
    const a = address & 0xFFFF;
    if (a >= 0xF800) {
        z80_ram[a - 0xF800] = @intCast(value & 0xFF);
    }
}

fn z80_read_port(address: u32) u32 {
    switch (address & 0xFF) {
        0x00 => {
            sound_status = 1;
            return sound_latch;
        },
        0x04 => return ym2610.read(0),
        0x05 => return ym2610.read(1),
        0x06 => return ym2610.read(2),
        0x07 => return ym2610.read(3),
        0x08 => z80_banks[3] = (address >> 8) & 0x7F,
        0x09 => z80_banks[2] = (address >> 8) & 0x3F,
        0x0A => z80_banks[1] = (address >> 8) & 0x1F,
        0x0B => z80_banks[0] = (address >> 8) & 0x0F,
        else => {},
    }
    return 0;
}

fn z80_write_port(address: u32, value: u32) void {
    switch (address & 0xFF) {
        0x00 => sound_latch = 0,
        0x04, 0x05, 0x06, 0x07 => ym2610.write(address & 3, value, sound_cpu.total),
        0x08 => nmi_enabled = true,
        0x18 => nmi_enabled = false,
        0x0C => sound_reply = value & 0xFF,
        else => {},
    }
}

fn z80_acknowledge() u32 {
    return 0xFF;
}

pub var audio: [4096 * 2]i16 = undefined;
pub var audio_frames: usize = 0;
var sample_boundary: i64 = 0;

fn ym_irq(asserted: bool) void {
    z80.set_irq(&sound_cpu, asserted);
}

fn run_timers() void {
    for (0..2) |timer| {
        if (ym2610.timer_due[timer] <= sound_cpu.total) {
            ym2610.timer_over(timer, ym2610.timer_due[timer]);
        }
    }
}

pub fn sync_sound() void {
    const target = @divTrunc(now_cycles(), 3);
    for (0..4096) |_| {
        if (sample_boundary + ym2610.CYCLES_PER_TICK > target) {
            break;
        }
        const end = sample_boundary + ym2610.CYCLES_PER_TICK;
        if (end > sound_cpu.total) {
            _ = z80.run(&sound_cpu, @intCast(end - sound_cpu.total));
        }
        run_timers();
        sample_boundary = end;
        const frame = ym2610.generate();
        if (audio_frames < 4096) {
            audio[audio_frames * 2] = @intCast(frame[0]);
            audio[audio_frames * 2 + 1] = @intCast(frame[1]);
            audio_frames = audio_frames + 1;
        }
    }
    if (target > sound_cpu.total) {
        _ = z80.run(&sound_cpu, @intCast(target - sound_cpu.total));
        run_timers();
    }
}

pub fn reset() void {
    cpu = m68000.init(.{
        .read8 = read8,
        .read16 = read16,
        .fetch16 = fetch16,
        .write8 = write8,
        .write16 = write16,
        .acknowledge = acknowledge,
        .reset = bus_reset,
    });
    sound_cpu = z80.init(.{
        .read = z80_read,
        .write = z80_write,
        .fetch = z80_read,
        .read_port = z80_read_port,
        .write_port = z80_write_port,
        .acknowledge = z80_acknowledge,
    });
    @memset(&work_ram, 0);
    @memset(&z80_ram, 0);
    @memset(&inputs, 0);
    vector_bios = true;
    backup_writable = false;
    sound_bios = false;
    code_bank = 0x100000;
    sma_random = 0x2345;
    kof98_protection = 0;
    @memset(&pvc_ram, 0);
    irq_control = 0;
    irq_offset = 0;
    irq_cycles = NO_IRQ;
    irq_pending = 0;
    input_select = 0;
    sound_latch = 0;
    sound_reply = 0;
    sound_status = 1;
    nmi_enabled = false;
    z80_banks = .{ 2, 6, 0xE, 0x1E };
    total_cycles = 0;
    base_cycles = 0;
    slice_budget = 0;
    frame_start = 0;
    sprite_timer = 0;
    sprite_speed = 4;
    sprite_frame_value = 0;
    watchdog = 0;
    frame_index = 0;
    video.reset();
    rtc.init(clock_seconds, 0);
    z80.reset(&sound_cpu);
    sample_boundary = 0;
    audio_frames = 0;
    ym2610.irq_handler = ym_irq;
    ym2610.set_rom(rom.adpcm_a[0..rom.adpcm_a_length], rom.adpcm_b[0..rom.adpcm_b_length]);
    ym2610.reset();
    m68000.reset(&cpu);
}

fn run_until(target: i64) void {
    if (target > total_cycles) {
        slice_budget = @intCast(target - total_cycles);
        base_cycles = total_cycles;
        const ran = m68000.run(&cpu, slice_budget);
        total_cycles = total_cycles + ran;
    }
}

fn raster_slice(line_end: i64) void {
    _ = line_end;
}

fn run_segment(end: i64) void {
    for (0..4096) |_| {
        if (total_cycles >= end) {
            break;
        }
        const relative = total_cycles - frame_start;
        if ((irq_control & 0x10) != 0 and irq_cycles < NO_IRQ and relative >= irq_cycles) {
            irq_pending = irq_pending | 2;
            update_irq_line();
            if ((irq_control & 0x80) != 0) {
                irq_cycles = irq_cycles + convert_position(irq_offset + 1);
            }
            video.render_slice(slice_line());
        }
        var stop = end;
        if (irq_cycles < NO_IRQ and (irq_control & 0x10) != 0 and relative < irq_cycles and frame_start + irq_cycles < stop) {
            stop = frame_start + irq_cycles;
        }
        run_until(stop);
    }
}

fn slice_line() i32 {
    return @intCast(neo_line() - 5);
}

pub fn run_frame() void {
    if (watchdog > WATCHDOG_CYCLES) {
        reset();
    }
    audio_frames = 0;
    frame_start = total_cycles - (total_cycles - frame_start_aligned());
    frame_start = frame_start_aligned();
    inputs[5] = (inputs[5] & 0x1F) | 0x40;
    inputs[3] = inputs[3] | 0x20;
    run_segment(frame_start + CYCLES_PER_LINE * 16);
    if ((irq_control & 8) == 0) {
        sprite_timer = sprite_timer + 1;
        if (sprite_timer > sprite_speed) {
            sprite_timer = 0;
            sprite_frame_value = sprite_frame_value + 1;
        }
    }
    video.sprite_frame = sprite_frame_value;
    run_segment(frame_start + CYCLES_PER_LINE * 40);
    video.begin_frame();
    run_segment(frame_start + CYCLES_PER_FRAME);
    video.end_frame();
    irq_pending = irq_pending | 4;
    update_irq_line();
    if ((irq_control & 0x40) != 0) {
        irq_cycles = convert_position(irq_offset);
    }
    if (irq_cycles < NO_IRQ) {
        irq_cycles = irq_cycles - 0;
        if (irq_cycles < 0) {
            irq_cycles = NO_IRQ;
        }
    }
    sync_sound();
    watchdog = watchdog + (now_cycles() - frame_start);
    frame_index = frame_index + 1;
}

var frame_index: i64 = 0;

pub fn skip_bios_intro() void {
    for (0..600) |_| {
        if (!vector_bios) {
            break;
        }
        run_frame();
    }
    audio_frames = 0;
}

pub fn take_backup_dirty() bool {
    const result = backup_dirty;
    backup_dirty = false;
    return result;
}

pub var clock_seconds: i64 = 0;

fn frame_start_aligned() i64 {
    return frame_index * CYCLES_PER_FRAME;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &cpu,
        &sound_cpu,
        &work_ram,
        &backup_ram,
        &backup_dirty,
        &inputs,
        &vector_bios,
        &backup_writable,
        &sound_bios,
        &code_bank,
        &sma_random,
        &kof98_protection,
        &pvc_ram,
        &irq_control,
        &irq_offset,
        &irq_cycles,
        &irq_pending,
        &input_select,
        &sound_latch,
        &sound_reply,
        &sound_status,
        &nmi_enabled,
        &z80_banks,
        &z80_ram,
        &total_cycles,
        &base_cycles,
        &slice_budget,
        &frame_start,
        &z80_cycles_run,
        &sprite_timer,
        &sprite_speed,
        &sprite_frame_value,
        &watchdog,
        &audio,
        &audio_frames,
        &sample_boundary,
        &frame_index,
        &clock_seconds,
    });
}
