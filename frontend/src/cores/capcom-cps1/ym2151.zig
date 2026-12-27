const tables = @import("ym2151_tables.zig");

const ATTACK: u8 = 4;
const DECAY: u8 = 3;
const SUSTAIN: u8 = 2;
const RELEASE: u8 = 1;
const OFF: u8 = 0;
const MAX_ATTENUATION: i32 = 1023;
const TL_LENGTH: u32 = 6656;
const QUIET: u32 = TL_LENGTH >> 3;

const M2: usize = 0;
const C1: usize = 1;
const C2: usize = 2;
const MEM: usize = 3;
const OUTPUT: usize = 4;
const SPLIT: usize = 255;

const Operator = struct {
    phase: u32 = 0,
    freq: u32 = 0,
    dt1: i32 = 0,
    mul: u32 = 0,
    dt1_index: u32 = 0,
    dt2: u32 = 0,
    connect: usize = OUTPUT,
    mem_connect: usize = M2,
    mem_value: i32 = 0,
    feedback_shift: u5 = 0,
    feedback_current: i32 = 0,
    feedback_previous: i32 = 0,
    kc: u32 = 0,
    kc_index: u32 = 768,
    pms: u32 = 0,
    ams: u32 = 0,
    am_mask: u32 = 0,
    state: u8 = OFF,
    shift_ar: u8 = 0,
    select_ar: u8 = 0,
    tl: u32 = 0,
    volume: i32 = MAX_ATTENUATION,
    shift_d1r: u8 = 0,
    select_d1r: u8 = 0,
    d1l: i32 = 0,
    shift_d2r: u8 = 0,
    select_d2r: u8 = 0,
    shift_rr: u8 = 0,
    select_rr: u8 = 0,
    key: u32 = 0,
    ks: u5 = 0,
    ar: u32 = 0,
    d1r: u32 = 0,
    d2r: u32 = 0,
    rr: u32 = 0,
};

var tl_table: [TL_LENGTH]i32 = @splat(0);
var sine_table: [1024]u32 = @splat(0);
var freq_table: [11 * 768]u32 = @splat(0);

var operators: [32]Operator = @splat(.{});
var bus: [12]i32 = @splat(0);
var pan: [16]i32 = @splat(0);
var eg_count: u32 = 0;
var eg_timer: u32 = 0;
var lfo_phase: u32 = 0;
var lfo_timer: u32 = 0;
var lfo_overflow: u32 = 0;
var lfo_counter: u32 = 0;
var lfo_counter_add: u32 = 0;
var lfo_wave: u8 = 0;
var amd: i32 = 0;
var pmd: i32 = 0;
var lfa: u32 = 0;
var lfp: i32 = 0;
var test_register: u32 = 0;
var noise: u32 = 0;
var noise_rng: u32 = 0;
var noise_position: u32 = 0;
var noise_step: u32 = 0;
var csm_request: u32 = 0;
var irq_enable: u32 = 0;
var timer_a_running: bool = false;
var timer_b_running: bool = false;
var timer_a_count: i32 = 0;
var timer_b_count: i32 = 0;
var timer_a_index: u32 = 0;
var timer_b_index: u32 = 0;

pub var status: u32 = 0;
pub var irq: bool = false;

fn init_tables() void {
    for (0..256) |index| {
        const exponent = (@as(f64, @floatFromInt(index)) + 1.0) * (0.125 / 4.0) / 8.0;
        var n: i32 = @intFromFloat(@floor(65536.0 / @exp2(exponent)));
        n = n >> 4;
        if ((n & 1) != 0) {
            n = (n >> 1) + 1;
        } else {
            n = n >> 1;
        }
        n = n << 2;
        for (0..13) |octave| {
            const value = n >> @as(u5, @intCast(octave));
            tl_table[index * 2 + octave * 512] = value;
            tl_table[index * 2 + 1 + octave * 512] = -value;
        }
    }
    for (0..1024) |index| {
        const m = @sin(@as(f64, @floatFromInt(index * 2 + 1)) * 3.14159265358979323846 / 1024.0);
        const decibels = 8.0 * @log2(1.0 / @abs(m));
        var n: u32 = @intFromFloat(2.0 * (decibels / (0.125 / 4.0)));
        if ((n & 1) != 0) {
            n = (n >> 1) + 1;
        } else {
            n = n >> 1;
        }
        var sign: u32 = 0;
        if (m < 0.0) {
            sign = 1;
        }
        sine_table[index] = n * 2 + sign;
    }
    for (0..768) |index| {
        const base = tables.phase_increments[index] * 64;
        freq_table[768 + 2 * 768 + index] = base;
        freq_table[768 + index] = (base >> 2) & 0xffffffc0;
        freq_table[768 + 768 + index] = (base >> 1) & 0xffffffc0;
        for (3..8) |octave| {
            freq_table[768 + octave * 768 + index] = base << @as(u5, @intCast(octave - 2));
        }
    }
    for (0..768) |index| {
        freq_table[index] = freq_table[768];
    }
    for (0..2 * 768) |index| {
        freq_table[768 + 8 * 768 + index] = freq_table[768 + 8 * 768 - 1];
    }
}

fn detune(index: u32) i32 {
    const value = @as(i32, tables.dt1[((index >> 5) & 3) * 32 + (index & 31)]) * 64;
    if (index >= 128) {
        return -value;
    }
    return value;
}

fn frequency(op: *const Operator, kc_index: u32) u32 {
    const sum = freq_table[kc_index + op.dt2] +% @as(u32, @bitCast(op.dt1));
    return (sum *% op.mul) >> 1;
}

fn eg_parameters(rate: u32, shift: *u8, select: *u8) void {
    shift.* = tables.eg_rate_shift[rate];
    select.* = tables.eg_rate_select[rate];
}

fn attack_parameters(op: *Operator, scaled: u32) void {
    if (op.ar + scaled < 32 + 62) {
        eg_parameters(op.ar + scaled, &op.shift_ar, &op.select_ar);
    } else {
        op.shift_ar = 0;
        op.select_ar = 17 * 8;
    }
}

fn refresh_envelope(op: *Operator, scaled: u32) void {
    eg_parameters(op.d1r + scaled, &op.shift_d1r, &op.select_d1r);
    eg_parameters(op.d2r + scaled, &op.shift_d2r, &op.select_d2r);
    eg_parameters(op.rr + scaled, &op.shift_rr, &op.select_rr);
}

fn increment(select: u8, shift: u8) i32 {
    return tables.eg_increments[select + ((eg_count >> @as(u5, @intCast(shift))) & 7)];
}

fn key_on(op: *Operator, set: u32) void {
    if (op.key == 0) {
        op.phase = 0;
        op.state = ATTACK;
        op.volume = op.volume + ((~op.volume * increment(op.select_ar, op.shift_ar)) >> 4);
        if (op.volume <= 0) {
            op.volume = 0;
            op.state = DECAY;
        }
    }
    op.key = op.key | set;
}

fn key_off(op: *Operator, clear: u32) void {
    if (op.key != 0) {
        op.key = op.key & clear;
        if (op.key == 0 and op.state > RELEASE) {
            op.state = RELEASE;
        }
    }
}

fn key_register(value: u32) void {
    const base = (value & 7) * 4;
    const bits = [4]u32{ 0x08, 0x20, 0x10, 0x40 };
    for (0..4) |index| {
        if ((value & bits[index]) != 0) {
            key_on(&operators[base + index], 1);
        } else {
            key_off(&operators[base + index], ~@as(u32, 1));
        }
    }
}

fn set_connect(channel: usize, algorithm: u32) void {
    const output = OUTPUT + channel;
    const first = channel * 4;
    var m1 = C1;
    var c1 = MEM;
    var m2 = C2;
    var mem = M2;
    switch (algorithm) {
        0 => {},
        1 => m1 = MEM,
        2 => m1 = C2,
        3 => mem = C2,
        4 => {
            c1 = output;
            mem = MEM;
        },
        5 => {
            m1 = SPLIT;
            c1 = output;
            m2 = output;
        },
        6 => {
            c1 = output;
            m2 = output;
            mem = MEM;
        },
        else => {
            m1 = output;
            c1 = output;
            m2 = output;
            mem = MEM;
        },
    }
    operators[first].connect = m1;
    operators[first + 2].connect = c1;
    operators[first + 1].connect = m2;
    operators[first].mem_connect = mem;
}

fn channel_register(register: u32, data: u32) void {
    const base = (register & 7) * 4;
    var value = data;
    switch (register & 0x18) {
        0x00 => {
            const op = &operators[base];
            const feedback = (value >> 3) & 7;
            op.feedback_shift = 0;
            if (feedback != 0) {
                op.feedback_shift = @intCast(feedback + 6);
            }
            pan[(register & 7) * 2] = 0;
            pan[(register & 7) * 2 + 1] = 0;
            if ((value & 0x40) != 0) {
                pan[(register & 7) * 2] = -1;
            }
            if ((value & 0x80) != 0) {
                pan[(register & 7) * 2 + 1] = -1;
            }
            set_connect(register & 7, value & 7);
        },
        0x08 => {
            value = value & 0x7f;
            if (value != operators[base].kc) {
                var kc_index = (value - (value >> 2)) * 64;
                kc_index = kc_index + 768;
                kc_index = kc_index | (operators[base].kc_index & 63);
                for (0..4) |index| {
                    const op = &operators[base + index];
                    op.kc = value;
                    op.kc_index = kc_index;
                    op.dt1 = detune(op.dt1_index + (value >> 2));
                    op.freq = frequency(op, kc_index);
                    const scaled = value >> op.ks;
                    attack_parameters(op, scaled);
                    refresh_envelope(op, scaled);
                }
            }
        },
        0x10 => {
            value = value >> 2;
            if (value != (operators[base].kc_index & 63)) {
                const kc_index = value | (operators[base].kc_index & ~@as(u32, 63));
                for (0..4) |index| {
                    const op = &operators[base + index];
                    op.kc_index = kc_index;
                    op.freq = frequency(op, kc_index);
                }
            }
        },
        else => {
            operators[base].pms = (value >> 4) & 7;
            operators[base].ams = value & 3;
        },
    }
}

fn timer_control(value: u32) void {
    irq_enable = value;
    if ((value & 0x20) != 0) {
        const old = status & 3;
        status = status & 0xfd;
        if (old == 2) {
            irq = false;
        }
    }
    if ((value & 0x10) != 0) {
        const old = status & 3;
        status = status & 0xfe;
        if (old == 1) {
            irq = false;
        }
    }
    if ((value & 0x02) != 0) {
        if (!timer_b_running) {
            timer_b_running = true;
            timer_b_count = @intCast(16 * (256 - timer_b_index));
        }
    } else {
        timer_b_running = false;
    }
    if ((value & 0x01) != 0) {
        if (!timer_a_running) {
            timer_a_running = true;
            timer_a_count = @intCast(1024 - timer_a_index);
        }
    } else {
        timer_a_running = false;
    }
}

fn global_register(register: u32, value: u32) void {
    switch (register) {
        0x01 => {
            test_register = value;
            if ((value & 2) != 0) {
                lfo_phase = 0;
            }
        },
        0x08 => key_register(value),
        0x0f => {
            noise = value;
            var index = value & 0x1f;
            if (index == 31) {
                index = 30;
            }
            noise_step = (65536 / ((32 - index) * 32)) * 64;
        },
        0x10 => timer_a_index = (timer_a_index & 0x003) | (value << 2),
        0x11 => timer_a_index = (timer_a_index & 0x3fc) | (value & 3),
        0x12 => timer_b_index = value,
        0x14 => timer_control(value),
        0x18 => {
            lfo_overflow = (@as(u32, 1) << @as(u5, @intCast((15 - (value >> 4)) + 3))) *% 1024;
            lfo_counter_add = 0x10 + (value & 0x0f);
        },
        0x19 => {
            if ((value & 0x80) != 0) {
                pmd = @intCast(value & 0x7f);
            } else {
                amd = @intCast(value & 0x7f);
            }
        },
        0x1b => lfo_wave = @intCast(value & 3),
        else => {},
    }
}

pub fn write(register: u32, value: u32) void {
    const op = &operators[(register & 0x07) * 4 + ((register & 0x18) >> 3)];
    const v = value & 0xff;
    switch (register & 0xe0) {
        0x00 => global_register(register & 0xff, v),
        0x20 => channel_register(register & 0xff, v),
        0x40 => {
            const old_index = op.dt1_index;
            const old_mul = op.mul;
            op.dt1_index = (v & 0x70) << 1;
            op.mul = 1;
            if ((v & 0x0f) != 0) {
                op.mul = (v & 0x0f) << 1;
            }
            if (old_index != op.dt1_index) {
                op.dt1 = detune(op.dt1_index + (op.kc >> 2));
            }
            if (old_index != op.dt1_index or old_mul != op.mul) {
                op.freq = frequency(op, op.kc_index);
            }
        },
        0x60 => op.tl = (v & 0x7f) << 3,
        0x80 => {
            const old_ks = op.ks;
            const old_ar = op.ar;
            op.ks = @intCast(5 - (v >> 6));
            op.ar = 0;
            if ((v & 0x1f) != 0) {
                op.ar = 32 + ((v & 0x1f) << 1);
            }
            if (op.ar != old_ar or op.ks != old_ks) {
                attack_parameters(op, op.kc >> op.ks);
            }
            if (op.ks != old_ks) {
                refresh_envelope(op, op.kc >> op.ks);
            }
        },
        0xa0 => {
            op.am_mask = 0;
            if ((v & 0x80) != 0) {
                op.am_mask = 0xffffffff;
            }
            op.d1r = 0;
            if ((v & 0x1f) != 0) {
                op.d1r = 32 + ((v & 0x1f) << 1);
            }
            eg_parameters(op.d1r + (op.kc >> op.ks), &op.shift_d1r, &op.select_d1r);
        },
        0xc0 => {
            const old = op.dt2;
            const detune_values = [4]u32{ 0, 384, 500, 608 };
            op.dt2 = detune_values[v >> 6];
            if (op.dt2 != old) {
                op.freq = frequency(op, op.kc_index);
            }
            op.d2r = 0;
            if ((v & 0x1f) != 0) {
                op.d2r = 32 + ((v & 0x1f) << 1);
            }
            eg_parameters(op.d2r + (op.kc >> op.ks), &op.shift_d2r, &op.select_d2r);
        },
        else => {
            var sustain = v >> 4;
            if (sustain == 15) {
                sustain = 31;
            }
            op.d1l = @intCast(sustain * 32);
            op.rr = 34 + ((v & 0x0f) << 2);
            eg_parameters(op.rr + (op.kc >> op.ks), &op.shift_rr, &op.select_rr);
        },
    }
}

pub fn reset() void {
    init_tables();
    operators = @splat(.{});
    bus = @splat(0);
    pan = @splat(0);
    eg_count = 0;
    eg_timer = 0;
    lfo_phase = 0;
    lfo_timer = 0;
    lfo_counter = 0;
    lfo_wave = 0;
    amd = 0;
    pmd = 0;
    lfa = 0;
    lfp = 0;
    test_register = 0;
    irq_enable = 0;
    timer_a_running = false;
    timer_b_running = false;
    timer_a_index = 0;
    timer_b_index = 0;
    noise = 0;
    noise_rng = 0;
    noise_position = 0;
    noise_step = (65536 / (32 * 32)) * 64;
    csm_request = 0;
    status = 0;
    irq = false;
    write(0x1b, 0);
    write(0x18, 0);
    for (0x20..0x100) |register| {
        write(@intCast(register), 0);
    }
}

fn level(op: *const Operator, am: u32) u32 {
    return op.tl +% @as(u32, @bitCast(op.volume)) +% (am & op.am_mask);
}

fn lookup(index: u32, envelope: u32) i32 {
    const p = (envelope << 3) + sine_table[index & 1023];
    if (p >= TL_LENGTH) {
        return 0;
    }
    return tl_table[p];
}

fn operator_output(op: *const Operator, envelope: u32, modulation: i32) i32 {
    const position = (op.phase & 0xffff0000) +% @as(u32, @bitCast(modulation << 15));
    return lookup(position >> 16, envelope);
}

fn calculate(channel: usize) void {
    bus[M2] = 0;
    bus[C1] = 0;
    bus[C2] = 0;
    bus[MEM] = 0;
    const first = channel * 4;
    const op = &operators[first];
    bus[op.mem_connect] = op.mem_value;
    var am: u32 = 0;
    if (op.ams != 0) {
        am = lfa << @as(u5, @intCast(op.ams - 1));
    }
    var envelope = level(op, am);
    const feedback = op.feedback_previous +% op.feedback_current;
    op.feedback_previous = op.feedback_current;
    if (op.connect == SPLIT) {
        bus[MEM] = op.feedback_previous;
        bus[C1] = op.feedback_previous;
        bus[C2] = op.feedback_previous;
    } else {
        bus[op.connect] = op.feedback_previous;
    }
    op.feedback_current = 0;
    if (envelope < QUIET) {
        var modulation: i32 = 0;
        if (op.feedback_shift != 0) {
            modulation = feedback << op.feedback_shift;
        }
        const position = (op.phase & 0xffff0000) +% @as(u32, @bitCast(modulation));
        op.feedback_current = lookup(position >> 16, envelope);
    }
    const second = &operators[first + 1];
    envelope = level(second, am);
    if (envelope < QUIET) {
        bus[second.connect] = bus[second.connect] + operator_output(second, envelope, bus[M2]);
    }
    const third = &operators[first + 2];
    envelope = level(third, am);
    if (envelope < QUIET) {
        bus[third.connect] = bus[third.connect] + operator_output(third, envelope, bus[C1]);
    }
    const fourth = &operators[first + 3];
    envelope = level(fourth, am);
    if (channel == 7 and (noise & 0x80) != 0) {
        var amplitude: i32 = 0;
        if (envelope < 0x3ff) {
            amplitude = @intCast((envelope ^ 0x3ff) * 2);
        }
        if ((noise_rng & 0x10000) == 0) {
            amplitude = -amplitude;
        }
        bus[OUTPUT + channel] = bus[OUTPUT + channel] + amplitude;
    } else if (envelope < QUIET) {
        bus[OUTPUT + channel] = bus[OUTPUT + channel] + operator_output(fourth, envelope, bus[C2]);
    }
    op.mem_value = bus[MEM];
}

fn advance_envelopes() void {
    eg_timer = eg_timer + 1;
    if (eg_timer < 3) {
        return;
    }
    eg_timer = 0;
    eg_count = eg_count +% 1;
    for (0..32) |index| {
        const op = &operators[index];
        if (op.state == ATTACK and op.volume <= 0) {
            op.volume = 0;
            op.state = DECAY;
        }
        if (op.state == DECAY and op.volume >= op.d1l) {
            op.state = SUSTAIN;
        }
        var shift = op.shift_ar;
        var select = op.select_ar;
        if (op.state == DECAY) {
            shift = op.shift_d1r;
            select = op.select_d1r;
        }
        if (op.state == SUSTAIN) {
            shift = op.shift_d2r;
            select = op.select_d2r;
        }
        if (op.state == RELEASE) {
            shift = op.shift_rr;
            select = op.select_rr;
        }
        if (op.state == OFF or (eg_count & ((@as(u32, 1) << @as(u5, @intCast(shift))) - 1)) != 0) {
            continue;
        }
        if (op.state == ATTACK) {
            op.volume = op.volume + ((~op.volume * increment(select, shift)) >> 4);
            if (op.volume <= 0) {
                op.volume = 0;
                op.state = DECAY;
            }
            continue;
        }
        op.volume = op.volume + increment(select, shift);
        if (op.state == DECAY) {
            if (op.volume >= op.d1l) {
                op.state = SUSTAIN;
            }
        } else if (op.volume >= MAX_ATTENUATION) {
            op.volume = MAX_ATTENUATION;
            op.state = OFF;
        }
    }
}

fn advance_lfo() void {
    if ((test_register & 2) != 0) {
        lfo_phase = 0;
    } else {
        lfo_timer = lfo_timer +% 1024;
        if (lfo_timer >= lfo_overflow) {
            lfo_timer = lfo_timer - lfo_overflow;
            lfo_counter = lfo_counter + lfo_counter_add;
            lfo_phase = (lfo_phase + (lfo_counter >> 4)) & 255;
            lfo_counter = lfo_counter & 15;
        }
    }
    const i: i32 = @intCast(lfo_phase);
    var a: i32 = 0;
    var p: i32 = 0;
    switch (lfo_wave) {
        0 => {
            a = 255 - i;
            p = i;
            if (i >= 128) {
                p = i - 255;
            }
        },
        1 => {
            a = 255;
            p = 128;
            if (i >= 128) {
                a = 0;
                p = -128;
            }
        },
        2 => {
            a = 255 - (i * 2);
            if (i >= 128) {
                a = (i * 2) - 256;
            }
            if (i < 64) {
                p = i * 2;
            } else if (i < 128) {
                p = 255 - i * 2;
            } else if (i < 192) {
                p = 256 - i * 2;
            } else {
                p = i * 2 - 511;
            }
        },
        else => {
            a = tables.lfo_noise[lfo_phase];
            p = a - 128;
        },
    }
    lfa = @intCast(@divTrunc(a * amd, 128));
    lfp = @divTrunc(p * pmd, 128);
}

fn advance() void {
    advance_lfo();
    noise_position = noise_position + noise_step;
    const shifts = noise_position >> 16;
    noise_position = noise_position & 0xffff;
    for (0..shifts) |_| {
        const bit = ((noise_rng ^ (noise_rng >> 3)) & 1) ^ 1;
        noise_rng = (bit << 16) | (noise_rng >> 1);
    }
    for (0..8) |channel| {
        const base = channel * 4;
        const pms = operators[base].pms;
        var modulation: i32 = 0;
        if (pms != 0) {
            modulation = lfp;
            if (pms < 6) {
                modulation = modulation >> @as(u5, @intCast(6 - pms));
            } else {
                modulation = modulation << @as(u5, @intCast(pms - 5));
            }
        }
        for (0..4) |index| {
            const op = &operators[base + index];
            if (modulation != 0) {
                const kc_index = operators[base].kc_index +% @as(u32, @bitCast(modulation));
                op.phase = op.phase +% frequency(op, kc_index);
            } else {
                op.phase = op.phase +% op.freq;
            }
        }
    }
    if (csm_request == 2) {
        for (0..32) |index| {
            key_on(&operators[index], 2);
        }
        csm_request = 1;
    } else if (csm_request == 1) {
        for (0..32) |index| {
            key_off(&operators[index], ~@as(u32, 2));
        }
        csm_request = 0;
    }
}

fn raise(flag: u32) void {
    const old = status & 3;
    status = status | flag;
    if (old == 0) {
        irq = true;
    }
}

pub fn sample(left: *i32, right: *i32) void {
    if (timer_b_running) {
        timer_b_count = timer_b_count - 1;
        if (timer_b_count <= 0) {
            timer_b_count = timer_b_count + @as(i32, @intCast(16 * (256 - timer_b_index)));
            if ((irq_enable & 0x08) != 0) {
                raise(2);
            }
        }
    }
    advance_envelopes();
    for (0..8) |channel| {
        bus[OUTPUT + channel] = 0;
    }
    for (0..8) |channel| {
        calculate(channel);
    }
    var sum_left: i32 = 0;
    var sum_right: i32 = 0;
    for (0..8) |channel| {
        sum_left = sum_left + (bus[OUTPUT + channel] & pan[channel * 2]);
        sum_right = sum_right + (bus[OUTPUT + channel] & pan[channel * 2 + 1]);
    }
    left.* = @max(-32768, @min(32767, sum_left));
    right.* = @max(-32768, @min(32767, sum_right));
    if (timer_a_running) {
        timer_a_count = timer_a_count - 1;
        if (timer_a_count <= 0) {
            timer_a_count = timer_a_count + @as(i32, @intCast(1024 - timer_a_index));
            if ((irq_enable & 0x04) != 0) {
                raise(1);
            }
            if ((irq_enable & 0x80) != 0) {
                csm_request = 2;
            }
        }
    }
    advance();
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &operators,
        &bus,
        &pan,
        &eg_count,
        &eg_timer,
        &lfo_phase,
        &lfo_timer,
        &lfo_overflow,
        &lfo_counter,
        &lfo_counter_add,
        &lfo_wave,
        &amd,
        &pmd,
        &lfa,
        &lfp,
        &test_register,
        &noise,
        &noise_rng,
        &noise_position,
        &noise_step,
        &csm_request,
        &irq_enable,
        &timer_a_running,
        &timer_b_running,
        &timer_a_count,
        &timer_b_count,
        &timer_a_index,
        &timer_b_index,
        &status,
        &irq,
    });
}
