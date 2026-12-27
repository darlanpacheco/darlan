const cpu_module = @import("cpu.zig");
const rom = @import("rom.zig");
const eeprom = @import("eeprom.zig");
const sound = @import("sound.zig");
const video = @import("video.zig");

const m68000 = cpu_module.m68000;

pub const CYCLES_PER_FRAME: i32 = 197884;
pub const SCANLINES: i32 = 262;
pub const FIRST_LINE: i32 = 0x10;

pub var cpu: m68000.Cpu = undefined;

pub var work_ram: [0x10000]u8 = @splat(0);
pub var video_ram: [0x30000]u8 = @splat(0);
pub var registers: [0x100]u8 = @splat(0);
pub var extra_ram: [0x4000]u8 = @splat(0);
pub var object_ram: [0x10000]u8 = @splat(0);
pub var four_registers: [0x10]u8 = @splat(0);

pub var object_bank: u32 = 0;
pub var inputs: [0x200]u8 = @splat(0);

var total_cycles: u64 = 0;
var base_cycles: u64 = 0;
var slice_budget: i32 = 0;
var frame_index: u64 = 0;
var frame_start: u64 = 0;
var raster_counter: [3]u32 = .{ 0, 0, 0 };
var raster_reload: [3]u32 = .{ 0x1FF, 0x1FF, 0 };
var raster_line_cycles: u64 = 0;

fn now_cycles() u64 {
    return base_cycles + @as(u64, @intCast(slice_budget - cpu.cycles));
}

fn sync_sound() void {
    sound.run_to(now_cycles() * sound.CYCLES_PER_FRAME / @as(u64, @intCast(CYCLES_PER_FRAME)));
}

fn program_byte(table: []const u8, address: u32) u32 {
    return table[address ^ 1];
}

fn program_word(table: []const u8, address: u32) u32 {
    return (@as(u32, table[address + 1]) << 8) | table[address];
}

fn line_cycles(line: i32) i32 {
    return @intCast(@divTrunc(@as(i64, line) * CYCLES_PER_FRAME, SCANLINES));
}

fn raster_register(port: u32) usize {
    if (port < 0x150) {
        return 2;
    }
    return (port - 0x150) >> 1;
}

fn raster_read(index: usize) u32 {
    if (index == 2) {
        const line_length: i64 = line_cycles(1);
        var position: i64 = 0;
        if (line_length > 0) {
            position = @divTrunc(@as(i64, @intCast(now_cycles() -% raster_line_cycles)) * 512, line_length);
        }
        if (position < 0) {
            position = 0;
        }
        if (position > 511) {
            position = 511;
        }
        const counter: i64 = raster_counter[2];
        const value: i64 = ((counter - @divTrunc(position, 2)) << 1) & 0x1FE;
        return @as(u32, @intCast(value)) | (registers[0x4F] & 1);
    }
    return raster_counter[index] & 0x1FF;
}

fn raster_write(index: usize, value: u32) void {
    if (index == 2) {
        raster_reload[2] = (value >> 1) & 0xFF;
        return;
    }
    raster_reload[index] = value & 0x1FF;
    if ((value & 0x8000) != 0) {
        raster_counter[index] = raster_reload[index];
    }
}

fn read_port(address: u32) u32 {
    const port = address & 0x1FF;
    if (port >= 0x14E and port < 0x154) {
        const value = raster_read(raster_register(port));
        if ((port & 1) == 0) {
            return value >> 8;
        }
        return value & 0xFF;
    }
    switch (port) {
        0x021 => return (~@as(u32, inputs[0x21]) & 0xFE) | eeprom.read(),
        0x030 => return 0xE0,
        0x031 => return 0x21,
        else => {},
    }
    if (port < 0x100) {
        return ~@as(u32, inputs[port]) & 0xFF;
    }
    return registers[port & 0xFF];
}

fn write_port(address: u32, value: u32) void {
    const port = address & 0x1FF;
    if (port >= 0x100) {
        registers[port & 0xFF] = @intCast(value & 0xFF);
        if (port >= 0x14E and port < 0x154 and (port & 1) != 0) {
            const base: usize = port & 0xFE;
            raster_write(raster_register(port), (@as(u32, registers[base]) << 8) | registers[base + 1]);
        }
        if (port == 0x10B) {
            video.latch_palette(&registers);
            video.update_palette(&registers);
        }
        return;
    }
    if (port == 0xE1) {
        object_bank = value & 1;
        return;
    }
    if (port == 0x40) {
        eeprom.write((value & 0x20) != 0, (value & 0x40) != 0, (value & 0x10) != 0);
    }
}

fn read8(address: u32) u32 {
    const a = address & 0xFFFFFF;
    if (a < rom.program_length) {
        return program_byte(&rom.program, a);
    }
    if ((a & 0xFF8000) == 0x800000) {
        return read_port(a);
    }
    if (a >= 0x618000 and a < 0x61A000) {
        if ((a & 1) == 0) {
            return 0xFF;
        }
        sync_sound();
        return sound.shared_ram[(a & 0x1FFF) >> 1];
    }
    if (a >= 0x660000 and a < 0x664000) {
        return extra_ram[a & 0x3FFF];
    }
    if (a >= 0x708000 and a < 0x710000) {
        return object_ram[object_bank * 0x8000 + (a & 0x1FFF)];
    }
    if (a >= 0x900000 and a < 0x930000) {
        return video_ram[a - 0x900000];
    }
    if (a >= 0xFF0000) {
        return work_ram[a & 0xFFFF];
    }
    return 0;
}

fn read16(address: u32) u32 {
    const a = address & 0xFFFFFE;
    if (a < rom.program_length) {
        return program_word(&rom.program, a);
    }
    return (read8(a) << 8) | read8(a + 1);
}

fn fetch16(address: u32) u32 {
    const a = address & 0xFFFFFE;
    if (a < rom.code_length) {
        return program_word(&rom.code, a);
    }
    return read16(a);
}

fn write8(address: u32, value: u32) void {
    const a = address & 0xFFFFFF;
    const byte: u8 = @intCast(value & 0xFF);
    if ((a & 0xFF8000) == 0x800000) {
        write_port(a, value);
        return;
    }
    if ((a & 0xFFFFF0) == 0x400000) {
        four_registers[a & 0xF] = byte;
        return;
    }
    if (a >= 0x618000 and a < 0x61A000) {
        if ((a & 1) != 0) {
            sync_sound();
            sound.shared_ram[(a & 0x1FFF) >> 1] = byte;
        }
        return;
    }
    if (a >= 0x660000 and a < 0x664000) {
        extra_ram[a & 0x3FFF] = byte;
        return;
    }
    if (a >= 0x708000 and a < 0x710000) {
        object_ram[object_bank * 0x8000 + (a & 0x1FFF)] = byte;
        return;
    }
    if (a >= 0x900000 and a < 0x930000) {
        video_ram[a - 0x900000] = byte;
        return;
    }
    if (a >= 0xFF0000) {
        work_ram[a & 0xFFFF] = byte;
    }
}

fn write16(address: u32, value: u32) void {
    const a = address & 0xFFFFFE;
    if (a == 0x804040 and (value & 8) == 0) {
        sound.reset_cpu();
    }
    write8(a, value >> 8);
    write8(a + 1, value & 0xFF);
}

fn acknowledge(level: u32) u32 {
    _ = level;
    m68000.set_irq(&cpu, 0);
    return m68000.AUTOVECTOR;
}

fn bus_reset() void {
    sound.reset_cpu();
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
    @memset(&work_ram, 0);
    @memset(&video_ram, 0);
    @memset(&registers, 0);
    @memset(&extra_ram, 0);
    @memset(&object_ram, 0);
    @memset(&four_registers, 0);
    @memset(&inputs, 0);
    object_bank = 0;
    total_cycles = 0;
    base_cycles = 0;
    slice_budget = 0;
    frame_index = 0;
    frame_start = 0;
    raster_counter = .{ 0, 0, 0 };
    raster_reload = .{ 0x1FF, 0x1FF, 0 };
    raster_line_cycles = 0;
    eeprom.reset();
    video.vram = &video_ram;
    video.reset();
    sound.reset();
    m68000.reset(&cpu);
}

fn run_until(target: u64) void {
    if (target > total_cycles) {
        slice_budget = @intCast(target - total_cycles);
        base_cycles = total_cycles;
        const ran = m68000.run(&cpu, slice_budget);
        total_cycles = total_cycles + @as(u64, @intCast(ran));
    }
}

fn copy_registers(slice: usize) void {
    video.save_registers[slice] = registers;
}

pub fn run_frame() void {
    frame_start = frame_index * @as(u64, @intCast(CYCLES_PER_FRAME));
    var splits: usize = 0;
    video.raster_line = @splat(0);
    for (0..@intCast(SCANLINES)) |frame_line| {
        const frame_line_value: i32 = @intCast(frame_line);
        const line = @mod(frame_line_value + FIRST_LINE + 224, SCANLINES);
        const line_end = frame_start + @as(u64, @intCast(line_cycles(frame_line_value + 1)));
        raster_line_cycles = frame_start + @as(u64, @intCast(line_cycles(frame_line_value)));

        var raster_irq = false;
        for (0..2) |counter| {
            if (line == 0) {
                raster_counter[counter] = raster_reload[counter];
            } else {
                raster_counter[counter] = (raster_counter[counter] -% 1) & 0x1FF;
            }
            if (raster_counter[counter] == 0) {
                raster_irq = true;
            }
        }
        raster_counter[2] = raster_reload[2];

        if (line == FIRST_LINE + 224) {
            if (raster_irq and raster_counter[2] == 0) {
                m68000.set_irq(&cpu, 6);
                raster_irq = false;
            } else {
                m68000.set_irq(&cpu, 2);
            }
            video.save_four[1] = four_registers;
        }
        if (line == FIRST_LINE) {
            video.save_four[0] = video.save_four[1];
        }
        if (raster_irq) {
            const offset: u64 = @intCast(@divTrunc(@as(i64, raster_counter[2]) * 2 * line_cycles(1), 512));
            const irq_cycles = raster_line_cycles + offset;
            if (irq_cycles > total_cycles) {
                run_until(irq_cycles);
            }
            m68000.set_irq(&cpu, 4);
            const start = line - FIRST_LINE;
            if (start > 0 and start < 224 and splits < video.MAX_RASTER - 1) {
                copy_registers(splits);
                splits = splits + 1;
                video.raster_line[splits] = start;
            }
        }
        run_until(line_end);
        m68000.set_irq(&cpu, 0);
        sound.run_to(total_cycles * sound.CYCLES_PER_FRAME / @as(u64, @intCast(CYCLES_PER_FRAME)));
    }
    copy_registers(splits);
    frame_index = frame_index + 1;
    sound.end_frame(frame_index * sound.CYCLES_PER_FRAME);
    video.capture_sprites(&object_ram, (object_bank ^ 1) << 15, -@as(i32, video.save_four[0][9]), -@as(i32, video.save_four[0][11]));
    video.draw();
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &cpu,
        &work_ram,
        &video_ram,
        &registers,
        &extra_ram,
        &object_ram,
        &four_registers,
        &object_bank,
        &inputs,
        &total_cycles,
        &base_cycles,
        &slice_budget,
        &frame_index,
        &frame_start,
        &raster_counter,
        &raster_reload,
        &raster_line_cycles,
    });
}
