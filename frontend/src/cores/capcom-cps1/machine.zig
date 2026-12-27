const cpu_module = @import("cpu.zig");
const rom = @import("rom.zig");
const boards = @import("boards.zig");
const eeprom = @import("eeprom.zig");
const sound = @import("sound.zig");
const qsound_board = @import("qsound_board.zig");
const video = @import("video.zig");

const m68000 = cpu_module.m68000;

pub const PORTS: usize = 0x200;

var cpu: m68000.Cpu = undefined;
var work_ram: [0x10000]u8 = @splat(0);
var video_ram: [0x30000]u8 = @splat(0);
var registers: [0x100]u8 = @splat(0);
pub var inputs: [PORTS]u8 = @splat(0);
pub var dials: [2]u32 = .{ 0, 0 };
pub var extra_inputs: [4]u8 = @splat(0);

var total_cycles: u64 = 0;
var base_cycles: u64 = 0;
var slice_budget: i32 = 0;
var cycles_per_frame: u64 = 1;
var frame_index: u64 = 0;
var factors: [2]u32 = .{ 0, 0 };

fn uses_qsound() bool {
    return rom.qsound_length != 0;
}

fn now_cycles() u64 {
    return base_cycles + @as(u64, @intCast(slice_budget - cpu.cycles));
}

fn sync_sound() void {
    if (uses_qsound()) {
        qsound_board.run_to(now_cycles() * qsound_board.CYCLES_PER_FRAME / cycles_per_frame);
    } else {
        sound.run_to(now_cycles() * sound.CYCLES_PER_FRAME / cycles_per_frame);
    }
}

fn program_word(address: u32) u32 {
    return (@as(u32, rom.program[address + 1]) << 8) | rom.program[address];
}

fn read_port(address: u32) u32 {
    const port = address & 0x1FF;
    const board = &video.board;
    if (port == 0x100 + board.id) {
        return board.id_high;
    }
    if (port == 0x100 + board.id + 1) {
        return board.id_low;
    }
    if (rom.set.gfx >= 1 and rom.set.gfx <= 4) {
        switch (port) {
            0x053 => return dials[0] & 0xFF,
            0x055 => return (dials[0] >> 8) & 0x0F,
            0x05B => return dials[1] & 0xFF,
            0x05D => return (dials[1] >> 8) & 0x0F,
            else => {},
        }
    }
    if (rom.set.gfx == 5 and port == 0x17B) {
        return eeprom.read();
    }
    return switch (port) {
        0x000, 0x001, 0x006, 0x007, 0x008, 0x010, 0x011, 0x012, 0x018, 0x019, 0x01A, 0x01B, 0x01C, 0x01E, 0x029, 0x176, 0x177, 0x179 => ~inputs[port],
        else => 0xFF,
    };
}

fn write_port(address: u32, value: u32) void {
    const port = address & 0x1FF;
    const byte: u8 = @intCast(value & 0xFF);
    if (!uses_qsound()) {
        if (port == 0x181) {
            sync_sound();
            sound.latch = byte;
            return;
        }
        if (port == 0x189) {
            sync_sound();
            sound.fade = byte;
            return;
        }
    }
    if (port == 0x041) {
        dials[0] = 0;
    }
    if (port == 0x049) {
        dials[1] = 0;
    }
    if (port >= 0x100) {
        if (rom.set.gfx == 5 and port == 0x17B) {
            eeprom.write((value & 0x40) != 0, (value & 0x80) != 0, (value & 0x01) != 0);
            return;
        }
        registers[port & 0xFF] = byte;
        if (port == 0x10B) {
            video.update_palette();
        }
    }
}

fn read8(address: u32) u32 {
    const a = address & 0xFFFFFF;
    if (a < rom.program_length) {
        return rom.program[a ^ 1];
    }
    if (a >= 0xFF0000) {
        return work_ram[a & 0xFFFF];
    }
    if (a >= 0x900000 and a < 0x930000) {
        return video_ram[a - 0x900000];
    }
    if ((a & 0xFF8000) == 0x800000) {
        return read_port(a);
    }
    if (a < 0xF00000) {
        return 0;
    }
    if (!uses_qsound()) {
        return 0;
    }
    if (a < 0xF10000) {
        if ((a & 1) == 0) {
            return 0xFF;
        }
        return rom.z80_encrypted[(a & 0xFFFF) >> 1];
    }
    if (a == 0xF1C007) {
        return eeprom.read();
    }
    if (a >= 0xF1C000 and a <= 0xF1C006) {
        if ((a & 0xF) < extra_inputs.len) {
            return ~@as(u32, extra_inputs[a & 0xF]) & 0xFF;
        }
        return 0xFF;
    }
    if ((a >= 0xF18000 and a < 0xF1A000) or (a >= 0xF1E000 and a < 0xF20000)) {
        if ((a & 1) == 0) {
            return 0xFF;
        }
        sync_sound();
        if (a >= 0xF1E000) {
            return qsound_board.work_ram[(a & 0x1FFF) >> 1];
        }
        return qsound_board.shared_ram[(a & 0x1FFF) >> 1];
    }
    return 0;
}

fn read16(address: u32) u32 {
    const a = address & 0xFFFFFE;
    if (a < rom.program_length) {
        return program_word(a);
    }
    const protect = &video.board.protect;
    if (protect[0] != 0 and (a & 0xFF8000) == 0x800000) {
        const product = factors[0] *% factors[1];
        if ((a & 0xFF8FFF) == 0x800100 + protect[3]) {
            return product >> 16;
        }
        if ((a & 0xFF8FFF) == 0x800100 + protect[2]) {
            return product & 0xFFFF;
        }
    }
    return (read8(a) << 8) | read8(a + 1);
}

fn write8(address: u32, value: u32) void {
    const a = address & 0xFFFFFF;
    const byte: u8 = @intCast(value & 0xFF);
    if (a >= 0xFF0000) {
        work_ram[a & 0xFFFF] = byte;
        return;
    }
    if (a >= 0x900000 and a < 0x930000) {
        video_ram[a - 0x900000] = byte;
        return;
    }
    if ((a & 0xFF8000) == 0x800000) {
        write_port(a, value);
        return;
    }
    if (a < 0xF00000 or !uses_qsound()) {
        return;
    }
    if (a == 0xF1C007) {
        eeprom.write((value & 0x40) != 0, (value & 0x80) != 0, (value & 0x01) != 0);
        return;
    }
    if ((a & 1) == 0) {
        return;
    }
    if (a >= 0xF18000 and a < 0xF1A000) {
        sync_sound();
        qsound_board.shared_ram[(a & 0x1FFF) >> 1] = byte;
        return;
    }
    if (a >= 0xF1E000 and a < 0xF20000) {
        sync_sound();
        qsound_board.work_ram[(a & 0x1FFF) >> 1] = byte;
    }
}

fn write16(address: u32, value: u32) void {
    const a = address & 0xFFFFFE;
    const protect = &video.board.protect;
    if (protect[0] != 0 and (a & 0xFF8000) == 0x800000) {
        if ((a & 0xFF8FFF) == 0x800100 + protect[0]) {
            factors[0] = value & 0xFFFF;
        }
        if ((a & 0xFF8FFF) == 0x800100 + protect[1]) {
            factors[1] = value & 0xFFFF;
        }
    }
    write8(a, value >> 8);
    write8(a + 1, value & 0xFF);
}

fn acknowledge(level: u32) u32 {
    _ = level;
    m68000.set_irq(&cpu, 0);
    return m68000.AUTOVECTOR;
}

fn bus_reset() void {}

pub fn reset() void {
    cpu = m68000.init(.{
        .read8 = read8,
        .read16 = read16,
        .fetch16 = read16,
        .write8 = write8,
        .write16 = write16,
        .acknowledge = acknowledge,
        .reset = bus_reset,
    });
    @memset(&work_ram, 0);
    @memset(&video_ram, 0);
    @memset(&registers, 0);
    @memset(&inputs, 0);
    dials = .{ 0, 0 };
    factors = .{ 0, 0 };
    total_cycles = 0;
    base_cycles = 0;
    slice_budget = 0;
    frame_index = 0;
    cycles_per_frame = @as(u64, rom.set.clock) * 100 / 5963;
    eeprom.reset(rom.set.gfx == 5);
    video.vram = &video_ram;
    video.registers = &registers;
    video.board = boards.boards[rom.set.board];
    video.reset();
    if (uses_qsound()) {
        qsound_board.reset();
    } else {
        sound.reset();
    }
    m68000.reset(&cpu);
}

pub fn run_frame() void {
    frame_index = frame_index + 1;
    const target = frame_index * cycles_per_frame;
    m68000.set_irq(&cpu, 2);
    if (target > total_cycles) {
        slice_budget = @intCast(target - total_cycles);
        base_cycles = total_cycles;
        const ran = m68000.run(&cpu, slice_budget);
        total_cycles = total_cycles + @as(u64, @intCast(ran));
    }
    video.capture_sprites();
    video.draw();
    if (uses_qsound()) {
        qsound_board.end_frame(frame_index * qsound_board.CYCLES_PER_FRAME);
    } else {
        sound.run_to(frame_index * sound.CYCLES_PER_FRAME);
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &cpu,
        &work_ram,
        &video_ram,
        &registers,
        &inputs,
        &dials,
        &extra_inputs,
        &total_cycles,
        &base_cycles,
        &slice_budget,
        &cycles_per_frame,
        &frame_index,
        &factors,
    });
}
