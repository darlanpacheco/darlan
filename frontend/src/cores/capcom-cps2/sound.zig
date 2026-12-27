const cpu_module = @import("cpu.zig");
const rom = @import("rom.zig");
const qsound = @import("qsound.zig");

const z80 = cpu_module.z80;

pub const CLOCK: u64 = 8000000;
pub const CYCLES_PER_FRAME: u64 = 134160;

pub var cpu: z80.Cpu = undefined;
pub var shared_ram: [0x1000]u8 = undefined;
var work_ram: [0x1000]u8 = undefined;
var bank: u32 = 0;
var command: [2]u32 = .{ 0, 0 };
var irq_count: u64 = 1;

fn irq_time(count: u64) u64 {
    return count * 2000000 / 63;
}

fn chip_target() u64 {
    return @as(u64, @intCast(cpu.total)) * 5 / 1664;
}

fn read(address: u32) u32 {
    const a = address & 0xFFFF;
    if (a < 0x8000) {
        if (a < rom.z80_length) {
            return rom.z80[a];
        }
        return 0;
    }
    if (a < 0xC000) {
        var offset = (bank << 14) + 0x8000;
        if (offset + 0x4000 > rom.z80_length) {
            offset = 0;
        }
        if (offset + (a - 0x8000) < rom.z80_length) {
            return rom.z80[offset + (a - 0x8000)];
        }
        return 0;
    }
    if (a < 0xD000) {
        return shared_ram[a - 0xC000];
    }
    if (a == 0xD007) {
        qsound.update(chip_target());
        return qsound.ready_flag;
    }
    if (a >= 0xF000) {
        return work_ram[a - 0xF000];
    }
    return 0;
}

fn write(address: u32, value: u32) void {
    const a = address & 0xFFFF;
    const byte: u8 = @intCast(value & 0xFF);
    if (a >= 0xC000 and a < 0xD000) {
        shared_ram[a - 0xC000] = byte;
        return;
    }
    if (a >= 0xF000) {
        work_ram[a - 0xF000] = byte;
        return;
    }
    switch (a) {
        0xD000 => command[0] = value & 0xFF,
        0xD001 => command[1] = value & 0xFF,
        0xD002 => {
            qsound.update(chip_target());
            qsound.write_register(value & 0xFF, (command[0] << 8) | command[1]);
            qsound.ready_flag = 0;
        },
        0xD003 => bank = value & 0x0F,
        else => {},
    }
}

fn read_port(address: u32) u32 {
    _ = address;
    return 0;
}

fn write_port(address: u32, value: u32) void {
    _ = address;
    _ = value;
}

fn acknowledge() u32 {
    z80.set_irq(&cpu, false);
    return 0xFF;
}

pub fn reset() void {
    cpu = z80.init(.{
        .read = read,
        .write = write,
        .fetch = read,
        .read_port = read_port,
        .write_port = write_port,
        .acknowledge = acknowledge,
    });
    z80.reset(&cpu);
    @memset(&shared_ram, 0);
    @memset(&work_ram, 0);
    bank = 0;
    command = .{ 0, 0 };
    irq_count = 1;
    qsound.reset();
}

pub fn reset_cpu() void {
    z80.reset(&cpu);
    bank = 0;
    command = .{ 0, 0 };
}

pub fn run_to(target: u64) void {
    for (0..1024) |_| {
        const now: u64 = @intCast(cpu.total);
        if (now >= target) {
            break;
        }
        var stop = target;
        if (irq_time(irq_count) < stop) {
            stop = irq_time(irq_count);
        }
        if (stop > now) {
            _ = z80.run(&cpu, @intCast(stop - now));
        }
        if (@as(u64, @intCast(cpu.total)) >= irq_time(irq_count)) {
            z80.set_irq(&cpu, true);
            irq_count = irq_count + 1;
        }
    }
}

pub fn end_frame(target: u64) void {
    run_to(target);
    qsound.update(chip_target());
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &cpu,
        &shared_ram,
        &work_ram,
        &bank,
        &command,
        &irq_count,
    });
}
