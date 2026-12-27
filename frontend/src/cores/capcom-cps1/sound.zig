const cpu_module = @import("cpu.zig");
const rom = @import("rom.zig");
const ym2151 = @import("ym2151.zig");
const oki = @import("oki.zig");

const z80 = cpu_module.z80;

pub const CLOCK: u64 = 4000000;
const YM_CLOCK: u64 = 3579540;
pub const SAMPLE_RATE: u32 = YM_CLOCK / 64;
pub const CYCLES_PER_FRAME: u64 = CLOCK * 100 / 5963;

var cpu: z80.Cpu = undefined;
var work_ram: [0x800]u8 = @splat(0);
var bank: u32 = 0;
var register: u32 = 0;
var samples_done: u64 = 0;

pub var latch: u8 = 0;
pub var fade: u8 = 0;

var buffer: [4096 * 2]i16 = @splat(0);
var count: usize = 0;

fn read(address: u32) u32 {
    const a = address & 0xFFFF;
    if (a < 0x8000) {
        return rom.z80[a];
    }
    if (a < 0xC000) {
        var offset = (bank << 14) + 0x8000;
        if (offset + 0x4000 > rom.z80_length) {
            offset = 0;
        }
        return rom.z80[offset + (a - 0x8000)];
    }
    if (a >= 0xD000 and a < 0xD800) {
        return work_ram[a - 0xD000];
    }
    return switch (a) {
        0xF001 => ym2151.status,
        0xF002 => oki.status(),
        0xF008 => latch,
        0xF00A => fade,
        else => 0,
    };
}

fn write(address: u32, value: u32) void {
    const a = address & 0xFFFF;
    const byte = value & 0xFF;
    if (a >= 0xD000 and a < 0xD800) {
        work_ram[a - 0xD000] = @intCast(byte);
        return;
    }
    switch (a) {
        0xF000 => register = byte,
        0xF001 => {
            ym2151.write(register, byte);
            z80.set_irq(&cpu, ym2151.irq);
        },
        0xF002 => oki.write(byte),
        0xF004 => bank = byte & 0x0F,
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
    @memset(&work_ram, 0);
    bank = 0;
    register = 0;
    samples_done = 0;
    latch = 0;
    fade = 0;
    count = 0;
    ym2151.reset();
    var oki_rate: u32 = 7576;
    if (rom.set.gfx >= 1 and rom.set.gfx <= 4) {
        oki_rate = 6061;
    }
    oki.reset(oki_rate, SAMPLE_RATE);
}

fn mix() void {
    var left: i32 = 0;
    var right: i32 = 0;
    ym2151.sample(&left, &right);
    z80.set_irq(&cpu, ym2151.irq);
    const voice = @divTrunc(oki.render() * 30, 100);
    left = @divTrunc(left * 35, 100) + voice;
    right = @divTrunc(right * 35, 100) + voice;
    if (count + 2 <= buffer.len) {
        buffer[count] = @intCast(@max(-32768, @min(32767, left)));
        buffer[count + 1] = @intCast(@max(-32768, @min(32767, right)));
        count = count + 2;
    }
}

pub fn run_to(target: u64) void {
    for (0..8192) |_| {
        const sample_time = (samples_done + 1) * CLOCK * 64 / YM_CLOCK;
        var stop = target;
        if (sample_time < stop) {
            stop = sample_time;
        }
        const now: u64 = @intCast(cpu.total);
        if (stop > now) {
            _ = z80.run(&cpu, @intCast(stop - now));
        }
        if (@as(u64, @intCast(cpu.total)) >= sample_time) {
            mix();
            samples_done = samples_done + 1;
        } else if (stop == target) {
            break;
        }
    }
}

pub fn take_samples() []const i16 {
    const length = count;
    count = 0;
    return buffer[0..length];
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &cpu,
        &work_ram,
        &bank,
        &register,
        &samples_done,
        &latch,
        &fade,
        &buffer,
        &count,
    });
}
