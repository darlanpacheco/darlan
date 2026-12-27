const rom = @import("rom.zig");

pub const RATE: u32 = 37287;
const VOICES: usize = 16;

var voice_regs: [VOICES][16]u32 = @splat(@splat(0));
var voice_pos: [VOICES]u32 = @splat(0);
var voice_frac: [VOICES]u32 = @splat(0);
var key: u32 = 0;
var remainder: u64 = 0;

pub var buffer: [1024 * 2]i16 = @splat(0);
pub var frames: usize = 0;

pub fn reset() void {
    voice_regs = @splat(@splat(0));
    voice_pos = @splat(0);
    voice_frac = @splat(0);
    key = 0;
    remainder = 0;
    frames = 0;
}

pub fn read16(address: u32) u32 {
    const a = address & 0x3FF;
    if (a < 0x200) {
        return voice_regs[a >> 5][(a >> 1) & 0xF];
    }
    if (a == 0x200) {
        return key;
    }
    return 0;
}

pub fn write16(address: u32, value: u32) void {
    const a = address & 0x3FF;
    if (a < 0x200) {
        voice_regs[a >> 5][(a >> 1) & 0xF] = value & 0xFFFF;
    } else if (a == 0x200) {
        const new_key = value & 0xFFFF;
        for (0..VOICES) |voice| {
            const bit = @as(u32, 1) << @intCast(voice);
            if ((new_key & bit) != 0 and (key & bit) == 0) {
                voice_frac[voice] = 0;
                voice_pos[voice] = 0;
            }
        }
        key = new_key;
    }
}

fn signed16(value: u32) i32 {
    const half: u16 = @truncate(value);
    return @as(i16, @bitCast(half));
}

fn clip(value: i32) i32 {
    if (value > 32767) {
        return 32767;
    }
    if (value < -32768) {
        return -32768;
    }
    return value;
}

pub fn generate(count: usize) void {
    frames = count;
    @memset(buffer[0 .. count * 2], 0);
    for (0..VOICES) |voice| {
        if ((key & (@as(u32, 1) << @intCast(voice))) == 0) {
            continue;
        }
        const regs = &voice_regs[voice];
        const start = ((regs[3] << 16) | regs[2]) -% 0x400000;
        const end = ((regs[11] << 16) | regs[10]) -% 0x400000;
        const loop = ((regs[9] << 16) | regs[7]) -% 0x400000;
        const step = regs[6];
        const volume_left = signed16(regs[15]);
        const volume_right = signed16(regs[14]);
        var pos = voice_pos[voice];
        var frac = voice_frac[voice];
        for (0..count) |sample_index| {
            pos = pos +% (frac >> 12);
            frac = frac & 0xFFF;
            if (start +% pos >= end) {
                if (regs[5] != 0) {
                    pos = loop -% start;
                } else {
                    break;
                }
            }
            const address = (start +% pos) ^ 1;
            var sample: i32 = 0;
            if (address < rom.USER_SIZE) {
                const byte: u8 = rom.user[address];
                sample = @as(i8, @bitCast(byte));
            }
            frac = frac +% step;
            const left = (sample * volume_left) >> 8;
            const right = (sample * volume_right) >> 8;
            const left_sum = clip(left + @as(i32, buffer[sample_index * 2 + 1]));
            const right_sum = clip(right + @as(i32, buffer[sample_index * 2]));
            buffer[sample_index * 2] = @intCast(right_sum);
            buffer[sample_index * 2 + 1] = @intCast(left_sum);
        }
        voice_pos[voice] = pos;
        voice_frac[voice] = frac;
    }
}

pub fn samples_for_frame(frame_cycles: u32, cpu_clock: u32) usize {
    remainder = remainder + @as(u64, RATE) * frame_cycles;
    const count: usize = @intCast(remainder / cpu_clock);
    remainder = remainder - @as(u64, count) * cpu_clock;
    return count;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &voice_regs,
        &voice_pos,
        &voice_frac,
        &key,
        &remainder,
        &buffer,
        &frames,
    });
}
