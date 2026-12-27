const std = @import("std");
const tables = @import("ym_tables.zig");

pub const CLOCK: i32 = 8000000;
pub const SAMPLE_RATE: i32 = 55555;
pub const NO_TIMER: i64 = std.math.maxInt(i64);
pub const CYCLES_PER_TICK: i64 = 72;

const ENV_BITS: u5 = 10;
const MAX_ATT_INDEX: i32 = 1023;
const MIN_ATT_INDEX: i32 = 0;
const EG_ATT: u8 = 4;
const EG_DEC: u8 = 3;
const EG_SUS: u8 = 2;
const EG_REL: u8 = 1;
const EG_OFF: u8 = 0;
const SIN_LEN: usize = 1024;
const SIN_MASK: u32 = 1023;
const TL_RES_LEN: usize = 256;
const TL_TAB_LEN: usize = 13 * 2 * TL_RES_LEN;
const ENV_QUIET: u32 = TL_TAB_LEN >> 3;
const FREQ_SH: u5 = 16;
const FREQ_MASK: u32 = (1 << 16) - 1;
const EG_SH: u5 = 16;
const LFO_SH: u5 = 24;
const RATE_STEPS: u32 = 8;
const SLOT1: usize = 0;
const SLOT2: usize = 2;
const SLOT3: usize = 1;
const SLOT4: usize = 3;
const ADPCM_SHIFT: u5 = 16;
const ADPCMA_ADDRESS_SHIFT: u5 = 8;
const DELTA_MAX: i32 = 24576;
const DELTA_MIN: i32 = 127;
const DELTA_DEFAULT: i32 = 127;
const DECODE_MAX: i32 = 32767;
const DECODE_MIN: i32 = -32768;

const sl_table = [16]u32{ 0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448, 992 };

const adpcma_steps = [49]i32{
    16,  17,  19,  21,  23,  25,  28,
    31,  34,  37,  41,  45,  50,  55,
    60,  66,  73,  80,  88,  97,  107,
    118, 130, 143, 157, 173, 190, 209,
    230, 253, 279, 307, 337, 371, 408,
    449, 494, 544, 598, 658, 724, 796,
    876, 963, 1060, 1166, 1282, 1411, 1552,
};
const adpcma_step_increment = [8]i32{ -16, -16, -16, -16, 32, 80, 112, 144 };
const deltat_table_b1 = [16]i32{ 1, 3, 5, 7, 9, 11, 13, 15, -1, -3, -5, -7, -9, -11, -13, -15 };
const deltat_table_b2 = [16]i32{ 57, 57, 57, 57, 77, 102, 128, 153, 57, 57, 57, 57, 77, 102, 128, 153 };

var tl_tab: [TL_TAB_LEN]i32 = undefined;
var sin_tab: [SIN_LEN]u32 = undefined;
var lfo_pm_table: [128 * 8 * 32]i32 = undefined;
var adpcma_table: [49 * 16]i32 = undefined;
var tables_ready = false;

const Slot = struct {
    dt_row: usize = 0,
    ksr_shift: u32 = 0,
    ar: u32 = 0,
    d1r: u32 = 0,
    d2r: u32 = 0,
    rr: u32 = 0,
    ksr: u32 = 0,
    mul: u32 = 0,
    phase: u32 = 0,
    incr: i32 = 0,
    state: u8 = EG_OFF,
    tl: u32 = 0,
    volume: i32 = MAX_ATT_INDEX,
    sl: u32 = 0,
    vol_out: u32 = MAX_ATT_INDEX,
    eg_sh_ar: u5 = 0,
    eg_sel_ar: u32 = 0,
    eg_sh_d1r: u5 = 0,
    eg_sel_d1r: u32 = 0,
    eg_sh_d2r: u5 = 0,
    eg_sel_d2r: u32 = 0,
    eg_sh_rr: u5 = 0,
    eg_sel_rr: u32 = 0,
    ssg: u8 = 0,
    ssgn: u8 = 0,
    key: u32 = 0,
    am_mask: u32 = 0,
};

const WIRE_C1: u8 = 0;
const WIRE_C2: u8 = 1;
const WIRE_MEM: u8 = 2;
const WIRE_M2: u8 = 3;
const WIRE_CARRIER: u8 = 4;
const WIRE_NONE: u8 = 255;

const Channel = struct {
    slots: [4]Slot = @splat(.{}),
    algo: u8 = 0,
    fb: u32 = 0,
    op1_out: [2]i32 = .{ 0, 0 },
    connect1: u8 = 0,
    connect3: u8 = 0,
    connect2: u8 = 0,
    connect4: u8 = 0,
    mem_connect: u8 = 0,
    mem_value: i32 = 0,
    pms: i32 = 0,
    ams: u5 = 0,
    fc: u32 = 0,
    kcode: u32 = 0,
    block_fnum: u32 = 0,
};

const AdpcmA = struct {
    flag: bool = false,
    flag_mask: u8 = 0,
    now_data: u8 = 0,
    now_addr: u32 = 0,
    now_step: u32 = 0,
    step: u32 = 0,
    start: u32 = 0,
    end: u32 = 0,
    il: i32 = 0,
    acc: i32 = 0,
    adpcm_step: i32 = 0,
    out: i32 = 0,
    vol_mul: i32 = 0,
    vol_shift: u5 = 0,
    pan: usize = 3,
};

const DeltaT = struct {
    now_addr: u32 = 0,
    now_step: u32 = 0,
    step: u32 = 0,
    start: u32 = 0,
    limit: u32 = 0,
    end: u32 = 0,
    delta: u32 = 0,
    volume: i32 = 0,
    acc: i32 = 0,
    adpcmd: i32 = 0,
    adpcml: i32 = 0,
    prev_acc: i32 = 0,
    now_data: u8 = 0,
    portstate: u8 = 0,
    control2: u8 = 0,
    portshift: u5 = 8,
    dram_shift: u5 = 0,
    memread: u8 = 0,
    eos_bit: u8 = 0x80,
    pcm_busy: bool = false,
    reg: [16]u8 = @splat(0),
    pan: usize = 3,
};

var channels: [6]Channel = @splat(.{});
var adpcm: [6]AdpcmA = @splat(.{});
var delta_t: DeltaT = .{};
var adpcm_end_flags: u8 = 0;
var adpcm_total_level: i32 = 0x3F;
var adpcm_registers: [0x30]u32 = @splat(0);
var pcm_a: []const u8 = &.{};
var pcm_b: []const u8 = &.{};

var address: u32 = 0;
var address_line: u32 = 0;
var irq_line: bool = false;
var irq_mask: u8 = 0;
var status: u8 = 0;
var mode: u32 = 0;
var timer_a: i32 = 0;
var timer_a_count: i32 = 0;
var timer_b: u32 = 0;
var timer_b_count: i32 = 0;
var fn_high: u32 = 0;
var slot3_fn_high: u32 = 0;
var slot3_fc: [3]u32 = .{ 0, 0, 0 };
var slot3_kcode: [3]u32 = .{ 0, 0, 0 };
var slot3_block_fnum: [3]u32 = .{ 0, 0, 0 };
var pan: [12]u32 = @splat(0);
var eg_cnt: u32 = 0;
var eg_timer: u32 = 0;
var eg_timer_add: u32 = 0;
const EG_TIMER_OVERFLOW: u32 = 3 * (1 << 16);
var fn_table: [4096]u32 = undefined;
var fn_max: u32 = 0;
var lfo_cnt: u32 = 0;
var lfo_inc: u32 = 0;
var lfo_freq: [8]u32 = undefined;
var detune: [8][32]i32 = undefined;
var freqbase: f64 = 1.0;

var wires: [4]i32 = @splat(0);
var out_fm: [8]i32 = @splat(0);
var out_adpcm: [4]i32 = @splat(0);
var out_delta: [4]i32 = @splat(0);
var lfo_am: u32 = 0;
var lfo_pm: i32 = 0;

pub var timer_due: [2]i64 = .{ NO_TIMER, NO_TIMER };
pub var irq_handler: *const fn (bool) void = default_irq;
var now_time: i64 = 0;

fn default_irq(_: bool) void {}

const Ssg = struct {
    latch: u32 = 0,
    regs: [16]u8 = @splat(0),
    last_enable: i32 = -1,
    period_a: i32 = 0,
    period_b: i32 = 0,
    period_c: i32 = 0,
    period_n: i32 = 0,
    period_e: i32 = 0,
    count_a: i32 = 0,
    count_b: i32 = 0,
    count_c: i32 = 0,
    count_n: i32 = 0,
    count_e: i32 = 0,
    vol_a: u32 = 0,
    vol_b: u32 = 0,
    vol_c: u32 = 0,
    vol_e: u32 = 0,
    envelope_a: u8 = 0,
    envelope_b: u8 = 0,
    envelope_c: u8 = 0,
    output_a: u8 = 0,
    output_b: u8 = 0,
    output_c: u8 = 0,
    output_n: u8 = 0,
    count_env: i32 = 0,
    hold: u8 = 0,
    alternate: u8 = 0,
    attack: u8 = 0,
    holding: u8 = 0,
    rng: i32 = 1,
    update_step: i32 = 0,
    update_step_n: i32 = 0,
    vol_table: [32]u32 = @splat(0),
};

var ssg: Ssg = .{};
const SSG_STEP: i32 = 0x8000;

fn limit(value: i32, high: i32, low: i32) i32 {
    if (value > high) {
        return high;
    }
    if (value < low) {
        return low;
    }
    return value;
}

fn init_tables() void {
    if (tables_ready) {
        return;
    }
    tables_ready = true;
    for (0..TL_RES_LEN) |x| {
        const exponent = (@as(f64, @floatFromInt(x)) + 1.0) * (0.125 / 4.0) / 8.0;
        var m: f64 = 65536.0 / std.math.pow(f64, 2.0, exponent);
        m = @floor(m);
        var n: i32 = @intFromFloat(m);
        n = n >> 4;
        if ((n & 1) != 0) {
            n = (n >> 1) + 1;
        } else {
            n = n >> 1;
        }
        n = n << 2;
        tl_tab[x * 2] = n;
        tl_tab[x * 2 + 1] = -n;
        for (1..13) |i| {
            tl_tab[x * 2 + i * 2 * TL_RES_LEN] = tl_tab[x * 2] >> @as(u5, @intCast(i));
            tl_tab[x * 2 + 1 + i * 2 * TL_RES_LEN] = -tl_tab[x * 2 + i * 2 * TL_RES_LEN];
        }
    }
    for (0..SIN_LEN) |i| {
        const angle = (@as(f64, @floatFromInt(i * 2 + 1))) * std.math.pi / @as(f64, @floatFromInt(SIN_LEN));
        const m = @sin(angle);
        var o: f64 = 0;
        if (m > 0.0) {
            o = 8.0 * @log(1.0 / m) / @log(2.0);
        } else {
            o = 8.0 * @log(-1.0 / m) / @log(2.0);
        }
        o = o / (0.125 / 4.0);
        var n: i32 = @intFromFloat(2.0 * o);
        if ((n & 1) != 0) {
            n = (n >> 1) + 1;
        } else {
            n = n >> 1;
        }
        var sign: i32 = 1;
        if (m >= 0.0) {
            sign = 0;
        }
        sin_tab[i] = @intCast(n * 2 + sign);
    }
    for (0..8) |depth| {
        for (0..128) |fnum| {
            for (0..8) |step| {
                var value: i32 = 0;
                for (0..7) |bit| {
                    if ((fnum & (@as(usize, 1) << @as(u6, @intCast(bit)))) != 0) {
                        value = value + tables.lfo_pm_output[(bit * 8 + depth) * 8 + step];
                    }
                }
                lfo_pm_table[fnum * 32 * 8 + depth * 32 + step] = value;
                lfo_pm_table[fnum * 32 * 8 + depth * 32 + (step ^ 7) + 8] = value;
                lfo_pm_table[fnum * 32 * 8 + depth * 32 + step + 16] = -value;
                lfo_pm_table[fnum * 32 * 8 + depth * 32 + (step ^ 7) + 24] = -value;
            }
        }
    }
    for (0..49) |step| {
        for (0..16) |nibble| {
            const value: i32 = @divTrunc((2 * @as(i32, @intCast(nibble & 7)) + 1) * adpcma_steps[step], 8);
            if ((nibble & 8) != 0) {
                adpcma_table[step * 16 + nibble] = -value;
            } else {
                adpcma_table[step * 16 + nibble] = value;
            }
        }
    }
}

fn set_prescaler() void {
    freqbase = (@as(f64, @floatFromInt(CLOCK)) / @as(f64, @floatFromInt(SAMPLE_RATE))) / 144.0;
    eg_timer_add = @intFromFloat(@as(f64, @floatFromInt(1 << 16)) * freqbase);
    ssg_set_clock(@divTrunc(CLOCK * 2, 8));
    for (0..4) |d| {
        for (0..32) |i| {
            const rate: f64 = @as(f64, @floatFromInt(tables.detune_table[d * 32 + i])) * @as(f64, @floatFromInt(SIN_LEN)) * freqbase * @as(f64, @floatFromInt(1 << 16)) / @as(f64, @floatFromInt(1 << 20));
            detune[d][i] = @intFromFloat(rate);
            detune[d + 4][i] = -detune[d][i];
        }
    }
    for (0..4096) |i| {
        fn_table[i] = @intFromFloat(@as(f64, @floatFromInt(i)) * 32.0 * freqbase * @as(f64, @floatFromInt(1 << 6)));
    }
    fn_max = @intFromFloat(@as(f64, @floatFromInt(0x20000)) * freqbase * @as(f64, @floatFromInt(1 << 6)));
    for (0..8) |i| {
        lfo_freq[i] = @intFromFloat((1.0 / @as(f64, @floatFromInt(tables.lfo_samples_per_step[i]))) * @as(f64, @floatFromInt(1 << 24)) * freqbase);
    }
}

fn status_set(flag: u8) void {
    status = status | flag;
    if (!irq_line and (status & irq_mask) != 0) {
        irq_line = true;
        irq_handler(true);
    }
}

fn status_reset(flag: u8) void {
    status = status & ~flag;
    if (irq_line and (status & irq_mask) == 0) {
        irq_line = false;
        irq_handler(false);
    }
}

fn irq_mask_set(flag: u8) void {
    irq_mask = flag;
    status_set(0);
    status_reset(0);
}

fn timer_schedule(timer: usize, count: i32, base: i64) void {
    if (count == 0) {
        timer_due[timer] = NO_TIMER;
    } else {
        timer_due[timer] = base + @as(i64, count) * CYCLES_PER_TICK;
    }
}

fn set_timers(value: u32) void {
    mode = value;
    if ((value & 0x20) != 0) {
        status_reset(0x02);
    }
    if ((value & 0x10) != 0) {
        status_reset(0x01);
    }
    if ((value & 0x02) != 0) {
        if (timer_b_count == 0) {
            timer_b_count = @intCast((256 - timer_b) << 4);
            timer_schedule(1, timer_b_count, now_time);
        }
    } else if (timer_b_count != 0) {
        timer_b_count = 0;
        timer_schedule(1, 0, now_time);
    }
    if ((value & 0x01) != 0) {
        if (timer_a_count == 0) {
            timer_a_count = 1024 - timer_a;
            timer_schedule(0, timer_a_count, now_time);
        }
    } else if (timer_a_count != 0) {
        timer_a_count = 0;
        timer_schedule(0, 0, now_time);
    }
}

fn key_on(channel: *Channel, slot_index: usize) void {
    const slot = &channel.slots[slot_index];
    if (slot.key == 0) {
        slot.key = 1;
        slot.phase = 0;
        slot.ssgn = (slot.ssg & 0x04) >> 1;
        slot.state = EG_ATT;
    }
}

fn key_off(channel: *Channel, slot_index: usize) void {
    const slot = &channel.slots[slot_index];
    if (slot.key != 0) {
        slot.key = 0;
        if (slot.state > EG_REL) {
            slot.state = EG_REL;
        }
    }
}

fn setup_connection(channel: *Channel) void {
    switch (channel.algo) {
        0 => {
            channel.connect1 = WIRE_C1;
            channel.connect2 = WIRE_MEM;
            channel.connect3 = WIRE_C2;
            channel.mem_connect = WIRE_M2;
        },
        1 => {
            channel.connect1 = WIRE_MEM;
            channel.connect2 = WIRE_MEM;
            channel.connect3 = WIRE_C2;
            channel.mem_connect = WIRE_M2;
        },
        2 => {
            channel.connect1 = WIRE_C2;
            channel.connect2 = WIRE_MEM;
            channel.connect3 = WIRE_C2;
            channel.mem_connect = WIRE_M2;
        },
        3 => {
            channel.connect1 = WIRE_C1;
            channel.connect2 = WIRE_MEM;
            channel.connect3 = WIRE_C2;
            channel.mem_connect = WIRE_C2;
        },
        4 => {
            channel.connect1 = WIRE_C1;
            channel.connect2 = WIRE_CARRIER;
            channel.connect3 = WIRE_C2;
            channel.mem_connect = WIRE_MEM;
        },
        5 => {
            channel.connect1 = WIRE_NONE;
            channel.connect2 = WIRE_CARRIER;
            channel.connect3 = WIRE_CARRIER;
            channel.mem_connect = WIRE_M2;
        },
        6 => {
            channel.connect1 = WIRE_C1;
            channel.connect2 = WIRE_CARRIER;
            channel.connect3 = WIRE_CARRIER;
            channel.mem_connect = WIRE_MEM;
        },
        else => {
            channel.connect1 = WIRE_CARRIER;
            channel.connect2 = WIRE_CARRIER;
            channel.connect3 = WIRE_CARRIER;
            channel.mem_connect = WIRE_MEM;
        },
    }
    channel.connect4 = WIRE_CARRIER;
}

fn add_wire(channel_number: usize, wire: u8, value: i32) void {
    if (wire == WIRE_CARRIER) {
        out_fm[channel_number] = out_fm[channel_number] +% value;
    } else {
        wires[wire] = wires[wire] +% value;
    }
}

fn set_det_mul(channel: *Channel, slot: *Slot, value: u32) void {
    if ((value & 0x0F) != 0) {
        slot.mul = (value & 0x0F) * 2;
    } else {
        slot.mul = 1;
    }
    slot.dt_row = (value >> 4) & 7;
    channel.slots[SLOT1].incr = -1;
}

fn set_tl(slot: *Slot, value: u32) void {
    slot.tl = (value & 0x7F) << (ENV_BITS - 7);
}

fn set_ar_ksr(channel: *Channel, slot: *Slot, value: u32) void {
    const old_ksr = slot.ksr_shift;
    if ((value & 0x1F) != 0) {
        slot.ar = 32 + ((value & 0x1F) << 1);
    } else {
        slot.ar = 0;
    }
    slot.ksr_shift = 3 - (value >> 6);
    if (slot.ksr_shift != old_ksr) {
        channel.slots[SLOT1].incr = -1;
    }
    if (slot.ar + slot.ksr < 32 + 62) {
        slot.eg_sh_ar = @intCast(tables.eg_rate_shift[slot.ar + slot.ksr]);
        slot.eg_sel_ar = tables.eg_rate_select[slot.ar + slot.ksr];
    } else {
        slot.eg_sh_ar = 0;
        slot.eg_sel_ar = 17 * RATE_STEPS;
    }
}

fn set_dr(slot: *Slot, value: u32) void {
    if ((value & 0x1F) != 0) {
        slot.d1r = 32 + ((value & 0x1F) << 1);
    } else {
        slot.d1r = 0;
    }
    slot.eg_sh_d1r = @intCast(tables.eg_rate_shift[slot.d1r + slot.ksr]);
    slot.eg_sel_d1r = tables.eg_rate_select[slot.d1r + slot.ksr];
}

fn set_sr(slot: *Slot, value: u32) void {
    if ((value & 0x1F) != 0) {
        slot.d2r = 32 + ((value & 0x1F) << 1);
    } else {
        slot.d2r = 0;
    }
    slot.eg_sh_d2r = @intCast(tables.eg_rate_shift[slot.d2r + slot.ksr]);
    slot.eg_sel_d2r = tables.eg_rate_select[slot.d2r + slot.ksr];
}

fn set_sl_rr(slot: *Slot, value: u32) void {
    slot.sl = sl_table[value >> 4];
    slot.rr = 34 + ((value & 0x0F) << 2);
    slot.eg_sh_rr = @intCast(tables.eg_rate_shift[slot.rr + slot.ksr]);
    slot.eg_sel_rr = tables.eg_rate_select[slot.rr + slot.ksr];
}

fn op_calc(phase: u32, env: u32, pm: i32) i32 {
    const shifted: i32 = @bitCast((phase & ~FREQ_MASK) +% @as(u32, @bitCast(pm << 15)));
    const index: u32 = @as(u32, @bitCast(shifted >> FREQ_SH)) & SIN_MASK;
    const p: u32 = (env << 3) + sin_tab[index];
    if (p >= TL_TAB_LEN) {
        return 0;
    }
    return tl_tab[p];
}

fn op_calc1(phase: u32, env: u32, pm: i32) i32 {
    const shifted: i32 = @bitCast((phase & ~FREQ_MASK) +% @as(u32, @bitCast(pm)));
    const index: u32 = @as(u32, @bitCast(shifted >> FREQ_SH)) & SIN_MASK;
    const p: u32 = (env << 3) + sin_tab[index];
    if (p >= TL_TAB_LEN) {
        return 0;
    }
    return tl_tab[p];
}

fn advance_lfo() void {
    if (lfo_inc != 0) {
        lfo_cnt = lfo_cnt +% lfo_inc;
        var position: u32 = (lfo_cnt >> LFO_SH) & 127;
        if (position < 64) {
            lfo_am = (position & 63) * 2;
        } else {
            lfo_am = 126 - ((position & 63) * 2);
        }
        position = position >> 2;
        lfo_pm = @intCast(position);
    } else {
        lfo_am = 0;
        lfo_pm = 0;
    }
}

fn eg_increment(selector: u32, shift: u5) i32 {
    return tables.eg_inc[selector + ((eg_cnt >> shift) & 7)];
}

fn advance_eg_channel(channel: *Channel) void {
    for (0..4) |index| {
        const slot = &channel.slots[index];
        var swap_flag: u8 = 0;
        switch (slot.state) {
            EG_ATT => {
                if ((eg_cnt & ((@as(u32, 1) << slot.eg_sh_ar) - 1)) == 0) {
                    slot.volume = slot.volume +% ((~slot.volume *% eg_increment(slot.eg_sel_ar, slot.eg_sh_ar)) >> 4);
                    if (slot.volume <= MIN_ATT_INDEX) {
                        slot.volume = MIN_ATT_INDEX;
                        slot.state = EG_DEC;
                    }
                }
            },
            EG_DEC => {
                if ((slot.ssg & 0x08) != 0) {
                    if ((eg_cnt & ((@as(u32, 1) << slot.eg_sh_d1r) - 1)) == 0) {
                        slot.volume = slot.volume + 4 * eg_increment(slot.eg_sel_d1r, slot.eg_sh_d1r);
                        if (slot.volume >= @as(i32, @intCast(slot.sl))) {
                            slot.state = EG_SUS;
                        }
                    }
                } else if ((eg_cnt & ((@as(u32, 1) << slot.eg_sh_d1r) - 1)) == 0) {
                    slot.volume = slot.volume + eg_increment(slot.eg_sel_d1r, slot.eg_sh_d1r);
                    if (slot.volume >= @as(i32, @intCast(slot.sl))) {
                        slot.state = EG_SUS;
                    }
                }
            },
            EG_SUS => {
                if ((slot.ssg & 0x08) != 0) {
                    if ((eg_cnt & ((@as(u32, 1) << slot.eg_sh_d2r) - 1)) == 0) {
                        slot.volume = slot.volume + 4 * eg_increment(slot.eg_sel_d2r, slot.eg_sh_d2r);
                        if (slot.volume >= @as(i32, @intCast(ENV_QUIET))) {
                            slot.volume = MAX_ATT_INDEX;
                            if ((slot.ssg & 0x01) != 0) {
                                if ((slot.ssgn & 1) == 0) {
                                    swap_flag = (slot.ssg & 0x02) | 1;
                                }
                            } else {
                                slot.phase = 0;
                                slot.volume = 511;
                                slot.state = EG_ATT;
                                swap_flag = slot.ssg & 0x02;
                            }
                        }
                    }
                } else if ((eg_cnt & ((@as(u32, 1) << slot.eg_sh_d2r) - 1)) == 0) {
                    slot.volume = slot.volume + eg_increment(slot.eg_sel_d2r, slot.eg_sh_d2r);
                    if (slot.volume >= MAX_ATT_INDEX) {
                        slot.volume = MAX_ATT_INDEX;
                    }
                }
            },
            EG_REL => {
                if ((eg_cnt & ((@as(u32, 1) << slot.eg_sh_rr) - 1)) == 0) {
                    if ((slot.ssg & 0x08) != 0) {
                        slot.volume = slot.volume + 4 * eg_increment(slot.eg_sel_rr, slot.eg_sh_rr);
                    } else {
                        slot.volume = slot.volume + eg_increment(slot.eg_sel_rr, slot.eg_sh_rr);
                    }
                    if (slot.volume >= MAX_ATT_INDEX) {
                        slot.volume = MAX_ATT_INDEX;
                        slot.state = EG_OFF;
                    }
                }
            },
            else => {},
        }
        var out: u32 = @bitCast(slot.volume);
        if ((slot.ssg & 0x08) != 0 and (slot.ssgn & 2) != 0 and slot.state > EG_REL) {
            out = out ^ @as(u32, @intCast(MAX_ATT_INDEX));
        }
        slot.vol_out = out +% slot.tl;
        slot.ssgn = slot.ssgn ^ swap_flag;
    }
}

fn volume_calc(slot: *const Slot, am: u32) u32 {
    return slot.vol_out +% (am & slot.am_mask);
}

fn update_phase_lfo_slot(slot: *Slot, pms: i32, block_fnum_in: u32) void {
    const fnum_lfo: u32 = ((block_fnum_in & 0x7F0) >> 4) * 32 * 8;
    const offset = lfo_pm_table[@intCast(@as(i32, @intCast(fnum_lfo)) + pms + lfo_pm)];
    if (offset != 0) {
        const block_fnum = block_fnum_in *% 2 +% @as(u32, @bitCast(offset));
        const blk: u5 = @intCast((block_fnum & 0x7000) >> 12);
        const fnum = block_fnum & 0xFFF;
        const kc: usize = (@as(usize, blk) << 2) | tables.opn_key_table[fnum >> 8];
        var fc: i32 = @bitCast((fn_table[fnum] >> (7 - blk)) +% @as(u32, @bitCast(detune[slot.dt_row][kc])));
        if (fc < 0) {
            fc = fc +% @as(i32, @bitCast(fn_max));
        }
        slot.phase = slot.phase +% @as(u32, @bitCast((fc *% @as(i32, @intCast(slot.mul))) >> 1));
    } else {
        slot.phase = slot.phase +% @as(u32, @bitCast(slot.incr));
    }
}

fn update_phase_lfo_channel(channel: *Channel) void {
    const block_fnum_in = channel.block_fnum;
    const fnum_lfo: u32 = ((block_fnum_in & 0x7F0) >> 4) * 32 * 8;
    const offset = lfo_pm_table[@intCast(@as(i32, @intCast(fnum_lfo)) + channel.pms + lfo_pm)];
    if (offset != 0) {
        const block_fnum = block_fnum_in *% 2 +% @as(u32, @bitCast(offset));
        const blk: u5 = @intCast((block_fnum & 0x7000) >> 12);
        const fnum = block_fnum & 0xFFF;
        const kc: usize = (@as(usize, blk) << 2) | tables.opn_key_table[fnum >> 8];
        const fc: i32 = @bitCast(fn_table[fnum] >> (7 - blk));
        for (0..4) |index| {
            const slot = &channel.slots[index];
            var increment: i32 = fc +% detune[slot.dt_row][kc];
            if (increment < 0) {
                increment = increment +% @as(i32, @bitCast(fn_max));
            }
            slot.phase = slot.phase +% @as(u32, @bitCast((increment *% @as(i32, @intCast(slot.mul))) >> 1));
        }
    } else {
        for (0..4) |index| {
            channel.slots[index].phase = channel.slots[index].phase +% @as(u32, @bitCast(channel.slots[index].incr));
        }
    }
}

fn chan_calc(channel: *Channel, number: usize) void {
    const am: u32 = lfo_am >> channel.ams;
    wires = .{ 0, 0, 0, 0 };
    if (channel.mem_connect != WIRE_CARRIER) {
        wires[channel.mem_connect] = channel.mem_value;
    } else {
        out_fm[number] = channel.mem_value;
    }
    var eg_out = volume_calc(&channel.slots[SLOT1], am);
    {
        var out: i32 = channel.op1_out[0] +% channel.op1_out[1];
        channel.op1_out[0] = channel.op1_out[1];
        if (channel.connect1 == WIRE_NONE) {
            wires[WIRE_C1] = channel.op1_out[0];
            wires[WIRE_C2] = channel.op1_out[0];
            wires[WIRE_MEM] = channel.op1_out[0];
        } else {
            add_wire(number, channel.connect1, channel.op1_out[0]);
        }
        channel.op1_out[1] = 0;
        if (eg_out < ENV_QUIET) {
            if (channel.fb == 0) {
                out = 0;
            }
            channel.op1_out[1] = op_calc1(channel.slots[SLOT1].phase, eg_out, out << @as(u5, @intCast(channel.fb)));
        }
    }
    eg_out = volume_calc(&channel.slots[SLOT3], am);
    if (eg_out < ENV_QUIET) {
        add_wire(number, channel.connect3, op_calc(channel.slots[SLOT3].phase, eg_out, wires[WIRE_M2]));
    }
    eg_out = volume_calc(&channel.slots[SLOT2], am);
    if (eg_out < ENV_QUIET) {
        add_wire(number, channel.connect2, op_calc(channel.slots[SLOT2].phase, eg_out, wires[WIRE_C1]));
    }
    eg_out = volume_calc(&channel.slots[SLOT4], am);
    if (eg_out < ENV_QUIET) {
        add_wire(number, channel.connect4, op_calc(channel.slots[SLOT4].phase, eg_out, wires[WIRE_C2]));
    }
    channel.mem_value = wires[WIRE_MEM];
    if (channel.pms != 0) {
        if ((mode & 0xC0) != 0 and number == 2) {
            update_phase_lfo_slot(&channel.slots[SLOT1], channel.pms, slot3_block_fnum[1]);
            update_phase_lfo_slot(&channel.slots[SLOT2], channel.pms, slot3_block_fnum[2]);
            update_phase_lfo_slot(&channel.slots[SLOT3], channel.pms, slot3_block_fnum[0]);
            update_phase_lfo_slot(&channel.slots[SLOT4], channel.pms, channel.block_fnum);
        } else {
            update_phase_lfo_channel(channel);
        }
    } else {
        for (0..4) |index| {
            channel.slots[index].phase = channel.slots[index].phase +% @as(u32, @bitCast(channel.slots[index].incr));
        }
    }
}

fn refresh_fc_eg_slot(slot: *Slot, fc_in: u32, kc: u32) void {
    const ksr = kc >> @as(u5, @intCast(slot.ksr_shift));
    var fc: i32 = @bitCast(fc_in +% @as(u32, @bitCast(detune[slot.dt_row][kc])));
    if (fc < 0) {
        fc = fc +% @as(i32, @bitCast(fn_max));
    }
    slot.incr = (fc *% @as(i32, @intCast(slot.mul))) >> 1;
    if (slot.ksr != ksr) {
        slot.ksr = ksr;
        if (slot.ar + slot.ksr < 32 + 62) {
            slot.eg_sh_ar = @intCast(tables.eg_rate_shift[slot.ar + slot.ksr]);
            slot.eg_sel_ar = tables.eg_rate_select[slot.ar + slot.ksr];
        } else {
            slot.eg_sh_ar = 0;
            slot.eg_sel_ar = 17 * RATE_STEPS;
        }
        slot.eg_sh_d1r = @intCast(tables.eg_rate_shift[slot.d1r + slot.ksr]);
        slot.eg_sh_d2r = @intCast(tables.eg_rate_shift[slot.d2r + slot.ksr]);
        slot.eg_sh_rr = @intCast(tables.eg_rate_shift[slot.rr + slot.ksr]);
        slot.eg_sel_d1r = tables.eg_rate_select[slot.d1r + slot.ksr];
        slot.eg_sel_d2r = tables.eg_rate_select[slot.d2r + slot.ksr];
        slot.eg_sel_rr = tables.eg_rate_select[slot.rr + slot.ksr];
    }
}

fn refresh_fc_eg_chan(channel: *Channel) void {
    if (channel.slots[SLOT1].incr == -1) {
        refresh_fc_eg_slot(&channel.slots[SLOT1], channel.fc, channel.kcode);
        refresh_fc_eg_slot(&channel.slots[SLOT2], channel.fc, channel.kcode);
        refresh_fc_eg_slot(&channel.slots[SLOT3], channel.fc, channel.kcode);
        refresh_fc_eg_slot(&channel.slots[SLOT4], channel.fc, channel.kcode);
    }
}

fn csm_key_control(channel: *Channel) void {
    for (0..4) |index| {
        if (channel.slots[index].key == 0) {
            key_on(channel, index);
            key_off(channel, index);
        }
    }
}

fn write_mode(register: u32, value: u32) void {
    switch (register) {
        0x22 => {
            if ((value & 0x08) != 0) {
                lfo_inc = lfo_freq[value & 7];
            } else {
                lfo_inc = 0;
            }
        },
        0x24 => timer_a = (timer_a & 0x03) | @as(i32, @intCast(value << 2)),
        0x25 => timer_a = (timer_a & 0x3FC) | @as(i32, @intCast(value & 3)),
        0x26 => timer_b = value,
        0x27 => set_timers(value),
        0x28 => {
            var c: usize = value & 0x03;
            if (c == 3) {
                return;
            }
            if ((value & 0x04) != 0) {
                c = c + 3;
            }
            const channel = &channels[c];
            const bits = [4]u32{ 0x10, 0x20, 0x40, 0x80 };
            const slot_of_bit = [4]usize{ SLOT1, SLOT2, SLOT3, SLOT4 };
            for (0..4) |bit| {
                if ((value & bits[bit]) != 0) {
                    key_on(channel, slot_of_bit[bit]);
                } else {
                    key_off(channel, slot_of_bit[bit]);
                }
            }
        },
        else => {},
    }
}

fn write_register(register: u32, value: u32) void {
    var c: usize = register & 3;
    if (c == 3) {
        return;
    }
    if (register >= 0x100) {
        c = c + 3;
    }
    const channel = &channels[c];
    const slot = &channel.slots[(register >> 2) & 3];
    switch (register & 0xF0) {
        0x30 => set_det_mul(channel, slot, value),
        0x40 => set_tl(slot, value),
        0x50 => set_ar_ksr(channel, slot, value),
        0x60 => {
            set_dr(slot, value);
            if ((value & 0x80) != 0) {
                slot.am_mask = 0xFFFFFFFF;
            } else {
                slot.am_mask = 0;
            }
        },
        0x70 => set_sr(slot, value),
        0x80 => set_sl_rr(slot, value),
        0x90 => {
            slot.ssg = @intCast(value & 0x0F);
            slot.ssgn = @intCast((value & 0x04) >> 1);
        },
        0xA0 => switch ((register >> 2) & 3) {
            0 => {
                const fnum = ((fn_high & 7) << 8) + value;
                const blk: u5 = @intCast(fn_high >> 3);
                channel.kcode = (@as(u32, blk) << 2) | tables.opn_key_table[fnum >> 7];
                channel.fc = fn_table[fnum * 2] >> (7 - blk);
                channel.block_fnum = (@as(u32, blk) << 11) | fnum;
                channel.slots[SLOT1].incr = -1;
            },
            1 => fn_high = value & 0x3F,
            2 => {
                if (register < 0x100) {
                    const fnum = ((slot3_fn_high & 7) << 8) + value;
                    const blk: u5 = @intCast(slot3_fn_high >> 3);
                    slot3_kcode[c] = (@as(u32, blk) << 2) | tables.opn_key_table[fnum >> 7];
                    slot3_fc[c] = fn_table[fnum * 2] >> (7 - blk);
                    slot3_block_fnum[c] = (@as(u32, blk) << 11) | fnum;
                    channels[2].slots[SLOT1].incr = -1;
                }
            },
            else => {
                if (register < 0x100) {
                    slot3_fn_high = value & 0x3F;
                }
            },
        },
        0xB0 => switch ((register >> 2) & 3) {
            0 => {
                const feedback = (value >> 3) & 7;
                channel.algo = @intCast(value & 7);
                if (feedback != 0) {
                    channel.fb = feedback + 6;
                } else {
                    channel.fb = 0;
                }
                setup_connection(channel);
            },
            1 => {
                channel.pms = @intCast((value & 7) * 32);
                channel.ams = tables.lfo_ams_shift[(value >> 4) & 3];
                if ((value & 0x80) != 0) {
                    pan[c * 2] = 0xFFFFFFFF;
                } else {
                    pan[c * 2] = 0;
                }
                if ((value & 0x40) != 0) {
                    pan[c * 2 + 1] = 0xFFFFFFFF;
                } else {
                    pan[c * 2 + 1] = 0;
                }
            },
            else => {},
        },
        else => {},
    }
}

fn adpcma_volume(c: usize) void {
    const volume = adpcm_total_level + adpcm[c].il;
    if (volume >= 63) {
        adpcm[c].vol_mul = 0;
        adpcm[c].vol_shift = 0;
    } else {
        adpcm[c].vol_mul = 15 - (volume & 7);
        adpcm[c].vol_shift = @intCast(1 + (volume >> 3));
    }
    adpcm[c].out = ((adpcm[c].acc * adpcm[c].vol_mul) >> adpcm[c].vol_shift) & ~@as(i32, 3);
}

fn adpcma_step() u32 {
    const value: f32 = @as(f32, @floatFromInt(1 << 16)) * @as(f32, @floatCast(freqbase)) / 3.0;
    return @intFromFloat(value);
}

fn write_adpcma(register: u32, value: u32) void {
    adpcm_registers[register] = value & 0xFF;
    switch (register) {
        0x00 => {
            if ((value & 0x80) == 0) {
                for (0..6) |c| {
                    if (((value >> @as(u5, @intCast(c))) & 1) != 0) {
                        adpcm[c].step = adpcma_step();
                        adpcm[c].now_addr = adpcm[c].start << 1;
                        adpcm[c].now_step = 0;
                        adpcm[c].acc = 0;
                        adpcm[c].adpcm_step = 0;
                        adpcm[c].out = 0;
                        adpcm[c].flag = true;
                        if (pcm_a.len == 0 or adpcm[c].start >= pcm_a.len) {
                            adpcm[c].flag = false;
                        }
                    }
                }
            } else {
                for (0..6) |c| {
                    if (((value >> @as(u5, @intCast(c))) & 1) != 0) {
                        adpcm[c].flag = false;
                    }
                }
            }
        },
        0x01 => {
            adpcm_total_level = @intCast((value & 0x3F) ^ 0x3F);
            for (0..6) |c| {
                adpcma_volume(c);
            }
        },
        else => {
            const c = register & 7;
            if (c >= 6) {
                return;
            }
            switch (register & 0x38) {
                0x08 => {
                    adpcm[c].il = @intCast((value & 0x1F) ^ 0x1F);
                    adpcm[c].pan = (value >> 6) & 3;
                    adpcma_volume(c);
                },
                0x10, 0x18 => {
                    adpcm[c].start = (adpcm_registers[0x18 + c] * 0x100 | adpcm_registers[0x10 + c]) << ADPCMA_ADDRESS_SHIFT;
                    if (pcm_a.len > 0x1000000 and adpcm_registers[0x08 + c] >= 0xF0) {
                        adpcm[c].start = adpcm[c].start + 0x1000000;
                    }
                },
                0x20, 0x28 => {
                    adpcm[c].end = (adpcm_registers[0x28 + c] * 0x100 | adpcm_registers[0x20 + c]) << ADPCMA_ADDRESS_SHIFT;
                    adpcm[c].end = adpcm[c].end + (1 << ADPCMA_ADDRESS_SHIFT) - 1;
                    if (pcm_a.len > 0x1000000 and adpcm_registers[0x08 + c] >= 0xF0) {
                        adpcm[c].end = adpcm[c].end + 0x1000000;
                    }
                },
                else => {},
            }
        },
    }
}

fn adpcma_calc(c: usize) void {
    const channel = &adpcm[c];
    channel.now_step = channel.now_step +% channel.step;
    if (channel.now_step >= (1 << ADPCM_SHIFT)) {
        var steps = channel.now_step >> ADPCM_SHIFT;
        channel.now_step = channel.now_step & ((1 << ADPCM_SHIFT) - 1);
        for (0..1 << 20) |_| {
            if ((channel.now_addr & ((1 << 21) - 1)) == ((channel.end << 1) & ((1 << 21) - 1))) {
                channel.flag = false;
                adpcm_end_flags = adpcm_end_flags | channel.flag_mask;
                return;
            }
            var data: u32 = 0;
            if ((channel.now_addr & 1) != 0) {
                data = channel.now_data & 0x0F;
            } else {
                const position = channel.now_addr >> 1;
                channel.now_data = if (position < pcm_a.len) pcm_a[position] else 0;
                data = (channel.now_data >> 4) & 0x0F;
            }
            channel.now_addr = channel.now_addr +% 1;
            channel.acc = channel.acc + adpcma_table[@as(usize, @intCast(channel.adpcm_step)) + data];
            if ((channel.acc & ~@as(i32, 0x7FF)) != 0) {
                channel.acc = channel.acc | ~@as(i32, 0xFFF);
            } else {
                channel.acc = channel.acc & 0xFFF;
            }
            channel.adpcm_step = channel.adpcm_step + adpcma_step_increment[data & 7];
            channel.adpcm_step = limit(channel.adpcm_step, 48 * 16, 0);
            steps = steps - 1;
            if (steps == 0) {
                break;
            }
        }
        channel.out = ((channel.acc * channel.vol_mul) >> channel.vol_shift) & ~@as(i32, 3);
    }
    out_adpcm[channel.pan] = out_adpcm[channel.pan] + channel.out;
}

fn deltat_write(register: u32, value_in: u32) void {
    if (register >= 0x10) {
        return;
    }
    var value = value_in;
    delta_t.reg[register] = @intCast(value & 0xFF);
    switch (register) {
        0x00 => {
            value = value | 0x20;
            delta_t.portstate = @intCast(value & (0x80 | 0x40 | 0x20 | 0x10 | 0x01));
            if ((delta_t.portstate & 0x80) != 0) {
                delta_t.pcm_busy = true;
                delta_t.now_step = 0;
                delta_t.acc = 0;
                delta_t.prev_acc = 0;
                delta_t.adpcml = 0;
                delta_t.adpcmd = DELTA_DEFAULT;
                delta_t.now_data = 0;
            }
            if ((delta_t.portstate & 0x20) != 0) {
                delta_t.now_addr = delta_t.start << 1;
                delta_t.memread = 2;
                if (pcm_b.len == 0) {
                    delta_t.portstate = 0;
                    delta_t.pcm_busy = false;
                } else {
                    if (delta_t.end >= pcm_b.len) {
                        delta_t.end = @intCast(pcm_b.len - 1);
                    }
                    if (delta_t.start >= pcm_b.len) {
                        delta_t.portstate = 0;
                        delta_t.pcm_busy = false;
                    }
                }
            } else {
                delta_t.now_addr = 0;
            }
            if ((delta_t.portstate & 0x01) != 0) {
                delta_t.portstate = 0;
                delta_t.pcm_busy = false;
            }
        },
        0x01 => {
            value = value | 0x01;
            delta_t.pan = (value >> 6) & 3;
            if ((delta_t.control2 & 3) != (value & 3)) {
                const shifts = [4]u5{ 3, 0, 0, 0 };
                if (delta_t.dram_shift != shifts[value & 3]) {
                    delta_t.dram_shift = shifts[value & 3];
                    const shift: u5 = delta_t.portshift - delta_t.dram_shift;
                    delta_t.start = (@as(u32, delta_t.reg[3]) * 0x100 | delta_t.reg[2]) << shift;
                    delta_t.end = (@as(u32, delta_t.reg[5]) * 0x100 | delta_t.reg[4]) << shift;
                    delta_t.end = delta_t.end + (@as(u32, 1) << shift) - 1;
                    delta_t.limit = (@as(u32, delta_t.reg[13]) * 0x100 | delta_t.reg[12]) << shift;
                }
            }
            delta_t.control2 = @intCast(value & 0xFF);
        },
        0x02, 0x03 => {
            delta_t.start = (@as(u32, delta_t.reg[3]) * 0x100 | delta_t.reg[2]) << (delta_t.portshift - delta_t.dram_shift);
        },
        0x04, 0x05 => {
            const shift: u5 = delta_t.portshift - delta_t.dram_shift;
            delta_t.end = (@as(u32, delta_t.reg[5]) * 0x100 | delta_t.reg[4]) << shift;
            delta_t.end = delta_t.end + (@as(u32, 1) << shift) - 1;
        },
        0x08 => {
            if ((delta_t.portstate & 0xE0) == 0x60) {
                if (delta_t.memread != 0) {
                    delta_t.now_addr = delta_t.start << 1;
                    delta_t.memread = 0;
                }
            }
        },
        0x09, 0x0A => {
            delta_t.delta = @as(u32, delta_t.reg[10]) * 0x100 | delta_t.reg[9];
            delta_t.step = @intFromFloat(@as(f64, @floatFromInt(delta_t.delta)) * freqbase);
        },
        0x0B => {
            const old_volume = delta_t.volume;
            delta_t.volume = @divTrunc(@as(i32, @intCast(value & 0xFF)) * ((1 << 23) / 256), 32768);
            if (old_volume != 0) {
                const scaled = @as(f64, @floatFromInt(delta_t.adpcml)) / @as(f64, @floatFromInt(old_volume)) * @as(f64, @floatFromInt(delta_t.volume));
                delta_t.adpcml = @intFromFloat(scaled);
            }
        },
        0x0C, 0x0D => {
            delta_t.limit = (@as(u32, delta_t.reg[13]) * 0x100 | delta_t.reg[12]) << (delta_t.portshift - delta_t.dram_shift);
        },
        else => {},
    }
}

fn deltat_reset() void {
    delta_t = .{};
    delta_t.limit = 0xFFFFFFFF;
    delta_t.adpcmd = 127;
    delta_t.portstate = 0x20;
    delta_t.control2 = 0x01;
    delta_t.dram_shift = 3;
    delta_t.dram_shift = 0;
    delta_t.pan = 3;
}

fn deltat_calc() void {
    if ((delta_t.portstate & 0xE0) != 0xA0) {
        return;
    }
    delta_t.now_step = delta_t.now_step +% delta_t.step;
    if (delta_t.now_step >= (1 << 16)) {
        var steps = delta_t.now_step >> 16;
        delta_t.now_step = delta_t.now_step & ((1 << 16) - 1);
        for (0..1 << 20) |_| {
            if (delta_t.now_addr == (delta_t.limit << 1)) {
                delta_t.now_addr = 0;
            }
            if (delta_t.now_addr >= (@as(u32, @intCast(pcm_b.len)) << 1)) {
                adpcm_end_flags = adpcm_end_flags | delta_t.eos_bit;
                delta_t.pcm_busy = false;
                delta_t.portstate = 0;
                delta_t.adpcml = 0;
                delta_t.prev_acc = 0;
                return;
            }
            if (delta_t.now_addr == (delta_t.end << 1)) {
                if ((delta_t.portstate & 0x10) != 0) {
                    delta_t.now_addr = delta_t.start << 1;
                    delta_t.acc = 0;
                    delta_t.adpcmd = DELTA_DEFAULT;
                    delta_t.prev_acc = 0;
                } else {
                    adpcm_end_flags = adpcm_end_flags | delta_t.eos_bit;
                    delta_t.pcm_busy = false;
                    delta_t.portstate = 0;
                    delta_t.adpcml = 0;
                    delta_t.prev_acc = 0;
                    return;
                }
            }
            var data: u32 = 0;
            if ((delta_t.now_addr & 1) != 0) {
                data = delta_t.now_data & 0x0F;
            } else {
                delta_t.now_data = pcm_b[delta_t.now_addr >> 1];
                data = delta_t.now_data >> 4;
            }
            delta_t.now_addr = (delta_t.now_addr + 1) & ((1 << 25) - 1);
            delta_t.prev_acc = delta_t.acc;
            delta_t.acc = delta_t.acc + @divTrunc(deltat_table_b1[data] * delta_t.adpcmd, 8);
            delta_t.acc = limit(delta_t.acc, DECODE_MAX, DECODE_MIN);
            delta_t.adpcmd = @divTrunc(delta_t.adpcmd * deltat_table_b2[data], 64);
            delta_t.adpcmd = limit(delta_t.adpcmd, DELTA_MAX, DELTA_MIN);
            steps = steps - 1;
            if (steps == 0) {
                break;
            }
        }
    }
    delta_t.adpcml = delta_t.prev_acc *% @as(i32, @intCast((1 << 16) - delta_t.now_step));
    delta_t.adpcml = delta_t.adpcml +% delta_t.acc *% @as(i32, @intCast(delta_t.now_step));
    delta_t.adpcml = (delta_t.adpcml >> 16) *% delta_t.volume;
    out_delta[delta_t.pan] = out_delta[delta_t.pan] +% delta_t.adpcml;
}

fn ssg_set_clock(clock: i32) void {
    const step = (@as(f64, @floatFromInt(SSG_STEP)) * @as(f64, @floatFromInt(SAMPLE_RATE)) * 8.0 + @as(f64, @floatFromInt(@divTrunc(clock, 2)))) / @as(f64, @floatFromInt(clock));
    ssg.update_step = @intFromFloat(step);
    const step_noise = (@as(f64, @floatFromInt(SSG_STEP)) * @as(f64, @floatFromInt(SAMPLE_RATE)) * 8.0 + @as(f64, @floatFromInt(@divTrunc(clock, 2)))) / @as(f64, @floatFromInt(@divTrunc(clock, 2)));
    ssg.update_step_n = @intFromFloat(step_noise);
}

fn ssg_build_table() void {
    var out: f64 = 32767.0;
    var i: usize = 31;
    for (0..31) |_| {
        ssg.vol_table[i] = @intFromFloat(out + 0.5);
        out = out / 1.188502227;
        i = i - 1;
    }
    ssg.vol_table[0] = 0;
}

fn ssg_write_register(r: u32, value: u32) void {
    const v: u8 = @intCast(value & 0xFF);
    ssg.regs[r] = v;
    switch (r) {
        0, 1 => {
            ssg.regs[1] = ssg.regs[1] & 0x0F;
            const old = ssg.period_a;
            ssg.period_a = (@as(i32, ssg.regs[0]) + 256 * @as(i32, ssg.regs[1])) * ssg.update_step;
            if (ssg.period_a == 0) {
                ssg.period_a = ssg.update_step;
            }
            ssg.count_a = ssg.count_a + ssg.period_a - old;
            if (ssg.count_a <= 0) {
                ssg.count_a = 1;
            }
        },
        2, 3 => {
            ssg.regs[3] = ssg.regs[3] & 0x0F;
            const old = ssg.period_b;
            ssg.period_b = (@as(i32, ssg.regs[2]) + 256 * @as(i32, ssg.regs[3])) * ssg.update_step;
            if (ssg.period_b == 0) {
                ssg.period_b = ssg.update_step;
            }
            ssg.count_b = ssg.count_b + ssg.period_b - old;
            if (ssg.count_b <= 0) {
                ssg.count_b = 1;
            }
        },
        4, 5 => {
            ssg.regs[5] = ssg.regs[5] & 0x0F;
            const old = ssg.period_c;
            ssg.period_c = (@as(i32, ssg.regs[4]) + 256 * @as(i32, ssg.regs[5])) * ssg.update_step;
            if (ssg.period_c == 0) {
                ssg.period_c = ssg.update_step;
            }
            ssg.count_c = ssg.count_c + ssg.period_c - old;
            if (ssg.count_c <= 0) {
                ssg.count_c = 1;
            }
        },
        6 => {
            ssg.regs[6] = ssg.regs[6] & 0x1F;
            const old = ssg.period_n;
            ssg.period_n = @as(i32, ssg.regs[6]) * ssg.update_step_n;
            if (ssg.period_n == 0) {
                ssg.period_n = ssg.update_step_n;
            }
            ssg.count_n = ssg.count_n + ssg.period_n - old;
            if (ssg.count_n <= 0) {
                ssg.count_n = 1;
            }
        },
        7 => ssg.last_enable = ssg.regs[7],
        8 => {
            ssg.regs[8] = ssg.regs[8] & 0x1F;
            ssg.envelope_a = ssg.regs[8] & 0x10;
            if (ssg.envelope_a != 0) {
                ssg.vol_a = ssg.vol_e;
            } else if (ssg.regs[8] != 0) {
                ssg.vol_a = ssg.vol_table[@as(usize, ssg.regs[8]) * 2 + 1];
            } else {
                ssg.vol_a = ssg.vol_table[0];
            }
        },
        9 => {
            ssg.regs[9] = ssg.regs[9] & 0x1F;
            ssg.envelope_b = ssg.regs[9] & 0x10;
            if (ssg.envelope_b != 0) {
                ssg.vol_b = ssg.vol_e;
            } else if (ssg.regs[9] != 0) {
                ssg.vol_b = ssg.vol_table[@as(usize, ssg.regs[9]) * 2 + 1];
            } else {
                ssg.vol_b = ssg.vol_table[0];
            }
        },
        10 => {
            ssg.regs[10] = ssg.regs[10] & 0x1F;
            ssg.envelope_c = ssg.regs[10] & 0x10;
            if (ssg.envelope_c != 0) {
                ssg.vol_c = ssg.vol_e;
            } else if (ssg.regs[10] != 0) {
                ssg.vol_c = ssg.vol_table[@as(usize, ssg.regs[10]) * 2 + 1];
            } else {
                ssg.vol_c = ssg.vol_table[0];
            }
        },
        11, 12 => {
            const old = ssg.period_e;
            ssg.period_e = (@as(i32, ssg.regs[11]) + 256 * @as(i32, ssg.regs[12])) * ssg.update_step;
            if (ssg.period_e == 0) {
                ssg.period_e = @divTrunc(ssg.update_step, 2);
            }
            ssg.count_e = ssg.count_e + ssg.period_e - old;
            if (ssg.count_e <= 0) {
                ssg.count_e = 1;
            }
        },
        13 => {
            ssg.regs[13] = ssg.regs[13] & 0x0F;
            if ((ssg.regs[13] & 0x04) != 0) {
                ssg.attack = 0x1F;
            } else {
                ssg.attack = 0;
            }
            if ((ssg.regs[13] & 0x08) == 0) {
                ssg.hold = 1;
                ssg.alternate = ssg.attack;
            } else {
                ssg.hold = ssg.regs[13] & 0x01;
                ssg.alternate = ssg.regs[13] & 0x02;
            }
            ssg.count_e = ssg.period_e;
            ssg.count_env = 0x1F;
            ssg.holding = 0;
            ssg.vol_e = ssg.vol_table[@as(usize, @intCast(ssg.count_env)) ^ ssg.attack];
            if (ssg.envelope_a != 0) {
                ssg.vol_a = ssg.vol_e;
            }
            if (ssg.envelope_b != 0) {
                ssg.vol_b = ssg.vol_e;
            }
            if (ssg.envelope_c != 0) {
                ssg.vol_c = ssg.vol_e;
            }
        },
        else => {},
    }
}

fn ssg_reset() void {
    ssg.latch = 0;
    ssg.rng = 1;
    ssg.output_a = 0;
    ssg.output_b = 0;
    ssg.output_c = 0;
    ssg.output_n = 0xFF;
    ssg.last_enable = -1;
    for (0..14) |r| {
        ssg_write_register(@intCast(r), 0);
    }
}

fn ssg_channel(count: *i32, period: i32, output: *u8, enabled: bool, volume_sum: *i32) void {
    if (enabled) {
        if (output.* != 0) {
            volume_sum.* = volume_sum.* + count.*;
        }
        count.* = count.* - SSG_STEP;
        for (0..64) |_| {
            if (count.* > 0) {
                break;
            }
            count.* = count.* + period;
            if (count.* > 0) {
                output.* = output.* ^ 1;
                if (output.* != 0) {
                    volume_sum.* = volume_sum.* + period;
                }
                break;
            }
            count.* = count.* + period;
            volume_sum.* = volume_sum.* + period;
        }
        if (output.* != 0) {
            volume_sum.* = volume_sum.* - count.*;
        }
    } else {
        count.* = count.* - SSG_STEP;
        for (0..64) |_| {
            if (count.* > 0) {
                break;
            }
            count.* = count.* + period;
            if (count.* > 0) {
                output.* = output.* ^ 1;
                break;
            }
            count.* = count.* + period;
        }
    }
}

fn ssg_update() i32 {
    const enable = ssg.regs[7];
    if ((enable & 0x01) != 0) {
        if (ssg.count_a <= SSG_STEP) {
            ssg.count_a = ssg.count_a + SSG_STEP;
        }
        ssg.output_a = 1;
    } else if (ssg.regs[8] == 0) {
        if (ssg.count_a <= SSG_STEP) {
            ssg.count_a = ssg.count_a + SSG_STEP;
        }
    }
    if ((enable & 0x02) != 0) {
        if (ssg.count_b <= SSG_STEP) {
            ssg.count_b = ssg.count_b + SSG_STEP;
        }
        ssg.output_b = 1;
    } else if (ssg.regs[9] == 0) {
        if (ssg.count_b <= SSG_STEP) {
            ssg.count_b = ssg.count_b + SSG_STEP;
        }
    }
    if ((enable & 0x04) != 0) {
        if (ssg.count_c <= SSG_STEP) {
            ssg.count_c = ssg.count_c + SSG_STEP;
        }
        ssg.output_c = 1;
    } else if (ssg.regs[10] == 0) {
        if (ssg.count_c <= SSG_STEP) {
            ssg.count_c = ssg.count_c + SSG_STEP;
        }
    }
    if ((enable & 0x38) == 0x38) {
        if (ssg.count_n <= SSG_STEP) {
            ssg.count_n = ssg.count_n + SSG_STEP;
        }
    }
    var outn: u32 = @as(u32, ssg.output_n) | enable;
    var vola: i32 = 0;
    var volb: i32 = 0;
    var volc: i32 = 0;
    var left: i32 = SSG_STEP;
    for (0..4096) |_| {
        var next_event = left;
        if (ssg.count_n < left) {
            next_event = ssg.count_n;
        }
        if ((outn & 0x08) != 0) {
            if (ssg.output_a != 0) {
                vola = vola + ssg.count_a;
            }
            ssg.count_a = ssg.count_a - next_event;
            for (0..64) |_| {
                if (ssg.count_a > 0) {
                    break;
                }
                ssg.count_a = ssg.count_a + ssg.period_a;
                if (ssg.count_a > 0) {
                    ssg.output_a = ssg.output_a ^ 1;
                    if (ssg.output_a != 0) {
                        vola = vola + ssg.period_a;
                    }
                    break;
                }
                ssg.count_a = ssg.count_a + ssg.period_a;
                vola = vola + ssg.period_a;
            }
            if (ssg.output_a != 0) {
                vola = vola - ssg.count_a;
            }
        } else {
            ssg.count_a = ssg.count_a - next_event;
            for (0..64) |_| {
                if (ssg.count_a > 0) {
                    break;
                }
                ssg.count_a = ssg.count_a + ssg.period_a;
                if (ssg.count_a > 0) {
                    ssg.output_a = ssg.output_a ^ 1;
                    break;
                }
                ssg.count_a = ssg.count_a + ssg.period_a;
            }
        }
        if ((outn & 0x10) != 0) {
            if (ssg.output_b != 0) {
                volb = volb + ssg.count_b;
            }
            ssg.count_b = ssg.count_b - next_event;
            for (0..64) |_| {
                if (ssg.count_b > 0) {
                    break;
                }
                ssg.count_b = ssg.count_b + ssg.period_b;
                if (ssg.count_b > 0) {
                    ssg.output_b = ssg.output_b ^ 1;
                    if (ssg.output_b != 0) {
                        volb = volb + ssg.period_b;
                    }
                    break;
                }
                ssg.count_b = ssg.count_b + ssg.period_b;
                volb = volb + ssg.period_b;
            }
            if (ssg.output_b != 0) {
                volb = volb - ssg.count_b;
            }
        } else {
            ssg.count_b = ssg.count_b - next_event;
            for (0..64) |_| {
                if (ssg.count_b > 0) {
                    break;
                }
                ssg.count_b = ssg.count_b + ssg.period_b;
                if (ssg.count_b > 0) {
                    ssg.output_b = ssg.output_b ^ 1;
                    break;
                }
                ssg.count_b = ssg.count_b + ssg.period_b;
            }
        }
        if ((outn & 0x20) != 0) {
            if (ssg.output_c != 0) {
                volc = volc + ssg.count_c;
            }
            ssg.count_c = ssg.count_c - next_event;
            for (0..64) |_| {
                if (ssg.count_c > 0) {
                    break;
                }
                ssg.count_c = ssg.count_c + ssg.period_c;
                if (ssg.count_c > 0) {
                    ssg.output_c = ssg.output_c ^ 1;
                    if (ssg.output_c != 0) {
                        volc = volc + ssg.period_c;
                    }
                    break;
                }
                ssg.count_c = ssg.count_c + ssg.period_c;
                volc = volc + ssg.period_c;
            }
            if (ssg.output_c != 0) {
                volc = volc - ssg.count_c;
            }
        } else {
            ssg.count_c = ssg.count_c - next_event;
            for (0..64) |_| {
                if (ssg.count_c > 0) {
                    break;
                }
                ssg.count_c = ssg.count_c + ssg.period_c;
                if (ssg.count_c > 0) {
                    ssg.output_c = ssg.output_c ^ 1;
                    break;
                }
                ssg.count_c = ssg.count_c + ssg.period_c;
            }
        }
        ssg.count_n = ssg.count_n - next_event;
        if (ssg.count_n <= 0) {
            if (((ssg.rng + 1) & 2) != 0) {
                ssg.output_n = ~ssg.output_n;
                outn = @as(u32, ssg.output_n) | enable;
            }
            if ((ssg.rng & 1) != 0) {
                ssg.rng = ssg.rng ^ 0x24000;
            }
            ssg.rng = ssg.rng >> 1;
            ssg.count_n = ssg.count_n + ssg.period_n;
        }
        left = left - next_event;
        if (left <= 0) {
            break;
        }
    }
    if (ssg.holding == 0) {
        ssg.count_e = ssg.count_e - SSG_STEP;
        if (ssg.count_e <= 0) {
            for (0..4096) |_| {
                ssg.count_env = ssg.count_env - 1;
                ssg.count_e = ssg.count_e + ssg.period_e;
                if (ssg.count_e > 0) {
                    break;
                }
            }
            if (ssg.count_env < 0) {
                if (ssg.hold != 0) {
                    if (ssg.alternate != 0) {
                        ssg.attack = ssg.attack ^ 0x1F;
                    }
                    ssg.holding = 1;
                    ssg.count_env = 0;
                } else {
                    if (ssg.alternate != 0 and (ssg.count_env & 0x20) != 0) {
                        ssg.attack = ssg.attack ^ 0x1F;
                    }
                    ssg.count_env = ssg.count_env & 0x1F;
                }
            }
            ssg.vol_e = ssg.vol_table[@as(usize, @intCast(ssg.count_env)) ^ ssg.attack];
            if (ssg.envelope_a != 0) {
                ssg.vol_a = ssg.vol_e;
            }
            if (ssg.envelope_b != 0) {
                ssg.vol_b = ssg.vol_e;
            }
            if (ssg.envelope_c != 0) {
                ssg.vol_c = ssg.vol_e;
            }
        }
    }
    const a: i32 = @truncate(@divTrunc(@as(i64, vola) * ssg.vol_a, SSG_STEP));
    const b: i32 = @truncate(@divTrunc(@as(i64, volb) * ssg.vol_b, SSG_STEP));
    const c: i32 = @truncate(@divTrunc(@as(i64, volc) * ssg.vol_c, SSG_STEP));
    return @as(i32, @as(i16, @truncate(a))) + @as(i32, @as(i16, @truncate(b))) + @as(i32, @as(i16, @truncate(c)));
}

pub fn set_rom(a: []const u8, b: []const u8) void {
    pcm_a = a;
    pcm_b = b;
}

pub fn reset() void {
    init_tables();
    channels = @splat(.{});
    adpcm = @splat(.{});
    adpcm_registers = @splat(0);
    adpcm_end_flags = 0;
    pan = @splat(0);
    ssg = .{};
    ssg_build_table();
    set_prescaler();
    ssg_reset();
    status = 0;
    irq_line = false;
    irq_mask = 0;
    mode = 0;
    timer_a = 0;
    timer_a_count = 0;
    timer_b = 0;
    timer_b_count = 0;
    timer_due = .{ NO_TIMER, NO_TIMER };
    fn_high = 0;
    slot3_fn_high = 0;
    eg_cnt = 0;
    eg_timer = 0;
    lfo_cnt = 0;
    lfo_inc = 0;
    out_fm = @splat(0);
    address = 0;
    address_line = 0;
    irq_mask_set(0x03);
    write_mode(0x27, 0x30);
    status_reset(0xFF);
    var i: u32 = 0xB6;
    for (0..3) |_| {
        write_register(i, 0xC0);
        write_register(i | 0x100, 0xC0);
        i = i - 1;
    }
    i = 0xB2;
    for (0..0x83) |_| {
        write_register(i, 0);
        write_register(i | 0x100, 0);
        i = i - 1;
    }
    i = 0x26;
    for (0..7) |_| {
        write_mode(i, 0);
        i = i - 1;
    }
    for (0..6) |c| {
        adpcm[c].step = adpcma_step();
        adpcm[c].flag_mask = @as(u8, 1) << @as(u3, @intCast(c));
        adpcm[c].pan = 3;
    }
    adpcm_total_level = 0x3F;
    deltat_reset();
    delta_t.step = 0;
    delta_t.dram_shift = 0;
}

pub fn write(port: u32, value_in: u32, now: i64) void {
    now_time = now;
    const value = value_in & 0xFF;
    switch (port & 3) {
        0 => {
            address = value;
            address_line = 0;
            if (value < 16) {
                ssg.latch = value & 0x0F;
            }
        },
        1 => {
            if (address_line != 0) {
                return;
            }
            const addr = address;
            switch (addr & 0xF0) {
                0x00 => {
                    ssg_write_register(ssg.latch, value);
                },
                0x10 => {
                    switch (addr) {
                        0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x19, 0x1A, 0x1B => deltat_write(addr - 0x10, value),
                        0x1C => {
                            const mask: u8 = @intCast(~value & 0xFF);
                            for (0..6) |c| {
                                adpcm[c].flag_mask = mask & (@as(u8, 1) << @as(u3, @intCast(c)));
                            }
                            delta_t.eos_bit = mask & 0x80;
                            adpcm_end_flags = adpcm_end_flags & mask;
                        },
                        else => {},
                    }
                },
                0x20 => write_mode(addr, value),
                else => write_register(addr, value),
            }
        },
        2 => {
            address = value;
            address_line = 1;
        },
        else => {
            if (address_line != 1) {
                return;
            }
            const addr = address;
            if (addr < 0x30) {
                write_adpcma(addr, value);
            } else {
                write_register(addr | 0x100, value);
            }
        },
    }
}

pub fn read(port: u32) u32 {
    switch (port & 3) {
        0 => return status & 0x83,
        1 => {
            if (address < 16) {
                return ssg.regs[address];
            }
            if (address == 0xFF) {
                return 0x01;
            }
            return 0;
        },
        2 => return adpcm_end_flags,
        else => return 0,
    }
}

pub fn timer_over(timer: usize, due: i64) void {
    if (timer == 1) {
        if ((mode & 0x08) != 0) {
            status_set(0x02);
        }
        timer_b_count = @intCast((256 - timer_b) << 4);
        timer_schedule(1, timer_b_count, due);
    } else {
        if ((mode & 0x04) != 0) {
            status_set(0x01);
        }
        timer_a_count = 1024 - timer_a;
        timer_schedule(0, timer_a_count, due);
        if ((mode & 0x80) != 0) {
            csm_key_control(&channels[2]);
        }
    }
}

pub fn generate() [2]i32 {
    advance_lfo();
    out_adpcm = @splat(0);
    out_delta = @splat(0);
    out_fm[1] = 0;
    out_fm[2] = 0;
    out_fm[4] = 0;
    out_fm[5] = 0;
    refresh_fc_eg_chan(&channels[1]);
    if ((mode & 0xC0) != 0) {
        if (channels[2].slots[SLOT1].incr == -1) {
            refresh_fc_eg_slot(&channels[2].slots[SLOT1], slot3_fc[1], slot3_kcode[1]);
            refresh_fc_eg_slot(&channels[2].slots[SLOT2], slot3_fc[2], slot3_kcode[2]);
            refresh_fc_eg_slot(&channels[2].slots[SLOT3], slot3_fc[0], slot3_kcode[0]);
            refresh_fc_eg_slot(&channels[2].slots[SLOT4], channels[2].fc, channels[2].kcode);
        }
    } else {
        refresh_fc_eg_chan(&channels[2]);
    }
    refresh_fc_eg_chan(&channels[4]);
    refresh_fc_eg_chan(&channels[5]);
    eg_timer = eg_timer +% eg_timer_add;
    for (0..64) |_| {
        if (eg_timer < EG_TIMER_OVERFLOW) {
            break;
        }
        eg_timer = eg_timer - EG_TIMER_OVERFLOW;
        eg_cnt = eg_cnt +% 1;
        advance_eg_channel(&channels[1]);
        advance_eg_channel(&channels[2]);
        advance_eg_channel(&channels[4]);
        advance_eg_channel(&channels[5]);
    }
    chan_calc(&channels[1], 1);
    chan_calc(&channels[2], 2);
    chan_calc(&channels[4], 4);
    chan_calc(&channels[5], 5);
    if ((delta_t.portstate & 0x80) != 0) {
        deltat_calc();
    }
    for (0..6) |c| {
        if (adpcm[c].flag) {
            adpcma_calc(c);
        }
    }
    var left = out_adpcm[2] + out_adpcm[3];
    var right = out_adpcm[1] + out_adpcm[3];
    left = left + ((out_delta[2] + out_delta[3]) >> 9);
    right = right + ((out_delta[1] + out_delta[3]) >> 9);
    left = left + (@as(i32, @bitCast(@as(u32, @bitCast(out_fm[1] >> 1)) & pan[2])));
    right = right + (@as(i32, @bitCast(@as(u32, @bitCast(out_fm[1] >> 1)) & pan[3])));
    left = left + (@as(i32, @bitCast(@as(u32, @bitCast(out_fm[2] >> 1)) & pan[4])));
    right = right + (@as(i32, @bitCast(@as(u32, @bitCast(out_fm[2] >> 1)) & pan[5])));
    left = left + (@as(i32, @bitCast(@as(u32, @bitCast(out_fm[4] >> 1)) & pan[8])));
    right = right + (@as(i32, @bitCast(@as(u32, @bitCast(out_fm[4] >> 1)) & pan[9])));
    left = left + (@as(i32, @bitCast(@as(u32, @bitCast(out_fm[5] >> 1)) & pan[10])));
    right = right + (@as(i32, @bitCast(@as(u32, @bitCast(out_fm[5] >> 1)) & pan[11])));
    left = limit(left, 32767, -32768);
    right = limit(right, 32767, -32768);
    const psg = ssg_update();
    const mixed_left = limit(@as(i32, @intFromFloat(@as(f64, @floatFromInt(psg)) * 0.20)) + left, 32767, -32768);
    const mixed_right = limit(@as(i32, @intFromFloat(@as(f64, @floatFromInt(psg)) * 0.20)) + right, 32767, -32768);
    return .{ mixed_left, mixed_right };
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &channels,
        &adpcm,
        &delta_t,
        &adpcm_end_flags,
        &adpcm_total_level,
        &adpcm_registers,
        &address,
        &address_line,
        &irq_line,
        &irq_mask,
        &status,
        &mode,
        &timer_a,
        &timer_a_count,
        &timer_b,
        &timer_b_count,
        &fn_high,
        &slot3_fn_high,
        &slot3_fc,
        &slot3_kcode,
        &slot3_block_fnum,
        &pan,
        &eg_cnt,
        &eg_timer,
        &eg_timer_add,
        &fn_table,
        &fn_max,
        &lfo_cnt,
        &lfo_inc,
        &lfo_freq,
        &detune,
        &freqbase,
        &wires,
        &out_fm,
        &out_adpcm,
        &out_delta,
        &lfo_am,
        &lfo_pm,
        &timer_due,
        &irq_handler,
        &now_time,
        &ssg,
    });
}
