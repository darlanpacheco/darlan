const std = @import("std");
const arm7 = @import("cpu.zig").arm7;
const gba = @import("gba.zig");
const memory = @import("memory.zig");
const io = @import("io.zig");
const video = @import("video.zig");
const audio = @import("audio.zig");

const SWI_SOFT_RESET: u32 = 0x00;
const SWI_REGISTER_RAM_RESET: u32 = 0x01;
const SWI_HALT: u32 = 0x02;
const SWI_STOP: u32 = 0x03;
const SWI_INTR_WAIT: u32 = 0x04;
const SWI_VBLANK_INTR_WAIT: u32 = 0x05;
const SWI_DIV: u32 = 0x06;
const SWI_DIV_ARM: u32 = 0x07;
const SWI_SQRT: u32 = 0x08;
const SWI_ARCTAN: u32 = 0x09;
const SWI_ARCTAN2: u32 = 0x0A;
const SWI_CPU_SET: u32 = 0x0B;
const SWI_CPU_FAST_SET: u32 = 0x0C;
const SWI_GET_BIOS_CHECKSUM: u32 = 0x0D;
const SWI_BG_AFFINE_SET: u32 = 0x0E;
const SWI_OBJ_AFFINE_SET: u32 = 0x0F;
const SWI_BIT_UNPACK: u32 = 0x10;
const SWI_LZ77_UNCOMP_WRAM: u32 = 0x11;
const SWI_LZ77_UNCOMP_VRAM: u32 = 0x12;
const SWI_HUFFMAN_UNCOMP: u32 = 0x13;
const SWI_RL_UNCOMP_WRAM: u32 = 0x14;
const SWI_RL_UNCOMP_VRAM: u32 = 0x15;
const SWI_DIFF_8BIT_UNFILTER_WRAM: u32 = 0x16;
const SWI_DIFF_8BIT_UNFILTER_VRAM: u32 = 0x17;
const SWI_DIFF_16BIT_UNFILTER: u32 = 0x18;
const SWI_SOUND_BIAS: u32 = 0x19;
const SWI_MIDI_KEY_2_FREQ: u32 = 0x1F;
const SWI_SOUND_DRIVER_GET_JUMP_LIST: u32 = 0x2A;
const SWI_BUG_JUMP_TO_EWRAM: u32 = 0xD4;
const SWI_STALL_COUNTER: u32 = 0xF0;
const SWI_AGB_PRINT_FLUSH: u32 = 0xFA;

const BIOS_CHECKSUM: u32 = 0xBAAE187F;
const BIOS_PREFETCH: u32 = 0xE3A02004;
const BASE_IO: u32 = 0x04000000;
const BASE_OFFSET: u5 = 24;
const loop_maximum = std.math.maxInt(usize);

fn cpu() *arm7.Cpu {
    return &gba.cpu;
}

fn load32(address: u32) u32 {
    return memory.load32_counted(cpu(), address, null);
}

fn load16(address: u32) u32 {
    return memory.load16_counted(cpu(), address, null);
}

fn load8(address: u32) u32 {
    return memory.load8_counted(cpu(), address, null);
}

fn store32(address: u32, value: u32) void {
    memory.store32_counted(cpu(), address, value, null);
}

fn store16(address: u32, value: u32) void {
    memory.store16_counted(cpu(), address, value & 0xFFFF, null);
}

fn store8(address: u32, value: u32) void {
    memory.store8_counted(cpu(), address, value & 0xFF, null);
}

fn as_signed(value: u32) i32 {
    return @bitCast(value);
}

fn as_unsigned(value: i32) u32 {
    return @bitCast(value);
}

fn float_to_int(value: f32) i32 {
    if (std.math.isNan(value) or value >= 2147483648.0 or value < -2147483648.0) {
        return std.math.minInt(i32);
    }

    return @intFromFloat(@trunc(value));
}

fn float_to_bits(value: f32) u32 {
    return as_unsigned(float_to_int(value));
}

fn divide_truncate(numerator: i32, denominator: i32) i32 {
    if (denominator == -1 and numerator == std.math.minInt(i32)) {
        return std.math.minInt(i32);
    }

    return @divTrunc(numerator, denominator);
}

pub fn software_interrupt_32(target: *arm7.Cpu, immediate: u32) void {
    software_interrupt_16(target, immediate >> 16);
}

pub fn software_interrupt_16(target: *arm7.Cpu, immediate: u32) void {
    if (immediate == SWI_STALL_COUNTER) {
        target.registers[11] = gba.bios_stall;
        return;
    }
    if (immediate == SWI_AGB_PRINT_FLUSH) {
        return;
    }

    var use_stall = false;
    const r0 = target.registers[0];
    const r1 = target.registers[1];

    switch (immediate) {
        SWI_SOFT_RESET => arm7.raise_software_interrupt(target),
        SWI_REGISTER_RAM_RESET => register_ram_reset(),
        SWI_HALT, SWI_VBLANK_INTR_WAIT, SWI_INTR_WAIT, SWI_SOUND_DRIVER_GET_JUMP_LIST => {
            arm7.raise_software_interrupt(target);
            return;
        },
        SWI_STOP => gba.stop(),
        SWI_DIV => {
            use_stall = true;
            divide(as_signed(r0), as_signed(r1));
        },
        SWI_DIV_ARM => {
            use_stall = true;
            divide(as_signed(r1), as_signed(r0));
        },
        SWI_SQRT => {
            use_stall = true;
            target.registers[0] = square_root(r0, &gba.bios_stall);
        },
        SWI_ARCTAN => {
            use_stall = true;
            const result = arc_tangent(as_signed(r0), &gba.bios_stall);
            target.registers[1] = as_unsigned(result.r1);
            target.registers[3] = as_unsigned(result.r3);
            target.registers[0] = as_unsigned(@as(i32, @as(i16, @truncate(result.value))));
        },
        SWI_ARCTAN2 => {
            use_stall = true;
            const result = arc_tangent_2(as_signed(r0), as_signed(r1), &gba.bios_stall);
            if (result.has_r1) {
                target.registers[1] = as_unsigned(result.r1);
            }
            target.registers[0] = @as(u16, @truncate(as_unsigned(result.value)));
            target.registers[3] = 0x170;
        },
        SWI_CPU_SET, SWI_CPU_FAST_SET => {
            if (r0 >> BASE_OFFSET >= memory.REGION_EWRAM) {
                arm7.raise_software_interrupt(target);
                return;
            }
        },
        SWI_GET_BIOS_CHECKSUM => {
            target.registers[0] = BIOS_CHECKSUM;
            target.registers[1] = 1;
            target.registers[3] = memory.SIZE_BIOS;
        },
        SWI_BG_AFFINE_SET => background_affine_set(),
        SWI_OBJ_AFFINE_SET => object_affine_set(),
        SWI_BIT_UNPACK => {
            if (r0 >= memory.BASE_EWRAM) {
                unpack_bits();
            }
        },
        SWI_LZ77_UNCOMP_WRAM, SWI_LZ77_UNCOMP_VRAM => {
            if (r0 & 0x0E000000 != 0) {
                use_stall = true;
                var width: u32 = 2;
                if (immediate == SWI_LZ77_UNCOMP_WRAM) {
                    width = 1;
                }
                uncompress_lz77(width);
            }
        },
        SWI_HUFFMAN_UNCOMP => {
            if (r0 & 0x0E000000 != 0) {
                uncompress_huffman();
            }
        },
        SWI_RL_UNCOMP_WRAM, SWI_RL_UNCOMP_VRAM => {
            if (r0 & 0x0E000000 != 0) {
                var width: u32 = 2;
                if (immediate == SWI_RL_UNCOMP_WRAM) {
                    width = 1;
                }
                uncompress_run_length(width);
            }
        },
        SWI_DIFF_8BIT_UNFILTER_WRAM, SWI_DIFF_8BIT_UNFILTER_VRAM, SWI_DIFF_16BIT_UNFILTER => {
            if (r0 & 0x0E000000 != 0) {
                var input_width: u32 = 1;
                if (immediate == SWI_DIFF_16BIT_UNFILTER) {
                    input_width = 2;
                }
                var output_width: u32 = 2;
                if (immediate == SWI_DIFF_8BIT_UNFILTER_WRAM) {
                    output_width = 1;
                }
                unfilter(input_width, output_width);
            }
        },
        SWI_SOUND_BIAS => {},
        SWI_MIDI_KEY_2_FREQ => midi_key_to_frequency(),
        SWI_BUG_JUMP_TO_EWRAM => {
            jump_to_ewram(target);
            return;
        },
        else => {},
    }

    if (use_stall) {
        if (gba.bios_stall >= 18) {
            gba.bios_stall = gba.bios_stall - 18;
            target.cycles = target.cycles + @as(i32, @intCast(gba.bios_stall & 3));
            gba.bios_stall = gba.bios_stall & ~@as(u32, 3);
            arm7.raise_software_interrupt(target);
        } else {
            target.cycles = target.cycles + @as(i32, @intCast(gba.bios_stall));
            use_stall = false;
        }
    }

    if (!use_stall) {
        target.cycles = target.cycles + 45 + target.memory.active_nonsequential_16;

        if (target.execution_mode == .arm) {
            target.cycles = target.cycles + target.memory.active_nonsequential_32 + target.memory.active_sequential_32;
        } else {
            target.cycles = target.cycles + target.memory.active_nonsequential_16 + target.memory.active_sequential_16;
        }
    }

    memory.bios_prefetch = BIOS_PREFETCH;
}

fn push(target: *arm7.Cpu, list: u32) void {
    var ignored: i32 = 0;
    target.registers[arm7.REGISTER_SP] = memory.store_multiple(target, target.registers[arm7.REGISTER_SP], list, .decrement_before, &ignored);
}

fn jump_to_ewram(target: *arm7.Cpu) void {
    arm7.raise_software_interrupt(target);

    push(target, (1 << 11) | (1 << 12) | (1 << arm7.REGISTER_LR));

    target.registers[11] = target.spsr;
    push(target, 1 << 11);

    target.registers[11] = (target.registers[11] & 0x80) | arm7.MODE_SYSTEM;
    target.cpsr = target.registers[11];
    arm7.read_cpsr(target);

    push(target, (1 << 2) | (1 << arm7.REGISTER_LR));

    target.registers[arm7.REGISTER_LR] = 0xA4;
    target.registers[12] = 0x02002040;
    target.registers[arm7.REGISTER_PC] = 0x02002040;
    _ = arm7.write_pc_arm(target);
}

fn multiply_wait(value: i32) u32 {
    const r = as_unsigned(value);

    if (r & 0xFFFFFF00 == 0xFFFFFF00 or r & 0xFFFFFF00 == 0) {
        return 1;
    }
    if (r & 0xFFFF0000 == 0xFFFF0000 or r & 0xFFFF0000 == 0) {
        return 2;
    }
    if (r & 0xFF000000 == 0xFF000000 or r & 0xFF000000 == 0) {
        return 3;
    }

    return 4;
}

fn register_ram_reset() void {
    const flags = cpu().registers[0];

    store16(BASE_IO | io.ADDRESS_DISPCNT, 0x0080);

    if (flags & 0x01 != 0) {
        @memset(&memory.wram, 0);
    }
    if (flags & 0x02 != 0) {
        @memset(memory.iwram[0 .. memory.SIZE_IWRAM - 0x200], 0);
    }
    if (flags & 0x1C != 0) {
        video.invalidate_picture();
    }
    if (flags & 0x04 != 0) {
        @memset(&video.palette, 0);
    }
    if (flags & 0x08 != 0) {
        @memset(&video.vram, 0);
    }
    if (flags & 0x10 != 0) {
        @memset(&video.oam, 0);
    }
    if (flags & 0x20 != 0) {
        store16(BASE_IO | io.ADDRESS_SIOCNT, 0);
        store16(BASE_IO | io.ADDRESS_RCNT, 0x8000);
        store16(BASE_IO | io.ADDRESS_SIOMLT_SEND, 0);
        store16(BASE_IO | io.ADDRESS_JOYCNT, 0);
        store32(BASE_IO | io.ADDRESS_JOY_RECV_LO, 0);
        store32(BASE_IO | io.ADDRESS_JOY_TRANS_LO, 0);
    }
    if (flags & 0x40 != 0) {
        const sound_registers = [_]u32{ 0x060, 0x062, 0x064, 0x068, 0x06C, 0x070, 0x072, 0x074, 0x078, 0x07C, 0x080, 0x082, 0x084 };
        for (sound_registers) |address| {
            store16(BASE_IO | address, 0);
        }
        store16(BASE_IO | io.ADDRESS_SOUNDBIAS, 0x200);
        audio.clear_wave_ram();
    }
    if (flags & 0x80 != 0) {
        reset_registers();
    }
    if (flags & 0x9C != 0) {
        video.reset_renderer();
    }
}

fn reset_registers() void {
    const zero_registers = [_]u32{
        0x004, 0x006, 0x008, 0x00A, 0x00C, 0x00E, 0x010, 0x012, 0x014, 0x016, 0x018, 0x01A, 0x01C, 0x01E,
    };
    for (zero_registers) |address| {
        store16(BASE_IO | address, 0);
    }

    store16(BASE_IO | 0x020, 0x100);
    store16(BASE_IO | 0x022, 0);
    store16(BASE_IO | 0x024, 0);
    store16(BASE_IO | 0x026, 0x100);
    store32(BASE_IO | 0x028, 0);
    store32(BASE_IO | 0x02C, 0);
    store16(BASE_IO | 0x030, 0x100);
    store16(BASE_IO | 0x032, 0);
    store16(BASE_IO | 0x034, 0);
    store16(BASE_IO | 0x036, 0x100);
    store32(BASE_IO | 0x038, 0);
    store32(BASE_IO | 0x03C, 0);

    const window_registers = [_]u32{ 0x040, 0x042, 0x044, 0x046, 0x048, 0x04A, 0x04C, 0x050, 0x052, 0x054 };
    for (window_registers) |address| {
        store16(BASE_IO | address, 0);
    }

    for (0..24) |index| {
        store16(BASE_IO | (0x0B0 + @as(u32, @intCast(index)) * 2), 0);
    }
    for (0..8) |index| {
        store16(BASE_IO | (0x100 + @as(u32, @intCast(index)) * 2), 0);
    }

    store16(BASE_IO | io.ADDRESS_IE, 0);
    store16(BASE_IO | io.ADDRESS_IF, 0xFFFF);
    store16(BASE_IO | io.ADDRESS_WAITCNT, 0);
    store16(BASE_IO | io.ADDRESS_IME, 0);
}

fn background_affine_set() void {
    const target = cpu();
    var offset = target.registers[0];
    var destination = target.registers[1];
    const count = target.registers[2];

    for (0..count) |_| {
        const origin_x = @as(f32, @floatFromInt(as_signed(load32(offset)))) / 256.0;
        const origin_y = @as(f32, @floatFromInt(as_signed(load32(offset +% 4)))) / 256.0;
        const center_x: f32 = @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(load16(offset +% 8))))));
        const center_y: f32 = @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(load16(offset +% 10))))));
        const scale_x = @as(f32, @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(load16(offset +% 12))))))) / 256.0;
        const scale_y = @as(f32, @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(load16(offset +% 14))))))) / 256.0;
        const theta = @as(f32, @floatFromInt(load16(offset +% 16) >> 8)) / 128.0 * std.math.pi;
        offset = offset +% 20;

        const a = @cos(theta) * scale_x;
        const b = @sin(theta) * -scale_x;
        const c = @sin(theta) * scale_y;
        const d = @cos(theta) * scale_y;

        const rotation_x = origin_x - (a * center_x + b * center_y);
        const rotation_y = origin_y - (c * center_x + d * center_y);

        store16(destination, float_to_bits(a * 256));
        store16(destination +% 2, float_to_bits(b * 256));
        store16(destination +% 4, float_to_bits(c * 256));
        store16(destination +% 6, float_to_bits(d * 256));
        store32(destination +% 8, float_to_bits(rotation_x * 256));
        store32(destination +% 12, float_to_bits(rotation_y * 256));
        destination = destination +% 16;
    }
}

fn object_affine_set() void {
    const target = cpu();
    var offset = target.registers[0];
    var destination = target.registers[1];
    const count = target.registers[2];
    const difference = target.registers[3];

    for (0..count) |_| {
        const scale_x = @as(f32, @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(load16(offset))))))) / 256.0;
        const scale_y = @as(f32, @floatFromInt(@as(i16, @bitCast(@as(u16, @truncate(load16(offset +% 2))))))) / 256.0;
        const theta = @as(f32, @floatFromInt(load16(offset +% 4) >> 8)) / 128.0 * std.math.pi;
        offset = offset +% 8;

        const a = @cos(theta) * scale_x;
        const b = @sin(theta) * -scale_x;
        const c = @sin(theta) * scale_y;
        const d = @cos(theta) * scale_y;

        store16(destination, float_to_bits(a * 256));
        store16(destination +% difference, float_to_bits(b * 256));
        store16(destination +% difference *% 2, float_to_bits(c * 256));
        store16(destination +% difference *% 3, float_to_bits(d * 256));
        destination = destination +% difference *% 4;
    }
}

fn midi_key_to_frequency() void {
    const target = cpu();

    const previous_region = memory.active_region;
    memory.active_region = memory.REGION_BIOS;
    const key = load32(target.registers[0] +% 4);
    memory.active_region = previous_region;

    const r1: f32 = @floatFromInt(as_signed(target.registers[1]));
    const r2: f32 = @floatFromInt(as_signed(target.registers[2]));
    const frequency = @as(f32, @floatFromInt(key)) / std.math.exp2((180.0 - r1 - r2 / 256.0) / 12.0);

    target.registers[0] = float_to_bits(frequency);
}

fn divide(numerator: i32, denominator: i32) void {
    const target = cpu();

    if (denominator == 0) {
        if (numerator < 0) {
            target.registers[0] = 0xFFFFFFFF;
        } else {
            target.registers[0] = 1;
        }
        target.registers[1] = as_unsigned(numerator);
        target.registers[3] = 1;
    } else if (denominator == -1 and numerator == std.math.minInt(i32)) {
        target.registers[0] = 0x80000000;
        target.registers[1] = 0;
        target.registers[3] = 0x80000000;
    } else {
        const quotient = @divTrunc(numerator, denominator);
        target.registers[0] = as_unsigned(quotient);
        target.registers[1] = as_unsigned(@rem(numerator, denominator));
        target.registers[3] = @abs(quotient);
    }

    var loops: i32 = @as(i32, @clz(as_unsigned(denominator))) - @as(i32, @clz(as_unsigned(numerator)));
    if (loops < 1) {
        loops = 1;
    }

    gba.bios_stall = @intCast(4 + 13 * loops + 7);
}

const ArcTangent = struct {
    value: i32,
    r1: i32,
    r3: i32,
};

fn arc_tangent(i: i32, cycles: *u32) ArcTangent {
    var current: u32 = 37;

    current = current + multiply_wait(i *% i);
    const a: i32 = -%((i *% i) >> 14);

    current = current + multiply_wait(0xA9 *% a);
    var b: i32 = ((0xA9 *% a) >> 14) +% 0x390;

    const constants = [_]i32{ 0x91C, 0xFB6, 0x16AA, 0x2081, 0x3651, 0xA2F9 };
    for (constants) |constant| {
        current = current + multiply_wait(b *% a);
        b = ((b *% a) >> 14) +% constant;
    }

    cycles.* = current;

    return .{
        .value = (i *% b) >> 16,
        .r1 = a,
        .r3 = b,
    };
}

const ArcTangent2 = struct {
    value: i32,
    r1: i32,
    has_r1: bool,
};

fn arc_tangent_ratio(numerator: i32, denominator: i32, offset: i32, subtract: bool, cycles: *u32) ArcTangent2 {
    const result = arc_tangent(divide_truncate(numerator << 14, denominator), cycles);
    const angle: i32 = @as(i16, @truncate(result.value));

    if (subtract) {
        return .{ .value = offset - angle, .r1 = result.r1, .has_r1 = true };
    }

    return .{ .value = angle + offset, .r1 = result.r1, .has_r1 = true };
}

fn arc_tangent_2(x: i32, y: i32, cycles: *u32) ArcTangent2 {
    if (y == 0) {
        cycles.* = 11;
        if (x >= 0) {
            return .{ .value = 0, .r1 = 0, .has_r1 = false };
        }
        return .{ .value = 0x8000, .r1 = 0, .has_r1 = false };
    }
    if (x == 0) {
        cycles.* = 11;
        if (y >= 0) {
            return .{ .value = 0x4000, .r1 = 0, .has_r1 = false };
        }
        return .{ .value = 0xC000, .r1 = 0, .has_r1 = false };
    }

    if (y >= 0) {
        if (x >= 0) {
            if (x >= y) {
                return arc_tangent_ratio(y, x, 0, false, cycles);
            }
        } else if (-%x >= y) {
            return arc_tangent_ratio(y, x, 0x8000, false, cycles);
        }
        return arc_tangent_ratio(x, y, 0x4000, true, cycles);
    }

    if (x <= 0) {
        if (-%x > -%y) {
            return arc_tangent_ratio(y, x, 0x8000, false, cycles);
        }
    } else if (x >= -%y) {
        return arc_tangent_ratio(y, x, 0x10000, false, cycles);
    }

    return arc_tangent_ratio(x, y, 0xC000, true, cycles);
}

fn square_root(x: u32, cycles: *u32) u32 {
    if (x == 0) {
        cycles.* = 53;
        return 0;
    }

    var current: u32 = 15;
    var upper = x;
    var bound: u32 = 1;

    for (0..32) |_| {
        if (bound >= upper) {
            break;
        }
        upper = upper >> 1;
        bound = bound << 1;
        current = current + 6;
    }

    for (0..64) |_| {
        current = current + 6;
        upper = x;
        var accumulator: u32 = 0;
        var lower = bound;

        for (0..64) |_| {
            current = current + 5;
            const old_lower = lower;
            if (lower <= upper >> 1) {
                lower = lower << 1;
            }
            if (old_lower >= upper >> 1) {
                break;
            }
        }

        for (0..64) |_| {
            current = current + 8;
            accumulator = accumulator << 1;
            if (upper >= lower) {
                accumulator = accumulator + 1;
                upper = upper - lower;
            }
            if (lower == bound) {
                break;
            }
            lower = lower >> 1;
        }

        const old_bound = bound;
        bound = (bound +% accumulator) >> 1;
        if (bound >= old_bound) {
            bound = old_bound;
            break;
        }
    }

    cycles.* = current;
    return bound;
}

fn write_halfword_byte(destination: u32, byte: u32, halfword: *u32, counter: ?*i32) void {
    if (destination & 1 != 0) {
        halfword.* = halfword.* | (byte << 8);
        memory.store16_counted(cpu(), destination ^ 1, halfword.* & 0xFFFF, counter);
    } else {
        halfword.* = byte & 0xFF;
    }
}

fn uncompress_lz77(width: u32) void {
    const target = cpu();
    var source = target.registers[0];
    var destination = target.registers[1];
    var cycles: i32 = 20;

    var remaining: i32 = @intCast((memory.load32_counted(target, source, &cycles) & 0xFFFFFF00) >> 8);
    source = source +% 4;

    var block_header: u32 = 0;
    var blocks_remaining: u32 = 0;
    var halfword: u32 = 0;

    for (0..loop_maximum) |_| {
        if (remaining <= 0) {
            break;
        }

        cycles = cycles + 14;

        if (blocks_remaining == 0) {
            block_header = memory.load8_counted(target, source, &cycles);
            source = source +% 1;
            blocks_remaining = 8;
            continue;
        }

        cycles = cycles + 18;

        if (block_header & 0x80 != 0) {
            const block = memory.load8_counted(target, source +% 1, &cycles) | (memory.load8_counted(target, source, &cycles) << 8);
            source = source +% 2;
            var displacement = destination -% (block & 0x0FFF) -% 1;
            const bytes = (block >> 12) + 3;

            for (0..bytes) |_| {
                cycles = cycles + 10;
                if (remaining > 0) {
                    remaining = remaining - 1;
                }

                if (width == 2) {
                    var byte: u32 = arm7.sign_extend_16(memory.load16_counted(target, displacement & ~@as(u32, 1), &cycles));
                    byte = arm7.shift_right_arithmetic(byte, (displacement & 1) * 8);
                    write_halfword_byte(destination, byte, &halfword, &cycles);
                    cycles = cycles + 4;
                } else {
                    const byte = memory.load8_counted(target, displacement, &cycles);
                    memory.store8_counted(target, destination, byte, &cycles);
                }

                displacement = displacement +% 1;
                destination = destination +% 1;
            }
        } else {
            const byte = memory.load8_counted(target, source, &cycles);
            source = source +% 1;

            if (width == 2) {
                write_halfword_byte(destination, byte, &halfword, &cycles);
            } else {
                memory.store8_counted(target, destination, byte, &cycles);
            }

            destination = destination +% 1;
            remaining = remaining - 1;
        }

        block_header = block_header << 1;
        blocks_remaining = blocks_remaining - 1;
    }

    target.registers[0] = source;
    target.registers[1] = destination;
    target.registers[3] = 0;
    gba.bios_stall = @intCast(cycles);
}

fn uncompress_huffman() void {
    const target = cpu();
    var source = target.registers[0] & 0xFFFFFFFC;
    var destination = target.registers[1];

    const header = load32(source);
    var remaining: i32 = @intCast(header >> 8);
    var bits = header & 0xF;
    if (bits == 0) {
        bits = 8;
    }
    if (32 % bits != 0 or bits == 1) {
        return;
    }

    const tree_size = (load8(source +% 4) << 1) + 1;
    const tree_base = source +% 5;
    source = source +% 5 +% tree_size;

    var node_pointer = tree_base;
    var node = load8(node_pointer);
    var block: u32 = 0;
    var bits_seen: u32 = 0;
    const bits_mask = (@as(u32, 1) << @intCast(bits)) - 1;

    for (0..loop_maximum) |_| {
        if (remaining <= 0) {
            break;
        }

        var bitstream = load32(source);
        source = source +% 4;

        for (0..32) |_| {
            if (remaining <= 0) {
                break;
            }

            const next = (node_pointer & ~@as(u32, 1)) +% (node & 0x3F) * 2 +% 2;
            var read_bits: u32 = 0;
            var terminal = false;

            if (bitstream & 0x80000000 != 0) {
                if (node & 0x40 != 0) {
                    read_bits = load8(next +% 1);
                    terminal = true;
                } else {
                    node_pointer = next +% 1;
                    node = load8(node_pointer);
                }
            } else {
                if (node & 0x80 != 0) {
                    read_bits = load8(next);
                    terminal = true;
                } else {
                    node_pointer = next;
                    node = load8(node_pointer);
                }
            }

            if (terminal) {
                block = block | ((read_bits & bits_mask) << @intCast(bits_seen));
                bits_seen = bits_seen + bits;
                node_pointer = tree_base;
                node = load8(node_pointer);

                if (bits_seen == 32) {
                    bits_seen = 0;
                    store32(destination, block);
                    destination = destination +% 4;
                    remaining = remaining - 4;
                    block = 0;
                }
            }

            bitstream = bitstream << 1;
        }
    }

    target.registers[0] = source;
    target.registers[1] = destination;
}

fn uncompress_run_length(width: u32) void {
    const target = cpu();
    var source = target.registers[0];
    var remaining: u32 = (load32(source & 0xFFFFFFFC) & 0xFFFFFF00) >> 8;
    var padding: i32 = @intCast((4 -% remaining) & 0x3);
    source = source +% 4;
    var destination = target.registers[1];
    var halfword: u32 = 0;

    for (0..loop_maximum) |_| {
        if (remaining == 0) {
            break;
        }

        const header = load8(source);
        source = source +% 1;

        if (header & 0x80 != 0) {
            const count = (header & 0x7F) + 3;
            const block = load8(source);
            source = source +% 1;

            for (0..count) |_| {
                if (remaining == 0) {
                    break;
                }
                remaining = remaining - 1;

                if (width == 2) {
                    write_halfword_byte(destination, block, &halfword, null);
                } else {
                    store8(destination, block);
                }
                destination = destination +% 1;
            }
        } else {
            const count = header + 1;

            for (0..count) |_| {
                if (remaining == 0) {
                    break;
                }
                remaining = remaining - 1;

                const byte = load8(source);
                source = source +% 1;

                if (width == 2) {
                    write_halfword_byte(destination, byte, &halfword, null);
                } else {
                    store8(destination, byte);
                }
                destination = destination +% 1;
            }
        }
    }

    if (width == 2) {
        if (destination & 1 != 0) {
            padding = padding - 1;
            destination = destination +% 1;
        }
        for (0..4) |_| {
            if (padding <= 0) {
                break;
            }
            store16(destination, 0);
            padding = padding - 2;
            destination = destination +% 2;
        }
    } else {
        for (0..4) |_| {
            if (padding <= 0) {
                break;
            }
            store8(destination, 0);
            destination = destination +% 1;
            padding = padding - 1;
        }
    }

    target.registers[0] = source;
    target.registers[1] = destination;
}

fn unfilter(input_width: u32, output_width: u32) void {
    const target = cpu();
    var source = target.registers[0] & 0xFFFFFFFC;
    var destination = target.registers[1];
    const header = load32(source);
    var remaining: i32 = @intCast(header >> 8);
    var halfword: u16 = 0;
    var old: u16 = 0;
    source = source +% 4;

    for (0..loop_maximum) |_| {
        if (remaining <= 0) {
            break;
        }

        var value: u16 = 0;
        if (input_width == 1) {
            value = @truncate(load8(source));
        } else {
            value = @truncate(load16(source));
        }
        value = value +% old;

        if (output_width > input_width) {
            halfword = (halfword >> 8) | (value << 8);
            if (source & 1 != 0) {
                store16(destination, halfword);
                destination = destination +% output_width;
                remaining = remaining - @as(i32, @intCast(output_width));
            }
        } else if (output_width == 1) {
            store8(destination, value);
            destination = destination +% output_width;
            remaining = remaining - @as(i32, @intCast(output_width));
        } else {
            store16(destination, value);
            destination = destination +% output_width;
            remaining = remaining - @as(i32, @intCast(output_width));
        }

        old = value;
        source = source +% input_width;
    }

    target.registers[0] = source;
    target.registers[1] = destination;
}

fn unpack_bits() void {
    const target = cpu();
    var source = target.registers[0];
    var destination = target.registers[1];
    const info = target.registers[2];

    var source_length = load16(info);
    const source_width = load8(info +% 2);
    const destination_width = load8(info +% 3);

    if (source_width != 1 and source_width != 2 and source_width != 4 and source_width != 8) {
        return;
    }
    if (destination_width != 1 and destination_width != 2 and destination_width != 4 and destination_width != 8 and destination_width != 16 and destination_width != 32) {
        return;
    }

    const bias = load32(info +% 4);
    var input: u32 = 0;
    var output: u32 = 0;
    var bits_remaining: u32 = 0;
    var bits_eaten: u32 = 0;
    const source_mask = (@as(u32, 1) << @intCast(source_width)) - 1;

    for (0..loop_maximum) |_| {
        if (source_length == 0 and bits_remaining == 0) {
            break;
        }

        if (bits_remaining == 0) {
            input = load8(source);
            bits_remaining = 8;
            source = source +% 1;
            source_length = source_length -% 1;
        }

        var scaled = input & source_mask;
        input = (input & 0xFF) >> @intCast(source_width);

        if (scaled != 0 or bias & 0x80000000 != 0) {
            scaled = scaled +% (bias & 0x7FFFFFFF);
        }

        bits_remaining = bits_remaining - source_width;
        output = output | (scaled << @intCast(bits_eaten & 31));
        bits_eaten = bits_eaten + destination_width;

        if (bits_eaten == 32) {
            store32(destination, output);
            bits_eaten = 0;
            output = 0;
            destination = destination +% 4;
        }
    }

    target.registers[0] = source;
    target.registers[1] = destination;
}
