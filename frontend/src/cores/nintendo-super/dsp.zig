const apu = @import("apu.zig");

const VOLL: usize = 0x0;
const PITCHL: usize = 0x2;
const PITCHH: usize = 0x3;
const SRCN: usize = 0x4;
const ADSR1: usize = 0x5;
const ADSR2: usize = 0x6;
const GAIN: usize = 0x7;
const ENVX: usize = 0x8;
const OUTX: usize = 0x9;

const MVOLL: usize = 0x0C;
const MVOLR: usize = 0x1C;
const EVOLL: usize = 0x2C;
const EVOLR: usize = 0x3C;
const KON: usize = 0x4C;
const KOFF: usize = 0x5C;
const FLG: usize = 0x6C;
const ENDX: usize = 0x7C;
const EFB: usize = 0x0D;
const PMON: usize = 0x2D;
const NON: usize = 0x3D;
const EON: usize = 0x4D;
const DIR: usize = 0x5D;
const ESA: usize = 0x6D;
const EDL: usize = 0x7D;

const PHASE_ATTACK: u8 = 0;
const PHASE_DECAY: u8 = 1;
const PHASE_SUSTAIN: u8 = 2;
const PHASE_RELEASE: u8 = 3;

pub const OUTPUT_CAPACITY: usize = 4096;

const resamp_half_imp: [512]i16 = .{
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2,
    2, 2, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 5, 5, 5, 5,
    6, 6, 6, 6, 7, 7, 7, 8, 8, 8, 9, 9, 9, 10, 10, 10,
    11, 11, 11, 12, 12, 13, 13, 14, 14, 15, 15, 15, 16, 16, 17, 17,
    18, 19, 19, 20, 20, 21, 21, 22, 23, 23, 24, 24, 25, 26, 27, 27,
    28, 29, 29, 30, 31, 32, 32, 33, 34, 35, 36, 36, 37, 38, 39, 40,
    41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56,
    58, 59, 60, 61, 62, 64, 65, 66, 67, 69, 70, 71, 73, 74, 76, 77,
    78, 80, 81, 83, 84, 86, 87, 89, 90, 92, 94, 95, 97, 99, 100, 102,
    104, 106, 107, 109, 111, 113, 115, 117, 118, 120, 122, 124, 126, 128, 130, 132,
    134, 137, 139, 141, 143, 145, 147, 150, 152, 154, 156, 159, 161, 163, 166, 168,
    171, 173, 175, 178, 180, 183, 186, 188, 191, 193, 196, 199, 201, 204, 207, 210,
    212, 215, 218, 221, 224, 227, 230, 233, 236, 239, 242, 245, 248, 251, 254, 257,
    260, 263, 267, 270, 273, 276, 280, 283, 286, 290, 293, 297, 300, 304, 307, 311,
    314, 318, 321, 325, 328, 332, 336, 339, 343, 347, 351, 354, 358, 362, 366, 370,
    374, 378, 381, 385, 389, 393, 397, 401, 405, 410, 414, 418, 422, 426, 430, 434,
    439, 443, 447, 451, 456, 460, 464, 469, 473, 477, 482, 486, 491, 495, 499, 504,
    508, 513, 517, 522, 527, 531, 536, 540, 545, 550, 554, 559, 563, 568, 573, 577,
    582, 587, 592, 596, 601, 606, 611, 615, 620, 625, 630, 635, 640, 644, 649, 654,
    659, 664, 669, 674, 678, 683, 688, 693, 698, 703, 708, 713, 718, 723, 728, 732,
    737, 742, 747, 752, 757, 762, 767, 772, 777, 782, 787, 792, 797, 802, 806, 811,
    816, 821, 826, 831, 836, 841, 846, 851, 855, 860, 865, 870, 875, 880, 884, 889,
    894, 899, 904, 908, 913, 918, 923, 927, 932, 937, 941, 946, 951, 955, 960, 965,
    969, 974, 978, 983, 988, 992, 997, 1001, 1005, 1010, 1014, 1019, 1023, 1027, 1032, 1036,
    1040, 1045, 1049, 1053, 1057, 1061, 1066, 1070, 1074, 1078, 1082, 1086, 1090, 1094, 1098, 1102,
    1106, 1109, 1113, 1117, 1121, 1125, 1128, 1132, 1136, 1139, 1143, 1146, 1150, 1153, 1157, 1160,
    1164, 1167, 1170, 1174, 1177, 1180, 1183, 1186, 1190, 1193, 1196, 1199, 1202, 1205, 1207, 1210,
    1213, 1216, 1219, 1221, 1224, 1227, 1229, 1232, 1234, 1237, 1239, 1241, 1244, 1246, 1248, 1251,
    1253, 1255, 1257, 1259, 1261, 1263, 1265, 1267, 1269, 1270, 1272, 1274, 1275, 1277, 1279, 1280,
    1282, 1283, 1284, 1286, 1287, 1288, 1290, 1291, 1292, 1293, 1294, 1295, 1296, 1297, 1297, 1298,
    1299, 1300, 1300, 1301, 1302, 1302, 1303, 1303, 1303, 1304, 1304, 1304, 1304, 1304, 1305, 1305,
};

const weights: [4][2]i32 = .{ .{ 0, 0 }, .{ 0, 60 }, .{ -60, 122 }, .{ -52, 115 } };

const rate_masks: [32]u16 = .{
    0x0000, 0xFFE0, 0x3FF8, 0x1FE7, 0x7FE0, 0x1FF8, 0x0FE7, 0x3FE0,
    0x0FF8, 0x07E7, 0x1FE0, 0x07F8, 0x03E7, 0x0FE0, 0x03F8, 0x01E7,
    0x07E0, 0x01F8, 0x00E7, 0x03E0, 0x00F8, 0x0067, 0x01E0, 0x0078,
    0x0027, 0x00E0, 0x0038, 0x0007, 0x0060, 0x0018, 0x0020, 0x0000,
};

const rate_compares: [32]u16 = .{
    0xFFFF, 0x0000, 0x3E08, 0x1D04, 0x0000, 0x1E08, 0x0D04, 0x0000,
    0x0E08, 0x0504, 0x0000, 0x0608, 0x0104, 0x0000, 0x0208, 0x0104,
    0x0000, 0x0008, 0x0004, 0x0000, 0x0008, 0x0004, 0x0000, 0x0008,
    0x0004, 0x0000, 0x0008, 0x0004, 0x0000, 0x0008, 0x0000, 0x0000,
};

const Voice = struct {
    brr_addr: u16 = 0,
    brr_offs: u8 = 0,
    brr_header: u8 = 0,
    brr_data: [2]u8 = .{ 0, 0 },
    rb: [24]i16 = @splat(0),
    rb_pos: u8 = 0,
    rb_in: u8 = 0,
    latch_srcn: u8 = 0,
    start_reload: bool = false,
    loop_reload: bool = false,
    latch_adsr1: u8 = 0,
    adsr_phase: u8 = 0,
    adsr_bent_fast_next: bool = false,
    adsr_level: u16 = 0,
    pending_envx: u8 = 0,
    pending_outx: u8 = 0,
    cur_sample: i16 = 0,
    pitch: u32 = 0,
    phase: u32 = 0,
};

pub var regs: [0x80]u8 = @splat(0);
var voices: [8]Voice = @splat(.{});

var k_poll_cycle: bool = false;
var rate_counter: u16 = 0;
var noise_val: u16 = 0;
var accum: [2]i16 = @splat(0);
var echo_accum: [2]i16 = @splat(0);
var ikon: u8 = 0;
var pending_endx: u8 = 0;
var latch_ikon: u8 = 0;
var latch_koff: u8 = 0;
var latch_pmon: u8 = 0;
var latch_non: u8 = 0;
var latch_eon: u8 = 0;
var latch_dir: u8 = 0;
var echo_write_disable: bool = false;
var latch_edl: u8 = 0;
var latch_esa: u8 = 0;
var latch_fir: [8]u8 = @splat(0);
var echo_fir_out: [2]i16 = @splat(0);
var echo_fir_buf: [2][8]i16 = @splat(@splat(0));
var echo_fir_buf_pos: u8 = 0;
var echo_base: u16 = 0;
var echo_offset: u16 = 0;
var echo_bound: u16 = 0;

var output_left: i16 = 0;
var cycle_phase: u8 = 0;

pub var output: [OUTPUT_CAPACITY * 2]i16 = @splat(0);
pub var output_pos: usize = 0;

fn clamp_s16(value: i32) i16 {
    if (value > 32767) {
        return 32767;
    }
    if (value < -32768) {
        return -32768;
    }
    return @intCast(value);
}

fn sign_15(value: i32) i16 {
    const shifted: u32 = @as(u32, @bitCast(value)) << 17;
    const signed: i32 = @bitCast(shifted);
    return @truncate(signed >> 17);
}

fn check_rc(rate: u32) bool {
    return (rate_counter & rate_masks[rate]) == rate_compares[rate];
}

fn clock_rc() void {
    if ((rate_counter & 0x7) == 0) {
        rate_counter = rate_counter ^ 0x5;
    }
    if ((rate_counter & 0x18) == 0) {
        rate_counter = rate_counter ^ 0x18;
    }
    rate_counter = rate_counter -% 0x29;
}

fn decay_delta(level: u16) i32 {
    const l: i32 = level;
    return ~((l - 1) >> 8);
}

fn run_adsr(n: usize) void {
    const v = &voices[n];
    var new_env: i32 = v.adsr_level;
    const adsr1: u32 = v.latch_adsr1;
    const adsr2: u32 = regs[(n << 4) | ADSR2];
    const gain: u32 = regs[(n << 4) | GAIN];
    var sl: i32 = 0;
    if (v.adsr_phase == PHASE_RELEASE) {
        new_env = new_env - 8;
    } else {
        var rate: u32 = 0;
        var delta: i32 = 0;
        if ((adsr1 & 0x80) != 0) {
            sl = @intCast(adsr2 >> 5);
            if (v.adsr_phase == PHASE_ATTACK) {
                rate = ((adsr1 & 0xF) << 1) + 1;
                if (rate == 0x1F) {
                    delta = 1024;
                } else {
                    delta = 32;
                }
            } else if (v.adsr_phase == PHASE_DECAY) {
                rate = ((adsr1 >> 3) & 0xE) | 0x10;
                delta = decay_delta(v.adsr_level);
            } else if (v.adsr_phase == PHASE_SUSTAIN) {
                rate = adsr2 & 0x1F;
                delta = decay_delta(v.adsr_level);
            }
        } else {
            sl = @intCast(gain >> 5);
            if ((gain & 0x80) != 0) {
                rate = gain & 0x1F;
                switch ((gain >> 5) & 0x3) {
                    0 => delta = -32,
                    1 => delta = decay_delta(v.adsr_level),
                    2 => delta = 32,
                    else => delta = if (v.adsr_bent_fast_next) 32 else 8,
                }
            } else {
                new_env = @intCast((gain & 0x7F) << 4);
            }
        }
        if (check_rc(rate)) {
            new_env = new_env + delta;
        }
        if (v.adsr_phase == PHASE_DECAY) {
            if ((new_env >> 8) == sl) {
                v.adsr_phase = PHASE_SUSTAIN;
            }
        }
        if (v.adsr_phase == PHASE_ATTACK) {
            if (new_env > 0x7FF) {
                v.adsr_phase = PHASE_DECAY;
            }
        }
    }
    v.adsr_bent_fast_next = (new_env & 0x7FF) < 0x600;
    if (new_env < 0) {
        new_env = 0;
    }
    if (new_env > 0x7FF) {
        new_env = 0x7FF;
    }
    v.adsr_level = @intCast(new_env);
}

fn ram_word(address: u32) u16 {
    const a: usize = address & 0xFFFF;
    return @as(u16, apu.ram[a]) | (@as(u16, apu.ram[(a + 1) & 0xFFFF]) << 8);
}

fn v1(n: usize) void {
    voices[n].latch_srcn = regs[(n << 4) | SRCN];
}

fn v2(n: usize) void {
    const v = &voices[n];
    const entry: u32 = (@as(u32, latch_dir) << 8) + (@as(u32, v.latch_srcn) << 2);
    if (v.start_reload) {
        v.brr_addr = @as(u16, apu.ram[entry & 0xFFFF]) | (@as(u16, apu.ram[(entry + 1) & 0xFFFF]) << 8);
        v.brr_offs = 0;
        v.start_reload = false;
    } else if (v.loop_reload) {
        v.brr_addr = @as(u16, apu.ram[(entry + 2) & 0xFFFF]) | (@as(u16, apu.ram[(entry + 3) & 0xFFFF]) << 8);
        v.brr_offs = 0;
        v.loop_reload = false;
    }
    v.pitch = regs[(n << 4) | PITCHL];
    v.latch_adsr1 = regs[(n << 4) | ADSR1];
}

fn v3a(n: usize) void {
    const v = &voices[n];
    v.pitch = v.pitch | (@as(u32, regs[(n << 4) | PITCHH] & 0x3F) << 8);
    if ((latch_pmon & (@as(u8, 1) << @intCast(n)) & ~@as(u8, 1)) != 0) {
        const prev: i32 = voices[n - 1].cur_sample;
        const pitch: i32 = @intCast(v.pitch);
        const delta: i32 = ((prev >> 5) * pitch) >> 10;
        v.pitch = v.pitch +% @as(u32, @bitCast(delta));
    }
}

fn v3b(n: usize) void {
    const v = &voices[n];
    v.brr_header = apu.ram[v.brr_addr];
    v.brr_data[0] = apu.ram[@as(u16, v.brr_addr +% 1 +% v.brr_offs)];
}

fn v3c(n: usize) void {
    const v = &voices[n];
    const base: usize = (v.phase >> 12) + v.rb_pos;
    const ph: usize = (v.phase >> 4) & 0xFF;
    var tmp: i32 = ((@as(i32, v.rb[base]) * resamp_half_imp[255 - ph]) >> 11) +
        ((@as(i32, v.rb[base + 1]) * resamp_half_imp[511 - ph]) >> 11) +
        ((@as(i32, v.rb[base + 2]) * resamp_half_imp[256 + ph]) >> 11);
    tmp = sign_15(tmp);
    tmp = tmp + ((@as(i32, v.rb[base + 3]) * resamp_half_imp[ph]) >> 11);
    if (tmp < -16384) {
        tmp = -16384;
    }
    if (tmp > 16383) {
        tmp = 16383;
    }
    v.cur_sample = @intCast(tmp);
    if ((latch_non & (@as(u8, 1) << @intCast(n))) != 0) {
        v.cur_sample = sign_15(noise_val);
    }
    const scaled: i32 = (@as(i32, v.cur_sample) * @as(i32, v.adsr_level)) >> 10;
    v.cur_sample = @truncate(scaled & ~@as(i32, 1));
    if ((v.brr_header & 0x3) == 0x01) {
        v.adsr_level = 0;
        v.adsr_phase = PHASE_RELEASE;
    }
    const bit: u8 = @as(u8, 1) << @intCast(n);
    if ((latch_ikon & bit) != 0) {
        if (!k_poll_cycle) {
            v.adsr_phase = PHASE_ATTACK;
            v.adsr_level = 0;
            v.adsr_bent_fast_next = true;
        }
    } else {
        if ((v.rb_in & 0xF) == 12) {
            run_adsr(n);
        }
        if ((latch_koff & bit) != 0 or (regs[FLG] & 0x80) != 0) {
            v.adsr_phase = PHASE_RELEASE;
            if ((regs[FLG] & 0x80) != 0) {
                v.adsr_level = 0;
            }
        }
    }
}

fn v3(n: usize) void {
    v3a(n);
    v3b(n);
    v3c(n);
}

fn voice_accum(n: usize, lr: usize) void {
    const v = &voices[n];
    const volume: i8 = @bitCast(regs[(n << 4) | (VOLL + lr)]);
    const tmp: i32 = (@as(i32, v.cur_sample) * @as(i32, volume)) >> 7;
    accum[lr] = clamp_s16(@as(i32, accum[lr]) + tmp);
    if ((latch_eon & (@as(u8, 1) << @intCast(n))) != 0) {
        echo_accum[lr] = clamp_s16(@as(i32, echo_accum[lr]) + tmp);
    }
}

fn v4(n: usize) void {
    const v = &voices[n];
    const snork = v.rb_in == 12;
    voice_accum(n, 0);
    if ((v.phase & 0x4000) != 0) {
        v.phase = v.phase & 0x3FFF;
        v.rb_in = v.rb_in -% 4;
    }
    if (v.rb_in == 28) {
        v.rb_in = 12;
    }
    if (v.rb_in != 12) {
        v.brr_data[1] = apu.ram[@as(u16, v.brr_addr +% 1 +% v.brr_offs +% 1)];
        v.brr_offs = (v.brr_offs + 2) & 0x6;
        if (v.brr_offs == 0) {
            v.brr_addr = v.brr_addr +% 9;
            if ((v.brr_header & 0x01) != 0) {
                v.loop_reload = true;
            }
        }
        const filter: usize = (v.brr_header >> 2) & 0x3;
        var shift: u5 = @intCast((v.brr_header >> 4) & 0xF);
        var brrd: u16 = (@as(u16, v.brr_data[0]) << 8) | v.brr_data[1];
        if (shift > 12) {
            brrd = brrd & 0x8888;
            brrd = brrd | (brrd >> 1);
            brrd = brrd | (brrd >> 2);
            shift = 12;
        }
        for (0..4) |i| {
            const nibble: i16 = @bitCast(brrd & 0xF000);
            const widened: u32 = @bitCast(@as(i32, nibble));
            const moved: i32 = @bitCast(widened << shift);
            var s: i32 = moved >> 13;
            s = s + ((@as(i32, v.rb[v.rb_pos + i + 10]) * weights[filter][0]) >> 6);
            s = s + ((@as(i32, v.rb[v.rb_pos + i + 11]) * weights[filter][1]) >> 6);
            if (s < -32768) {
                s = -32768;
            }
            if (s > 32767) {
                s = 32767;
            }
            const sample = sign_15(s);
            v.rb[v.rb_pos + i] = sample;
            v.rb[v.rb_pos + 12 + i] = sample;
            brrd = brrd << 4;
        }
        v.rb_pos = (v.rb_pos + 4) % 12;
        v.rb_in = v.rb_in +% 4;
    }
    if ((latch_ikon & (@as(u8, 1) << @intCast(n))) != 0) {
        if (!k_poll_cycle) {
            v.phase = 0;
            v.rb_pos = 0;
            v.rb_in = 12;
            v.start_reload = true;
            v.loop_reload = false;
        } else {
            v.rb_in = 16;
        }
    } else if (v.rb_in == 12 and snork) {
        v.phase = v.phase +% v.pitch;
        if (v.phase > 0x7FFF) {
            v.phase = 0x7FFF;
        }
    }
}

fn v5(n: usize) void {
    const v = &voices[n];
    voice_accum(n, 1);
    pending_endx = regs[ENDX];
    const bit: u8 = @as(u8, 1) << @intCast(n);
    if ((latch_ikon & bit) != 0 and !k_poll_cycle) {
        pending_endx = pending_endx & ~bit;
    } else if (v.loop_reload) {
        pending_endx = pending_endx | bit;
    }
}

fn v6(n: usize) void {
    const sample: i32 = voices[n].cur_sample;
    voices[n].pending_outx = @truncate(@as(u32, @bitCast(sample >> 8)));
}

fn v7(n: usize) void {
    regs[ENDX] = pending_endx;
    voices[n].pending_envx = @truncate(voices[n].adsr_level >> 4);
}

fn v8(n: usize) void {
    regs[(n << 4) | OUTX] = voices[n].pending_outx;
}

fn v9(n: usize) void {
    regs[(n << 4) | ENVX] = voices[n].pending_envx;
}

fn read_echo_buffer(lr: usize) void {
    const address: usize = @as(u16, echo_base +% echo_offset) + (lr << 1);
    const word: u16 = @as(u16, apu.ram[address]) | (@as(u16, apu.ram[address + 1]) << 8);
    echo_fir_buf[lr][echo_fir_buf_pos] = @bitCast(word & 0xFFFE);
    if (lr != 0) {
        echo_fir_buf_pos = (echo_fir_buf_pos + 1) & 7;
    }
}

fn signed8(value: u8) i32 {
    const s: i8 = @bitCast(value);
    return s;
}

fn run_fir(lr: usize) void {
    var total: i32 = 0;
    for (0..7) |i| {
        const sample: i32 = echo_fir_buf[lr][(echo_fir_buf_pos + i) & 7];
        total = total + ((signed8(latch_fir[i]) * sample) >> 7);
    }
    const truncated: i16 = @truncate(total);
    total = truncated;
    const last: i32 = echo_fir_buf[lr][(echo_fir_buf_pos + 7) & 7];
    total = total + ((signed8(latch_fir[7]) * last) >> 7);
    const clamped: i32 = clamp_s16(total);
    echo_fir_out[lr] = @truncate(clamped & ~@as(i32, 1));
}

fn write_echo_buffer(lr: usize) void {
    const address: usize = @as(u16, echo_base +% echo_offset) + (lr << 1);
    const word: u16 = @bitCast(echo_accum[lr]);
    const value: u16 = word & 0xFFFE;
    apu.ram[address] = @truncate(value);
    apu.ram[address + 1] = @truncate(value >> 8);
}

fn calc_output(lr: usize) i16 {
    const master: usize = if (lr != 0) MVOLR else MVOLL;
    const echo: usize = if (lr != 0) EVOLR else EVOLL;
    const m: i32 = clamp_s16((@as(i32, accum[lr]) * signed8(regs[master])) >> 7);
    const e: i32 = clamp_s16((@as(i32, echo_fir_out[lr]) * signed8(regs[echo])) >> 7);
    var result = clamp_s16(m + e);
    if ((regs[FLG] & 0x40) != 0) {
        result = 0;
    }
    return result;
}

fn cycle_phase_run(which: u8) void {
    switch (which) {
        0x00 => {
            v5(0);
            v2(1);
            apu.tick_t01_pre_div();
            apu.tick_timer(2);
        },
        0x01 => {
            v6(0);
            v3(1);
        },
        0x02 => {
            v7(0);
            v4(1);
            v1(3);
        },
        0x03 => {
            v8(0);
            v5(1);
            v2(2);
        },
        0x04 => {
            v9(0);
            v6(1);
            v3(2);
        },
        0x05 => {
            v7(1);
            v4(2);
            v1(4);
        },
        0x06 => {
            v8(1);
            v5(2);
            v2(3);
        },
        0x07 => {
            v9(1);
            v6(2);
            v3(3);
        },
        0x08 => {
            v7(2);
            v4(3);
            v1(5);
        },
        0x09 => {
            v8(2);
            v5(3);
            v2(4);
        },
        0x0A => {
            v9(2);
            v6(3);
            v3(4);
        },
        0x0B => {
            v7(3);
            v4(4);
            v1(6);
        },
        0x0C => {
            v8(3);
            v5(4);
            v2(5);
        },
        0x0D => {
            v9(3);
            v6(4);
            v3(5);
        },
        0x0E => {
            v7(4);
            v4(5);
            v1(7);
        },
        0x0F => {
            v8(4);
            v5(5);
            v2(6);
        },
        0x10 => {
            v9(4);
            v6(5);
            v3(6);
            apu.tick_timer(2);
        },
        0x11 => {
            v1(0);
            v7(5);
            v4(6);
        },
        0x12 => {
            v8(5);
            v5(6);
            v2(7);
        },
        0x13 => {
            v9(5);
            v6(6);
            v3(7);
        },
        0x14 => {
            v1(1);
            v7(6);
            v4(7);
        },
        0x15 => {
            v2(0);
            v8(6);
            v5(7);
        },
        0x16 => {
            v3a(0);
            v9(6);
            v6(7);
            read_echo_buffer(0);
            latch_fir[0] = regs[0x0F];
        },
        0x17 => {
            v7(7);
            read_echo_buffer(1);
            latch_fir[1] = regs[0x1F];
            latch_fir[2] = regs[0x2F];
        },
        0x18 => {
            v8(7);
            latch_fir[3] = regs[0x3F];
            latch_fir[4] = regs[0x4F];
            latch_fir[5] = regs[0x5F];
        },
        0x19 => {
            v3b(0);
            v9(7);
            latch_fir[6] = regs[0x6F];
            latch_fir[7] = regs[0x7F];
            run_fir(0);
            run_fir(1);
        },
        0x1A => {
            output_left = calc_output(0);
            accum[0] = 0;
            const fb0: i32 = clamp_s16((@as(i32, echo_fir_out[0]) * signed8(regs[EFB])) >> 7);
            const fb1: i32 = clamp_s16((@as(i32, echo_fir_out[1]) * signed8(regs[EFB])) >> 7);
            echo_accum[0] = clamp_s16(@as(i32, echo_accum[0]) + fb0);
            echo_accum[1] = clamp_s16(@as(i32, echo_accum[1]) + fb1);
        },
        0x1B => {
            latch_pmon = regs[PMON];
            output[output_pos * 2] = output_left;
            output[output_pos * 2 + 1] = calc_output(1);
            output_pos = (output_pos + 1) & (OUTPUT_CAPACITY - 1);
            accum[1] = 0;
        },
        0x1C => {
            latch_non = regs[NON];
            latch_eon = regs[EON];
            latch_dir = regs[DIR];
            echo_write_disable = (regs[FLG] & 0x20) != 0;
        },
        0x1D => {
            latch_edl = regs[EDL];
            latch_esa = regs[ESA];
            if (k_poll_cycle) {
                ikon = ikon & ~latch_ikon;
            }
            if (!echo_write_disable) {
                write_echo_buffer(0);
            }
            echo_write_disable = (regs[FLG] & 0x20) != 0;
        },
        0x1E => {
            if (!echo_write_disable) {
                write_echo_buffer(1);
            }
            echo_accum[0] = 0;
            echo_accum[1] = 0;
            if (k_poll_cycle) {
                latch_koff = regs[KOFF];
                latch_ikon = ikon;
            }
            k_poll_cycle = !k_poll_cycle;
            clock_rc();
            if (check_rc(regs[FLG] & 0x1F)) {
                noise_val = (noise_val >> 1) | (((noise_val << 14) ^ (noise_val << 13)) & 0x4000);
            }
            echo_base = @as(u16, latch_esa) << 8;
            if (echo_offset == 0) {
                echo_bound = @as(u16, latch_edl & 0xF) << 11;
            }
            echo_offset = echo_offset +% 4;
            if (echo_offset >= echo_bound) {
                echo_offset = 0;
            }
            v3c(0);
        },
        else => {
            v4(0);
            v1(2);
        },
    }
}

pub fn cycle() void {
    const which = cycle_phase;
    cycle_phase = (cycle_phase + 1) & 0x1F;
    cycle_phase_run(which);
}

pub fn reset() void {
    cycle_phase = 0;
    regs = @splat(0);
    for (0..8) |n| {
        regs[(n << 4) | PITCHL] = 0x01;
    }
    voices = @splat(.{});
    k_poll_cycle = false;
    rate_counter = 0;
    noise_val = 0x4000;
    accum = @splat(0);
    echo_accum = @splat(0);
    ikon = 0;
    pending_endx = 0;
    latch_ikon = 0;
    latch_koff = 0;
    latch_pmon = 0;
    latch_non = 0;
    latch_eon = 0;
    latch_dir = 0;
    latch_edl = 0;
    latch_esa = 0;
    latch_fir = @splat(0);
    echo_fir_out = @splat(0);
    echo_fir_buf = @splat(@splat(0));
    echo_fir_buf_pos = 0;
    echo_base = 0;
    echo_offset = 0;
    echo_bound = 0;
    regs[FLG] = 0xE0;
    echo_write_disable = true;
    output_left = 0;
    output_pos = 0;
}

pub fn read(address: u8) u8 {
    return regs[address & 0x7F];
}

pub fn write(address: u8, value: u8) void {
    if (address >= 0x80) {
        return;
    }
    var stored = value;
    if (address == ENDX) {
        stored = 0;
        pending_endx = 0;
    }
    if (address == KON) {
        ikon = stored;
    }
    if ((address & 0xF) == ENVX) {
        voices[address >> 4].pending_envx = stored;
    }
    if ((address & 0xF) == OUTX) {
        voices[address >> 4].pending_outx = stored;
    }
    regs[address] = stored;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &regs,
        &voices,
        &k_poll_cycle,
        &rate_counter,
        &noise_val,
        &accum,
        &echo_accum,
        &ikon,
        &pending_endx,
        &latch_ikon,
        &latch_koff,
        &latch_pmon,
        &latch_non,
        &latch_eon,
        &latch_dir,
        &echo_write_disable,
        &latch_edl,
        &latch_esa,
        &latch_fir,
        &echo_fir_out,
        &echo_fir_buf,
        &echo_fir_buf_pos,
        &echo_base,
        &echo_offset,
        &echo_bound,
        &output_left,
        &cycle_phase,
        &output_pos,
    });
}
