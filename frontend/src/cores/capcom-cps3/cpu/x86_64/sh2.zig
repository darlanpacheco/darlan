const std = @import("std");

pub const Bus = struct {
    read8: *const fn (u32) u32,
    read16: *const fn (u32) u32,
    read32: *const fn (u32) u32,
    write8: *const fn (u32, u32) void,
    write16: *const fn (u32, u32) void,
    write32: *const fn (u32, u32) void,
    fetch16: *const fn (u32) u32,
    code: *const fn (u32) ?[*]const u32,
};

const FLAG_T: u32 = 0x00000001;
const FLAG_S: u32 = 0x00000002;
const FLAG_I: u32 = 0x000000F0;
const FLAG_Q: u32 = 0x00000100;
const FLAG_M: u32 = 0x00000200;
const FLAGS: u32 = FLAG_M | FLAG_Q | FLAG_I | FLAG_S | FLAG_T;
const ADDRESS_MASK: u32 = 0xC7FFFFFF;

const ICF: u32 = 0x00800000;
const OCFA: u32 = 0x00080000;
const OCFB: u32 = 0x00040000;
const OVF: u32 = 0x00020000;

const timer_dividers = [4]u5{ 3, 5, 7, 0 };
const watchdog_dividers = [8]u32{ 2, 64, 128, 256, 512, 1024, 4096, 8192 };

pub const Cpu = struct {
    r: [16]u32 = @splat(0),
    pc: u32 = 0,
    pr: u32 = 0,
    sr: u32 = FLAG_I,
    gbr: u32 = 0,
    vbr: u32 = 0,
    mach: u32 = 0,
    macl: u32 = 0,
    delay: u32 = 0,
    test_irq: bool = false,
    pending_irq: u32 = 0,
    irq_line_state: [17]bool = @splat(false),
    m: [0x200]u32 = @splat(0),
    frc: u32 = 0,
    ocra: u32 = 0,
    ocrb: u32 = 0,
    icr: u32 = 0,
    frc_base: u32 = 0,
    timer_active: bool = false,
    timer_cycles: u32 = 0,
    timer_base: u32 = 0,
    internal_irq_level: i32 = -1,
    internal_irq_vector: i32 = -1,
    cycle_counts: u32 = 0,
    cycles_to_run: i32 = 0,
    icount: i32 = 0,
    total_cycles: i32 = 0,
    end_run: bool = false,
    wdt_csr: u32 = 0,
    wdt_cnt: u32 = 0,
    wdt_base: u32 = 0,
    wdt_next: u32 = 0,
    busy: bool = true,
    loop_state: [22]u32 = @splat(0),
    edges: u32 = 0,
    visits: u32 = 0,
    avoid: u32 = 0,
    watched_at: i32 = 0,
    period: i32 = 0,
    counter_count: u32 = 0,
    counters: [LOOP_COUNTERS]Counter = @splat(.{ .address = 0, .delta = 0 }),
    write_count: u32 = 0,
    writes: [LOOP_WRITES]Write = @splat(.{ .address = 0, .value = 0 }),
    code_page: u32 = 0xFFFFFFFF,
    code_words: [*]const u32 = undefined,
    bus: Bus,
};

const LOOP_BYTES = 512;
const LOOP_EDGES = 1024;
const LOOP_VISITS = 64;
const LOOP_COUNTERS = 2;
const LOOP_WRITES = 256;

const Counter = struct {
    address: u32,
    delta: u32,
};

const Write = struct {
    address: u32,
    value: u32,
};

const MAIN_WORDS = 0x80000 / 4;
const SS_WORDS = 0x10000 / 4;

var marked: [MAIN_WORDS + SS_WORDS]u32 = @splat(0);
var generation: u32 = 0;

fn touches(cpu: *Cpu, a: u32) void {
    if (a -% 0x040C0000 < 0x06000000 - 0x040C0000 and a -% 0x05040000 >= 0x10000) {
        cpu.busy = true;
    }
}

fn remember(cpu: *Cpu, a: u32) void {
    if (cpu.busy) {
        return;
    }
    const m = a & ADDRESS_MASK;
    var index: u32 = undefined;
    if (m -% 0x02000000 < 0x80000) {
        index = (m - 0x02000000) >> 2;
    } else if (m -% 0x05040000 < 0x10000) {
        index = MAIN_WORDS + ((m - 0x05040000) >> 2);
    } else {
        cpu.busy = true;
        return;
    }
    if (marked[index] == generation) {
        return;
    }
    if (cpu.write_count == LOOP_WRITES) {
        cpu.busy = true;
        return;
    }
    marked[index] = generation;
    cpu.writes[cpu.write_count] = .{ .address = a & ~@as(u32, 3), .value = cpu.bus.read32(a & ~@as(u32, 3)) };
    cpu.write_count += 1;
}

fn dma_active(cpu: *const Cpu) bool {
    return (cpu.m[0x6C] & 7) == 1 and
        ((cpu.m[0x63] & 0x203) == 0x201 or (cpu.m[0x67] & 0x203) == 0x201);
}

fn loop_registers(cpu: *const Cpu) [22]u32 {
    var state: [22]u32 = undefined;
    state[0..16].* = cpu.r;
    state[16..22].* = .{ cpu.pc, cpu.sr, cpu.pr, cpu.gbr, cpu.mach, cpu.macl };
    return state;
}

fn watch_loop(cpu: *Cpu) void {
    cpu.loop_state = loop_registers(cpu);
    cpu.watched_at = cpu.total_cycles;
    cpu.write_count = 0;
    cpu.edges = 0;
    cpu.visits = 0;
    cpu.busy = false;
    generation +%= 1;
}

fn forget_loop(cpu: *Cpu) void {
    cpu.period = 0;
    watch_loop(cpu);
}

fn repeats(cpu: *Cpu) bool {
    const period = cpu.total_cycles -% cpu.watched_at;
    var found: [LOOP_COUNTERS]Counter = undefined;
    var count: u32 = 0;
    for (cpu.writes[0..cpu.write_count]) |write| {
        const value = cpu.bus.read32(write.address);
        if (value == write.value) {
            continue;
        }
        if (count == LOOP_COUNTERS) {
            return false;
        }
        found[count] = .{ .address = write.address, .delta = value -% write.value };
        count += 1;
    }
    var same = count == 0 or (period == cpu.period and count == cpu.counter_count);
    if (same) {
        for (found[0..count], cpu.counters[0..count]) |new, old| {
            same = same and new.address == old.address and new.delta == old.delta;
        }
    }
    cpu.period = period;
    cpu.counter_count = count;
    @memcpy(cpu.counters[0..count], found[0..count]);
    return same;
}

fn skip_idle_loop(cpu: *Cpu) void {
    if (cpu.pc != cpu.loop_state[16]) {
        cpu.edges += 1;
        if (cpu.edges >= LOOP_EDGES and cpu.pc != cpu.avoid) {
            forget_loop(cpu);
        }
        return;
    }
    cpu.edges = 0;
    if (cpu.busy) {
        forget_loop(cpu);
        return;
    }
    if (!std.mem.eql(u32, &loop_registers(cpu), &cpu.loop_state)) {
        cpu.visits += 1;
        if (cpu.visits == LOOP_VISITS) {
            cpu.avoid = cpu.pc;
            cpu.loop_state[16] = 0;
            cpu.edges = LOOP_EDGES;
        }
        return;
    }
    if (!repeats(cpu) or cpu.period <= 0 or cpu.test_irq or dma_active(cpu)) {
        watch_loop(cpu);
        return;
    }
    var cycles = cpu.icount;
    if (cpu.timer_active) {
        const left = cpu.timer_cycles -% (now(cpu) -% cpu.timer_base);
        cycles = @min(cycles, signed_of(left) -% 1);
    }
    if ((cpu.wdt_csr & 0x20) != 0) {
        cycles = @min(cycles, signed_of(cpu.wdt_next -% now(cpu)) -% 1);
    }
    const periods = @divTrunc(@max(cycles - 1, 0), cpu.period);
    if (periods > 0) {
        extra(cpu, periods * cpu.period);
        for (cpu.counters[0..cpu.counter_count]) |counter| {
            const value = cpu.bus.read32(counter.address) +% counter.delta *% @as(u32, @intCast(periods));
            cpu.bus.write32(counter.address, value);
        }
    }
    watch_loop(cpu);
}

pub fn init(bus: Bus) Cpu {
    return .{ .bus = bus };
}

pub fn reset(cpu: *Cpu, pc: u32, sp: u32) void {
    const bus = cpu.bus;
    cpu.* = .{ .bus = bus };
    cpu.pc = pc;
    cpu.r[15] = sp;
    cpu.sr = FLAG_I;
    cpu.internal_irq_level = -1;
}

pub fn total_cycles(cpu: *const Cpu) i32 {
    return cpu.total_cycles;
}

pub fn new_frame(cpu: *Cpu) void {
    cpu.total_cycles = 0;
}

pub fn idle(cpu: *Cpu, cycles: i32) void {
    cpu.total_cycles = cpu.total_cycles +% cycles;
    cpu.cycle_counts = cpu.cycle_counts +% @as(u32, @bitCast(cycles));
}

pub fn stop_run(cpu: *Cpu) void {
    cpu.end_run = true;
}

pub fn get_pc(cpu: *const Cpu) u32 {
    if (cpu.delay != 0) {
        return cpu.delay & ADDRESS_MASK;
    }
    return cpu.pc & ADDRESS_MASK;
}

fn now(cpu: *const Cpu) u32 {
    return cpu.cycle_counts +% @as(u32, @bitCast(cpu.cycles_to_run)) -% @as(u32, @bitCast(cpu.icount));
}

fn rb(cpu: *Cpu, a: u32) u32 {
    if (a >= 0xE0000000) {
        cpu.busy = true;
        const shift: u5 = @intCast(((~a) & 3) * 8);
        const mask: u32 = ~(@as(u32, 0xFF) << shift);
        return (internal_read(cpu, (a & 0x1FC) >> 2, mask) >> shift) & 0xFF;
    }
    if (a >= 0x40000000 and a < 0xC0000000) {
        return 0xA5;
    }
    touches(cpu, a & ADDRESS_MASK);
    return cpu.bus.read8(a) & 0xFF;
}

fn rw(cpu: *Cpu, a: u32) u32 {
    if (a >= 0xE0000000) {
        cpu.busy = true;
        const shift: u5 = @intCast(((~a) & 2) * 8);
        const mask: u32 = ~(@as(u32, 0xFFFF) << shift);
        return (internal_read(cpu, (a & 0x1FC) >> 2, mask) >> shift) & 0xFFFF;
    }
    if (a >= 0x40000000 and a < 0xC0000000) {
        return 0xA5A5;
    }
    touches(cpu, a & ADDRESS_MASK);
    return cpu.bus.read16(a) & 0xFFFF;
}

fn rl(cpu: *Cpu, a: u32) u32 {
    if (a >= 0xE0000000) {
        cpu.busy = true;
        return internal_read(cpu, (a & 0x1FC) >> 2, 0);
    }
    if (a >= 0x40000000 and a < 0xC0000000) {
        return 0xA5A5A5A5;
    }
    touches(cpu, a & ADDRESS_MASK);
    return cpu.bus.read32(a);
}

fn fetch(cpu: *Cpu, a: u32) u32 {
    if (a >> 16 != cpu.code_page) {
        if (a >= 0xE0000000) {
            return rw(cpu, a);
        }
        if (a >= 0x40000000 and a < 0xC0000000) {
            return 0xA5A5;
        }
        const words = cpu.bus.code(a & 0xFFFF0000) orelse return cpu.bus.fetch16(a) & 0xFFFF;
        cpu.code_words = words;
        cpu.code_page = a >> 16;
    }
    return (cpu.code_words[(a & 0xFFFF) >> 2] >> @intCast(16 - (a & 2) * 8)) & 0xFFFF;
}

fn wb(cpu: *Cpu, a: u32, v: u32) void {
    if (a >= 0xE0000000) {
        const shift: u5 = @intCast(((~a) & 3) * 8);
        cpu.busy = true;
        internal_write(cpu, (a & 0x1FC) >> 2, (v & 0xFF) << shift, ~(@as(u32, 0xFF) << shift));
        return;
    }
    if (a >= 0x40000000 and a < 0xC0000000) {
        return;
    }
    remember(cpu, a);
    cpu.bus.write8(a, v & 0xFF);
}

fn ww(cpu: *Cpu, a: u32, v: u32) void {
    if (a >= 0xE0000000) {
        const shift: u5 = @intCast(((~a) & 2) * 8);
        cpu.busy = true;
        internal_write(cpu, (a & 0x1FC) >> 2, (v & 0xFFFF) << shift, ~(@as(u32, 0xFFFF) << shift));
        return;
    }
    if (a >= 0x40000000 and a < 0xC0000000) {
        return;
    }
    remember(cpu, a);
    cpu.bus.write16(a, v & 0xFFFF);
}

fn wl(cpu: *Cpu, a: u32, v: u32) void {
    if (a >= 0xE0000000) {
        cpu.busy = true;
        internal_write(cpu, (a & 0x1FC) >> 2, v, 0);
        return;
    }
    if (a >= 0x40000000 and a < 0xC0000000) {
        return;
    }
    remember(cpu, a);
    cpu.bus.write32(a, v);
}

fn extra(cpu: *Cpu, cycles: i32) void {
    cpu.icount = cpu.icount -% cycles;
    cpu.total_cycles = cpu.total_cycles +% cycles;
}

fn exception(cpu: *Cpu, line: u32) void {
    var vector: u32 = 0;
    if (line <= ((cpu.sr >> 4) & 15)) {
        return;
    }
    cpu.busy = true;
    if (cpu.internal_irq_level == @as(i32, @intCast(line))) {
        vector = @intCast(cpu.internal_irq_vector);
    } else {
        vector = 64 + line / 2;
    }
    cpu.r[15] = cpu.r[15] -% 4;
    wl(cpu, cpu.r[15], cpu.sr);
    cpu.r[15] = cpu.r[15] -% 4;
    wl(cpu, cpu.r[15], cpu.pc);
    cpu.sr = (cpu.sr & ~FLAG_I) | (line << 4);
    cpu.pc = rl(cpu, cpu.vbr +% vector * 4) & ADDRESS_MASK;
}

fn check_pending_irq(cpu: *Cpu) void {
    var irq: i32 = -1;
    for (0..16) |line| {
        if ((cpu.pending_irq & (@as(u32, 1) << @intCast(line))) != 0) {
            irq = @intCast(line);
        }
    }
    if (cpu.internal_irq_level != -1 and cpu.internal_irq_level > irq) {
        irq = cpu.internal_irq_level;
    }
    if (irq >= 0) {
        exception(cpu, @intCast(irq));
    }
}

pub fn set_irq_line(cpu: *Cpu, line: u32, asserted: bool) void {
    if (cpu.irq_line_state[line] == asserted) {
        return;
    }
    cpu.irq_line_state[line] = asserted;
    if (!asserted) {
        cpu.pending_irq = cpu.pending_irq & ~(@as(u32, 1) << @intCast(line));
    } else {
        cpu.pending_irq = cpu.pending_irq | (@as(u32, 1) << @intCast(line));
        if (cpu.delay != 0) {
            cpu.test_irq = true;
        } else {
            check_pending_irq(cpu);
        }
    }
}

fn timer_resync(cpu: *Cpu) void {
    const divider = timer_dividers[(cpu.m[5] >> 8) & 3];
    const current = now(cpu);
    const add = (current -% cpu.frc_base) >> divider;
    if (add > 0) {
        if (divider != 0) {
            cpu.frc = cpu.frc +% add;
        }
        cpu.frc_base = current;
    }
}

fn timer_activate(cpu: *Cpu) void {
    var max_delta: u32 = 0xFFFFF;
    cpu.timer_active = false;
    const frc: u32 = cpu.frc & 0xFFFF;
    if ((cpu.m[4] & OCFA) == 0) {
        const delta = (cpu.ocra -% frc) & 0xFFFF;
        if (delta < max_delta) {
            max_delta = delta;
        }
    }
    if ((cpu.m[4] & OCFB) == 0 and (cpu.ocra <= cpu.ocrb or (cpu.m[4] & 0x010000) == 0)) {
        const delta = (cpu.ocrb -% frc) & 0xFFFF;
        if (delta < max_delta) {
            max_delta = delta;
        }
    }
    if ((cpu.m[4] & OVF) == 0 and (cpu.m[4] & 0x010000) == 0) {
        const delta = 0x10000 - frc;
        if (delta < max_delta) {
            max_delta = delta;
        }
    }
    if (max_delta != 0xFFFFF) {
        const divider = timer_dividers[(cpu.m[5] >> 8) & 3];
        if (divider != 0) {
            max_delta = max_delta << divider;
            cpu.frc_base = now(cpu);
            cpu.timer_active = true;
            cpu.timer_cycles = max_delta;
            cpu.timer_base = cpu.frc_base;
        }
    }
}

fn recalc_irq(cpu: *Cpu) void {
    var irq: i32 = 0;
    var vector: i32 = -1;
    if (((cpu.m[4] >> 8) & cpu.m[4] & (ICF | OCFA | OCFB | OVF)) != 0) {
        const level: i32 = @intCast((cpu.m[0x18] >> 24) & 15);
        if (level > irq) {
            const mask = (cpu.m[4] >> 8) & cpu.m[4];
            irq = level;
            if ((mask & ICF) != 0) {
                vector = @intCast((cpu.m[0x19] >> 8) & 0x7F);
            } else if ((mask & (OCFA | OCFB)) != 0) {
                vector = @intCast(cpu.m[0x19] & 0x7F);
            } else {
                vector = @intCast((cpu.m[0x1A] >> 24) & 0x7F);
            }
        }
    }
    if ((cpu.m[0x63] & 6) == 6) {
        const level: i32 = @intCast((cpu.m[0x38] >> 8) & 15);
        if (level > irq) {
            irq = level;
            vector = @intCast(cpu.m[0x68] & 0x7F);
        }
    }
    if ((cpu.m[0x67] & 6) == 6) {
        const level: i32 = @intCast((cpu.m[0x38] >> 8) & 15);
        if (level > irq) {
            irq = level;
            vector = @intCast(cpu.m[0x6A] & 0x7F);
        }
    }
    if ((cpu.wdt_csr & 0xC0) == 0x80) {
        const level: i32 = @intCast((cpu.m[0x38] >> 4) & 15);
        if (level > irq) {
            irq = level;
            vector = @intCast((cpu.m[0x39] >> 24) & 0x7F);
        }
    }
    cpu.internal_irq_level = irq;
    cpu.internal_irq_vector = vector;
    cpu.test_irq = true;
}

fn watchdog_sync(cpu: *Cpu) void {
    const current = now(cpu);
    if ((cpu.wdt_csr & 0x20) == 0) {
        cpu.wdt_base = current;
        return;
    }
    const divider = watchdog_dividers[cpu.wdt_csr & 7];
    const ticks = (current -% cpu.wdt_base) / divider;
    cpu.wdt_base = cpu.wdt_base +% ticks * divider;
    if (cpu.wdt_cnt + ticks > 0xFF) {
        cpu.wdt_csr = cpu.wdt_csr | 0x80;
        recalc_irq(cpu);
    }
    cpu.wdt_cnt = (cpu.wdt_cnt +% ticks) & 0xFF;
    cpu.wdt_next = cpu.wdt_base +% (0x100 - cpu.wdt_cnt) * divider;
}

fn timer_callback(cpu: *Cpu) void {
    timer_resync(cpu);
    const frc = cpu.frc & 0xFFFF;
    if (frc == cpu.ocrb) {
        cpu.m[4] = cpu.m[4] | OCFB;
    }
    if (frc == 0) {
        cpu.m[4] = cpu.m[4] | OVF;
    }
    if (frc == cpu.ocra) {
        cpu.m[4] = cpu.m[4] | OCFA;
        if ((cpu.m[4] & 0x010000) != 0) {
            cpu.frc = 0;
        }
    }
    recalc_irq(cpu);
    timer_activate(cpu);
}

fn dmac_unit(cpu: *Cpu, channel: usize) void {
    const base = 0x60 + 4 * channel;
    const chcr = cpu.m[base + 3];
    var src = cpu.m[base];
    var dst = cpu.m[base + 1];
    const size = (chcr >> 10) & 3;
    const source_mode = (chcr >> 12) & 3;
    const destination_mode = (chcr >> 14) & 3;
    switch (size) {
        0 => wb(cpu, dst & ADDRESS_MASK, rb(cpu, src & ADDRESS_MASK)),
        1 => ww(cpu, dst & ADDRESS_MASK, rw(cpu, src & ADDRESS_MASK)),
        2 => wl(cpu, dst & ADDRESS_MASK, rl(cpu, src & ADDRESS_MASK)),
        else => {
            for (0..4) |step| {
                const offset: u32 = @intCast(step * 4);
                wl(cpu, (dst +% offset) & ADDRESS_MASK, rl(cpu, (src +% offset) & ADDRESS_MASK));
            }
            src = src +% 16;
            cpu.m[base + 2] = (cpu.m[base + 2] -% 3) & 0xFFFFFF;
        },
    }
    const source_size = [4]u32{ 1, 2, 4, 0 };
    const destination_size = [4]u32{ 1, 2, 4, 16 };
    if (source_mode == 1) {
        src = src +% source_size[size];
    }
    if (source_mode == 2) {
        src = src -% source_size[size];
    }
    if (destination_mode == 1) {
        dst = dst +% destination_size[size];
    }
    if (destination_mode == 2) {
        dst = dst -% destination_size[size];
    }
    cpu.m[base] = src;
    cpu.m[base + 1] = dst;
    cpu.m[base + 2] = (cpu.m[base + 2] -% 1) & 0xFFFFFF;
    if (cpu.m[base + 2] == 0) {
        cpu.m[base + 3] = cpu.m[base + 3] | 2;
        recalc_irq(cpu);
    }
}

fn combine(target: *u32, data: u32, mask: u32) void {
    target.* = (target.* & mask) | (data & ~mask);
}

fn internal_write(cpu: *Cpu, offset: u32, data: u32, mask: u32) void {
    const old = cpu.m[offset];
    combine(&cpu.m[offset], data, mask);
    switch (offset) {
        0x04 => {
            if ((mask & 0x00FFFFFF) != 0xFFFFFF) {
                timer_resync(cpu);
            }
            cpu.m[4] = (cpu.m[4] & ~(ICF | OCFA | OCFB | OVF)) | (old & cpu.m[4] & (ICF | OCFA | OCFB | OVF));
            combine(&cpu.frc, data, mask);
            if ((mask & 0x00FFFFFF) != 0xFFFFFF) {
                timer_activate(cpu);
            }
            recalc_irq(cpu);
        },
        0x05 => {
            timer_resync(cpu);
            if ((cpu.m[5] & 0x10) != 0) {
                cpu.ocrb = (cpu.ocrb & (mask >> 16)) | ((data & ~mask) >> 16);
            } else {
                cpu.ocra = (cpu.ocra & (mask >> 16)) | ((data & ~mask) >> 16);
            }
            timer_activate(cpu);
        },
        0x18, 0x19, 0x1A => recalc_irq(cpu),
        0x20 => {
            if ((mask & 0xFFFF0000) == 0) {
                const w = (data >> 16) & 0xFFFF;
                watchdog_sync(cpu);
                if ((w >> 8) == 0xA5) {
                    cpu.wdt_csr = (cpu.wdt_csr & w & 0x80) | (w & 0x67) | 0x18;
                    cpu.wdt_base = now(cpu);
                    watchdog_sync(cpu);
                    recalc_irq(cpu);
                } else if ((w >> 8) == 0x5A) {
                    cpu.wdt_cnt = w & 0xFF;
                    cpu.wdt_base = now(cpu);
                    watchdog_sync(cpu);
                }
            }
        },
        0x41 => {
            const a: i32 = @bitCast(cpu.m[0x41]);
            const b: i32 = @bitCast(cpu.m[0x40]);
            if (b != 0) {
                if (a == std.math.minInt(i32) and b == -1) {
                    cpu.m[0x45] = 0x80000000;
                    cpu.m[0x44] = 0;
                } else {
                    cpu.m[0x45] = @bitCast(@divTrunc(a, b));
                    cpu.m[0x44] = @bitCast(@rem(a, b));
                }
            } else {
                cpu.m[0x42] = cpu.m[0x42] | 0x00010000;
                cpu.m[0x45] = 0x7FFFFFFF;
                cpu.m[0x44] = 0x7FFFFFFF;
                recalc_irq(cpu);
            }
        },
        0x42 => {
            cpu.m[0x42] = (cpu.m[0x42] & ~@as(u32, 0x00001000)) | (old & cpu.m[0x42] & 0x00010000);
            recalc_irq(cpu);
        },
        0x43 => recalc_irq(cpu),
        0x45 => {
            const a: i64 = @bitCast(@as(u64, cpu.m[0x45]) | (@as(u64, cpu.m[0x44]) << 32));
            const b: i64 = @as(i32, @bitCast(cpu.m[0x40]));
            if (b != 0) {
                var overflow = false;
                var quotient: i64 = 0;
                if (a == std.math.minInt(i64) and b == -1) {
                    overflow = true;
                } else {
                    quotient = @divTrunc(a, b);
                    if (quotient != @as(i64, @as(i32, @truncate(quotient)))) {
                        overflow = true;
                    }
                }
                if (overflow) {
                    cpu.m[0x42] = cpu.m[0x42] | 0x00010000;
                    cpu.m[0x45] = 0x7FFFFFFF;
                    cpu.m[0x44] = 0x7FFFFFFF;
                    recalc_irq(cpu);
                } else {
                    cpu.m[0x45] = @truncate(@as(u64, @bitCast(quotient)));
                    cpu.m[0x44] = @truncate(@as(u64, @bitCast(@rem(a, b))));
                }
            } else {
                cpu.m[0x42] = cpu.m[0x42] | 0x00010000;
                cpu.m[0x45] = 0x7FFFFFFF;
                cpu.m[0x44] = 0x7FFFFFFF;
                recalc_irq(cpu);
            }
        },
        0x62 => cpu.m[0x62] = cpu.m[0x62] & 0xFFFFFF,
        0x63 => cpu.m[0x63] = (cpu.m[0x63] & ~@as(u32, 2)) | (old & cpu.m[0x63] & 2),
        0x66 => cpu.m[0x66] = cpu.m[0x66] & 0xFFFFFF,
        0x67 => cpu.m[0x67] = (cpu.m[0x67] & ~@as(u32, 2)) | (old & cpu.m[0x67] & 2),
        0x68, 0x6A => recalc_irq(cpu),
        0x6C => cpu.m[0x6C] = (cpu.m[0x6C] & ~@as(u32, 6)) | (old & cpu.m[0x6C] & 6),
        else => {},
    }
}

fn internal_read(cpu: *Cpu, offset: u32, mask: u32) u32 {
    _ = mask;
    switch (offset) {
        0x04 => {
            timer_resync(cpu);
            return (cpu.m[4] & 0xFFFF0000) | (cpu.frc & 0xFFFF);
        },
        0x05 => {
            if ((cpu.m[5] & 0x10) != 0) {
                return (cpu.ocrb << 16) | (cpu.m[5] & 0xFFFF);
            }
            return (cpu.ocra << 16) | (cpu.m[5] & 0xFFFF);
        },
        0x06 => return cpu.icr << 16,
        0x38 => return (cpu.m[0x38] & 0x7FFFFFFF) | 0x80000000,
        0x78 => return cpu.m[0x78] & 0x7FFF,
        0x41, 0x47 => return cpu.m[0x45],
        0x46 => return cpu.m[0x44],
        0x20 => {
            watchdog_sync(cpu);
            return (cpu.wdt_csr << 24) | (cpu.wdt_cnt << 16) | 0x1F;
        },
        else => return cpu.m[offset],
    }
}

fn sext8(value: u32) u32 {
    const byte: u8 = @truncate(value);
    return @bitCast(@as(i32, @as(i8, @bitCast(byte))));
}

fn sext16(value: u32) u32 {
    const half: u16 = @truncate(value);
    return @bitCast(@as(i32, @as(i16, @bitCast(half))));
}

fn sext16_signed(value: u32) i32 {
    return @bitCast(sext16(value));
}

fn set_t(cpu: *Cpu, condition: bool) void {
    if (condition) {
        cpu.sr = cpu.sr | FLAG_T;
    } else {
        cpu.sr = cpu.sr & ~FLAG_T;
    }
}

fn signed_of(value: u32) i32 {
    return @bitCast(value);
}

fn multiply_parts(left: u32, right: u32) [2]u32 {
    const rn_low = left & 0xFFFF;
    const rn_high = (left >> 16) & 0xFFFF;
    const rm_low = right & 0xFFFF;
    const rm_high = (right >> 16) & 0xFFFF;
    const temp0 = rm_low *% rn_low;
    const temp1 = rm_high *% rn_low;
    const temp2 = rm_low *% rn_high;
    const temp3 = rm_high *% rn_high;
    var res2: u32 = 0;
    const res1 = temp1 +% temp2;
    if (res1 < temp1) {
        res2 = res2 +% 0x00010000;
    }
    const shifted = (res1 << 16) & 0xFFFF0000;
    const res0 = temp0 +% shifted;
    if (res0 < temp0) {
        res2 = res2 +% 1;
    }
    res2 = res2 +% ((res1 >> 16) & 0xFFFF) +% temp3;
    return .{ res0, res2 };
}

fn negate_pair(low: u32, high: u32) [2]u32 {
    var res0 = low;
    var res2 = ~high;
    if (res0 == 0) {
        res2 = res2 +% 1;
    } else {
        res0 = (~res0) +% 1;
    }
    return .{ res0, res2 };
}

fn abs32(value: i32) u32 {
    if (value < 0) {
        return 0 -% @as(u32, @bitCast(value));
    }
    return @bitCast(value);
}

fn op_dmuls(cpu: *Cpu, m: usize, n: usize) void {
    const negative = signed_of(cpu.r[n] ^ cpu.r[m]) < 0;
    var parts = multiply_parts(abs32(signed_of(cpu.r[n])), abs32(signed_of(cpu.r[m])));
    if (negative) {
        parts = negate_pair(parts[0], parts[1]);
    }
    cpu.mach = parts[1];
    cpu.macl = parts[0];
    extra(cpu, 1);
}

fn op_dmulu(cpu: *Cpu, m: usize, n: usize) void {
    const parts = multiply_parts(cpu.r[n], cpu.r[m]);
    cpu.mach = parts[1];
    cpu.macl = parts[0];
    extra(cpu, 1);
}

fn op_mac_l(cpu: *Cpu, m: usize, n: usize) void {
    const tempn = signed_of(rl(cpu, cpu.r[n]));
    cpu.r[n] = cpu.r[n] +% 4;
    const tempm = signed_of(rl(cpu, cpu.r[m]));
    cpu.r[m] = cpu.r[m] +% 4;
    const negative = signed_of(@as(u32, @bitCast(tempn)) ^ @as(u32, @bitCast(tempm))) < 0;
    var parts = multiply_parts(abs32(tempn), abs32(tempm));
    if (negative) {
        parts = negate_pair(parts[0], parts[1]);
    }
    var res0 = parts[0];
    var res2 = parts[1];
    if ((cpu.sr & FLAG_S) != 0) {
        res0 = cpu.macl +% res0;
        if (cpu.macl > res0) {
            res2 = res2 +% 1;
        }
        res2 = res2 +% (cpu.mach & 0x0000FFFF);
        if (signed_of(res2) < 0 and res2 < 0xFFFF8000) {
            res2 = 0x00008000;
            res0 = 0x00000000;
        } else if (signed_of(res2) > 0 and res2 > 0x00007FFF) {
            res2 = 0x00007FFF;
            res0 = 0xFFFFFFFF;
        }
        cpu.mach = res2;
        cpu.macl = res0;
    } else {
        res0 = cpu.macl +% res0;
        if (cpu.macl > res0) {
            res2 = res2 +% 1;
        }
        res2 = res2 +% cpu.mach;
        cpu.mach = res2;
        cpu.macl = res0;
    }
    extra(cpu, 2);
}

fn op_mac_w(cpu: *Cpu, m: usize, n: usize) void {
    var tempn: i32 = signed_of(rw(cpu, cpu.r[n]));
    cpu.r[n] = cpu.r[n] +% 2;
    var tempm: i32 = signed_of(rw(cpu, cpu.r[m]));
    cpu.r[m] = cpu.r[m] +% 2;
    const templ = cpu.macl;
    const left: i32 = sext16_signed(@bitCast(tempn));
    const right: i32 = sext16_signed(@bitCast(tempm));
    tempm = left *% right;
    var dest: i32 = 0;
    var src: i32 = 0;
    var ans: i32 = 0;
    if (signed_of(cpu.macl) >= 0) {
        dest = 0;
    } else {
        dest = 1;
    }
    if (tempm >= 0) {
        src = 0;
        tempn = 0;
    } else {
        src = 1;
        tempn = -1;
    }
    src = src + dest;
    cpu.macl = cpu.macl +% @as(u32, @bitCast(tempm));
    if (signed_of(cpu.macl) >= 0) {
        ans = 0;
    } else {
        ans = 1;
    }
    ans = ans + dest;
    if ((cpu.sr & FLAG_S) != 0) {
        if (ans == 1) {
            if (src == 0) {
                cpu.macl = 0x7FFFFFFF;
            }
            if (src == 2) {
                cpu.macl = 0x80000000;
            }
        }
    } else {
        cpu.mach = cpu.mach +% @as(u32, @bitCast(tempn));
        if (templ > cpu.macl) {
            cpu.mach = cpu.mach +% 1;
        }
    }
    extra(cpu, 2);
}

fn op_div1(cpu: *Cpu, m: usize, n: usize) void {
    const old_q = cpu.sr & FLAG_Q;
    if ((cpu.r[n] & 0x80000000) != 0) {
        cpu.sr = cpu.sr | FLAG_Q;
    } else {
        cpu.sr = cpu.sr & ~FLAG_Q;
    }
    cpu.r[n] = (cpu.r[n] << 1) | (cpu.sr & FLAG_T);
    var tmp0: u32 = 0;
    if (old_q == 0) {
        if ((cpu.sr & FLAG_M) == 0) {
            tmp0 = cpu.r[n];
            cpu.r[n] = cpu.r[n] -% cpu.r[m];
            if ((cpu.sr & FLAG_Q) == 0) {
                if (cpu.r[n] > tmp0) {
                    cpu.sr = cpu.sr | FLAG_Q;
                } else {
                    cpu.sr = cpu.sr & ~FLAG_Q;
                }
            } else {
                if (cpu.r[n] > tmp0) {
                    cpu.sr = cpu.sr & ~FLAG_Q;
                } else {
                    cpu.sr = cpu.sr | FLAG_Q;
                }
            }
        } else {
            tmp0 = cpu.r[n];
            cpu.r[n] = cpu.r[n] +% cpu.r[m];
            if ((cpu.sr & FLAG_Q) == 0) {
                if (cpu.r[n] < tmp0) {
                    cpu.sr = cpu.sr & ~FLAG_Q;
                } else {
                    cpu.sr = cpu.sr | FLAG_Q;
                }
            } else {
                if (cpu.r[n] < tmp0) {
                    cpu.sr = cpu.sr | FLAG_Q;
                } else {
                    cpu.sr = cpu.sr & ~FLAG_Q;
                }
            }
        }
    } else {
        if ((cpu.sr & FLAG_M) == 0) {
            tmp0 = cpu.r[n];
            cpu.r[n] = cpu.r[n] +% cpu.r[m];
            if ((cpu.sr & FLAG_Q) == 0) {
                if (cpu.r[n] < tmp0) {
                    cpu.sr = cpu.sr | FLAG_Q;
                } else {
                    cpu.sr = cpu.sr & ~FLAG_Q;
                }
            } else {
                if (cpu.r[n] < tmp0) {
                    cpu.sr = cpu.sr & ~FLAG_Q;
                } else {
                    cpu.sr = cpu.sr | FLAG_Q;
                }
            }
        } else {
            tmp0 = cpu.r[n];
            cpu.r[n] = cpu.r[n] -% cpu.r[m];
            if ((cpu.sr & FLAG_Q) == 0) {
                if (cpu.r[n] > tmp0) {
                    cpu.sr = cpu.sr & ~FLAG_Q;
                } else {
                    cpu.sr = cpu.sr | FLAG_Q;
                }
            } else {
                if (cpu.r[n] > tmp0) {
                    cpu.sr = cpu.sr | FLAG_Q;
                } else {
                    cpu.sr = cpu.sr & ~FLAG_Q;
                }
            }
        }
    }
    tmp0 = cpu.sr & (FLAG_Q | FLAG_M);
    set_t(cpu, tmp0 == 0 or tmp0 == 0x300);
}

fn branch_slot_illegal(cpu: *Cpu) void {
    cpu.r[15] = cpu.r[15] -% 4;
    wl(cpu, cpu.r[15], cpu.sr);
    cpu.r[15] = cpu.r[15] -% 4;
    wl(cpu, cpu.r[15], cpu.pc);
    cpu.pc = rl(cpu, cpu.vbr +% 6 * 4) & ADDRESS_MASK;
}

fn is_branch(op: u32) bool {
    switch (op & 0xF000) {
        0x0000 => return (op & 0xF0DF) == 0x0003 or (op & 0xFFDF) == 0x000B,
        0x4000 => return (op & 0xF0DF) == 0x400B,
        0x8000 => return (op & 0xF900) == 0x8900,
        0xA000, 0xB000 => return true,
        0xC000 => return (op & 0xFF00) == 0xC300,
        else => return false,
    }
}

fn execute(cpu: *Cpu, op: u32) void {
    const n: usize = @intCast((op >> 8) & 15);
    const m: usize = @intCast((op >> 4) & 15);
    const low = op & 0xFF;
    switch (op >> 12) {
        0x0 => execute_group0(cpu, op, n, m),
        0x1 => {
            const address = cpu.r[n] +% (op & 15) * 4;
            wl(cpu, address, cpu.r[m]);
        },
        0x2 => execute_group2(cpu, op, n, m),
        0x3 => execute_group3(cpu, op, n, m),
        0x4 => execute_group4(cpu, op, n, m),
        0x5 => {
            const address = cpu.r[m] +% (op & 15) * 4;
            cpu.r[n] = rl(cpu, address);
        },
        0x6 => execute_group6(cpu, op, n, m),
        0x7 => cpu.r[n] = cpu.r[n] +% sext8(low),
        0x8 => execute_group8(cpu, op, m, low),
        0x9 => {
            const address = cpu.pc +% low * 2 +% 2;
            cpu.r[n] = sext16(rw(cpu, address));
        },
        0xA => {
            const disp: i32 = @as(i32, @bitCast((op & 0xFFF) << 20)) >> 20;
            cpu.delay = cpu.pc;
            cpu.pc = cpu.pc +% @as(u32, @bitCast(disp)) *% 2 +% 2;
            extra(cpu, 1);
        },
        0xB => {
            const disp: i32 = @as(i32, @bitCast((op & 0xFFF) << 20)) >> 20;
            cpu.pr = cpu.pc +% 2;
            cpu.delay = cpu.pc;
            cpu.pc = cpu.pc +% @as(u32, @bitCast(disp)) *% 2 +% 2;
            extra(cpu, 1);
        },
        0xC => execute_groupc(cpu, op, low),
        0xD => {
            const address = ((cpu.pc +% 2) & ~@as(u32, 3)) +% low * 4;
            cpu.r[n] = rl(cpu, address);
        },
        0xE => cpu.r[n] = sext8(low),
        else => {},
    }
}

fn execute_group0(cpu: *Cpu, op: u32, n: usize, m: usize) void {
    const nibble = op & 15;
    switch (nibble) {
        4 => wb(cpu, cpu.r[n] +% cpu.r[0], cpu.r[m] & 0xFF),
        5 => ww(cpu, cpu.r[n] +% cpu.r[0], cpu.r[m] & 0xFFFF),
        6 => wl(cpu, cpu.r[n] +% cpu.r[0], cpu.r[m]),
        7 => {
            cpu.macl = cpu.r[n] *% cpu.r[m];
            extra(cpu, 1);
        },
        0xC => cpu.r[n] = sext8(rb(cpu, cpu.r[m] +% cpu.r[0])),
        0xD => cpu.r[n] = sext16(rw(cpu, cpu.r[m] +% cpu.r[0])),
        0xE => cpu.r[n] = rl(cpu, cpu.r[m] +% cpu.r[0]),
        0xF => op_mac_l(cpu, m, n),
        else => switch (op & 0x3F) {
            0x02 => cpu.r[n] = cpu.sr,
            0x03 => {
                cpu.pr = cpu.pc +% 2;
                cpu.delay = cpu.pc;
                cpu.pc = cpu.pc +% cpu.r[n] +% 2;
                extra(cpu, 1);
            },
            0x08 => cpu.sr = cpu.sr & ~FLAG_T,
            0x0A => cpu.r[n] = cpu.mach,
            0x0B => {
                cpu.delay = cpu.pc;
                cpu.pc = cpu.pr;
                extra(cpu, 1);
            },
            0x12 => cpu.r[n] = cpu.gbr,
            0x18 => cpu.sr = cpu.sr | FLAG_T,
            0x19 => cpu.sr = cpu.sr & ~(FLAG_M | FLAG_Q | FLAG_T),
            0x1A => cpu.r[n] = cpu.macl,
            0x1B => {
                cpu.pc = cpu.pc -% 2;
                extra(cpu, 2);
            },
            0x22 => cpu.r[n] = cpu.vbr,
            0x23 => {
                cpu.delay = cpu.pc;
                cpu.pc = cpu.pc +% cpu.r[n] +% 2;
                extra(cpu, 1);
            },
            0x28 => {
                cpu.mach = 0;
                cpu.macl = 0;
            },
            0x29 => cpu.r[n] = cpu.sr & FLAG_T,
            0x2A => cpu.r[n] = cpu.pr,
            0x2B => {
                cpu.delay = cpu.pc;
                cpu.pc = rl(cpu, cpu.r[15]);
                cpu.r[15] = cpu.r[15] +% 4;
                cpu.sr = rl(cpu, cpu.r[15]) & FLAGS;
                cpu.r[15] = cpu.r[15] +% 4;
                extra(cpu, 3);
                cpu.test_irq = true;
            },
            else => {},
        },
    }
}

fn execute_group2(cpu: *Cpu, op: u32, n: usize, m: usize) void {
    switch (op & 15) {
        0 => wb(cpu, cpu.r[n], cpu.r[m] & 0xFF),
        1 => ww(cpu, cpu.r[n], cpu.r[m] & 0xFFFF),
        2 => wl(cpu, cpu.r[n], cpu.r[m]),
        4 => {
            const data = cpu.r[m] & 0xFF;
            cpu.r[n] = cpu.r[n] -% 1;
            wb(cpu, cpu.r[n], data);
        },
        5 => {
            const data = cpu.r[m] & 0xFFFF;
            cpu.r[n] = cpu.r[n] -% 2;
            ww(cpu, cpu.r[n], data);
        },
        6 => {
            const data = cpu.r[m];
            cpu.r[n] = cpu.r[n] -% 4;
            wl(cpu, cpu.r[n], data);
        },
        7 => {
            if ((cpu.r[n] & 0x80000000) == 0) {
                cpu.sr = cpu.sr & ~FLAG_Q;
            } else {
                cpu.sr = cpu.sr | FLAG_Q;
            }
            if ((cpu.r[m] & 0x80000000) == 0) {
                cpu.sr = cpu.sr & ~FLAG_M;
            } else {
                cpu.sr = cpu.sr | FLAG_M;
            }
            set_t(cpu, ((cpu.r[m] ^ cpu.r[n]) & 0x80000000) != 0);
        },
        8 => set_t(cpu, (cpu.r[n] & cpu.r[m]) == 0),
        9 => cpu.r[n] = cpu.r[n] & cpu.r[m],
        10 => cpu.r[n] = cpu.r[n] ^ cpu.r[m],
        11 => cpu.r[n] = cpu.r[n] | cpu.r[m],
        12 => {
            const temp = cpu.r[n] ^ cpu.r[m];
            const hh = (temp >> 24) & 0xFF;
            const hl = (temp >> 16) & 0xFF;
            const lh = (temp >> 8) & 0xFF;
            const ll = temp & 0xFF;
            set_t(cpu, hh == 0 or hl == 0 or lh == 0 or ll == 0);
        },
        13 => cpu.r[n] = ((cpu.r[n] >> 16) & 0x0000FFFF) | ((cpu.r[m] << 16) & 0xFFFF0000),
        14 => cpu.macl = (cpu.r[n] & 0xFFFF) *% (cpu.r[m] & 0xFFFF),
        15 => {
            const left: i32 = sext16_signed(cpu.r[n]);
            const right: i32 = sext16_signed(cpu.r[m]);
            cpu.macl = @bitCast(left *% right);
        },
        else => {},
    }
}

fn execute_group3(cpu: *Cpu, op: u32, n: usize, m: usize) void {
    switch (op & 15) {
        0 => set_t(cpu, cpu.r[n] == cpu.r[m]),
        2 => set_t(cpu, cpu.r[n] >= cpu.r[m]),
        3 => set_t(cpu, signed_of(cpu.r[n]) >= signed_of(cpu.r[m])),
        4 => op_div1(cpu, m, n),
        5 => op_dmulu(cpu, m, n),
        6 => set_t(cpu, cpu.r[n] > cpu.r[m]),
        7 => set_t(cpu, signed_of(cpu.r[n]) > signed_of(cpu.r[m])),
        8 => cpu.r[n] = cpu.r[n] -% cpu.r[m],
        10 => {
            const tmp1 = cpu.r[n] -% cpu.r[m];
            const tmp0 = cpu.r[n];
            cpu.r[n] = tmp1 -% (cpu.sr & FLAG_T);
            if (tmp0 < tmp1) {
                cpu.sr = cpu.sr | FLAG_T;
            } else {
                cpu.sr = cpu.sr & ~FLAG_T;
            }
            if (tmp1 < cpu.r[n]) {
                cpu.sr = cpu.sr | FLAG_T;
            }
        },
        11 => {
            const dest: i32 = if (signed_of(cpu.r[n]) >= 0) 0 else 1;
            var src: i32 = if (signed_of(cpu.r[m]) >= 0) 0 else 1;
            src = src + dest;
            cpu.r[n] = cpu.r[n] -% cpu.r[m];
            var ans: i32 = if (signed_of(cpu.r[n]) >= 0) 0 else 1;
            ans = ans + dest;
            if (src == 1) {
                set_t(cpu, ans == 1);
            } else {
                cpu.sr = cpu.sr & ~FLAG_T;
            }
        },
        12 => cpu.r[n] = cpu.r[n] +% cpu.r[m],
        13 => op_dmuls(cpu, m, n),
        14 => {
            const tmp1 = cpu.r[n] +% cpu.r[m];
            const tmp0 = cpu.r[n];
            cpu.r[n] = tmp1 +% (cpu.sr & FLAG_T);
            if (tmp0 > tmp1) {
                cpu.sr = cpu.sr | FLAG_T;
            } else {
                cpu.sr = cpu.sr & ~FLAG_T;
            }
            if (tmp1 > cpu.r[n]) {
                cpu.sr = cpu.sr | FLAG_T;
            }
        },
        15 => {
            const dest: i32 = if (signed_of(cpu.r[n]) >= 0) 0 else 1;
            var src: i32 = if (signed_of(cpu.r[m]) >= 0) 0 else 1;
            src = src + dest;
            cpu.r[n] = cpu.r[n] +% cpu.r[m];
            var ans: i32 = if (signed_of(cpu.r[n]) >= 0) 0 else 1;
            ans = ans + dest;
            if (src == 0 or src == 2) {
                set_t(cpu, ans == 1);
            } else {
                cpu.sr = cpu.sr & ~FLAG_T;
            }
        },
        else => {},
    }
}

fn execute_group4(cpu: *Cpu, op: u32, n: usize, m: usize) void {
    switch (op & 0x3F) {
        0x00 => {
            cpu.sr = (cpu.sr & ~FLAG_T) | ((cpu.r[n] >> 31) & FLAG_T);
            cpu.r[n] = cpu.r[n] << 1;
        },
        0x01 => {
            cpu.sr = (cpu.sr & ~FLAG_T) | (cpu.r[n] & FLAG_T);
            cpu.r[n] = cpu.r[n] >> 1;
        },
        0x02 => {
            cpu.r[n] = cpu.r[n] -% 4;
            wl(cpu, cpu.r[n], cpu.mach);
        },
        0x03 => {
            cpu.r[n] = cpu.r[n] -% 4;
            wl(cpu, cpu.r[n], cpu.sr);
            extra(cpu, 1);
        },
        0x04 => {
            cpu.sr = (cpu.sr & ~FLAG_T) | ((cpu.r[n] >> 31) & FLAG_T);
            cpu.r[n] = (cpu.r[n] << 1) | (cpu.r[n] >> 31);
        },
        0x05 => {
            cpu.sr = (cpu.sr & ~FLAG_T) | (cpu.r[n] & FLAG_T);
            cpu.r[n] = (cpu.r[n] >> 1) | (cpu.r[n] << 31);
        },
        0x06 => {
            cpu.mach = rl(cpu, cpu.r[n]);
            cpu.r[n] = cpu.r[n] +% 4;
        },
        0x07 => {
            cpu.sr = rl(cpu, cpu.r[n]) & FLAGS;
            cpu.r[n] = cpu.r[n] +% 4;
            extra(cpu, 2);
            cpu.test_irq = true;
        },
        0x08 => cpu.r[n] = cpu.r[n] << 2,
        0x09 => cpu.r[n] = cpu.r[n] >> 2,
        0x0A => cpu.mach = cpu.r[n],
        0x0B => {
            cpu.delay = cpu.pc;
            cpu.pr = cpu.pc +% 2;
            cpu.pc = cpu.r[n];
            extra(cpu, 1);
        },
        0x0E => {
            cpu.sr = cpu.r[n] & FLAGS;
            cpu.test_irq = true;
        },
        0x0F, 0x1F, 0x2F, 0x3F => op_mac_w(cpu, m, n),
        0x10 => {
            cpu.r[n] = cpu.r[n] -% 1;
            set_t(cpu, cpu.r[n] == 0);
        },
        0x11 => set_t(cpu, signed_of(cpu.r[n]) >= 0),
        0x12 => {
            cpu.r[n] = cpu.r[n] -% 4;
            wl(cpu, cpu.r[n], cpu.macl);
        },
        0x13 => {
            cpu.r[n] = cpu.r[n] -% 4;
            wl(cpu, cpu.r[n], cpu.gbr);
            extra(cpu, 1);
        },
        0x15 => set_t(cpu, signed_of(cpu.r[n]) > 0),
        0x16 => {
            cpu.macl = rl(cpu, cpu.r[n]);
            cpu.r[n] = cpu.r[n] +% 4;
        },
        0x17 => {
            cpu.gbr = rl(cpu, cpu.r[n]);
            cpu.r[n] = cpu.r[n] +% 4;
            extra(cpu, 2);
        },
        0x18 => cpu.r[n] = cpu.r[n] << 8,
        0x19 => cpu.r[n] = cpu.r[n] >> 8,
        0x1A => cpu.macl = cpu.r[n],
        0x1B => {
            var temp = rb(cpu, cpu.r[n]);
            set_t(cpu, temp == 0);
            temp = temp | 0x80;
            wb(cpu, cpu.r[n], temp);
            extra(cpu, 3);
        },
        0x1E => cpu.gbr = cpu.r[n],
        0x20 => {
            cpu.sr = (cpu.sr & ~FLAG_T) | ((cpu.r[n] >> 31) & FLAG_T);
            cpu.r[n] = cpu.r[n] << 1;
        },
        0x21 => {
            cpu.sr = (cpu.sr & ~FLAG_T) | (cpu.r[n] & FLAG_T);
            cpu.r[n] = @bitCast(signed_of(cpu.r[n]) >> 1);
        },
        0x22 => {
            cpu.r[n] = cpu.r[n] -% 4;
            wl(cpu, cpu.r[n], cpu.pr);
        },
        0x23 => {
            cpu.r[n] = cpu.r[n] -% 4;
            wl(cpu, cpu.r[n], cpu.vbr);
            extra(cpu, 1);
        },
        0x24 => {
            const temp = (cpu.r[n] >> 31) & FLAG_T;
            cpu.r[n] = (cpu.r[n] << 1) | (cpu.sr & FLAG_T);
            cpu.sr = (cpu.sr & ~FLAG_T) | temp;
        },
        0x25 => {
            const temp = (cpu.sr & FLAG_T) << 31;
            if ((cpu.r[n] & FLAG_T) != 0) {
                cpu.sr = cpu.sr | FLAG_T;
            } else {
                cpu.sr = cpu.sr & ~FLAG_T;
            }
            cpu.r[n] = (cpu.r[n] >> 1) | temp;
        },
        0x26 => {
            cpu.pr = rl(cpu, cpu.r[n]);
            cpu.r[n] = cpu.r[n] +% 4;
        },
        0x27 => {
            cpu.vbr = rl(cpu, cpu.r[n]);
            cpu.r[n] = cpu.r[n] +% 4;
            extra(cpu, 2);
        },
        0x28 => cpu.r[n] = cpu.r[n] << 16,
        0x29 => cpu.r[n] = cpu.r[n] >> 16,
        0x2A => cpu.pr = cpu.r[n],
        0x2B => {
            cpu.delay = cpu.pc;
            cpu.pc = cpu.r[n];
        },
        0x2E => cpu.vbr = cpu.r[n],
        else => {},
    }
}

fn execute_group6(cpu: *Cpu, op: u32, n: usize, m: usize) void {
    switch (op & 15) {
        0 => cpu.r[n] = sext8(rb(cpu, cpu.r[m])),
        1 => cpu.r[n] = sext16(rw(cpu, cpu.r[m])),
        2 => cpu.r[n] = rl(cpu, cpu.r[m]),
        3 => cpu.r[n] = cpu.r[m],
        4 => {
            cpu.r[n] = sext8(rb(cpu, cpu.r[m]));
            if (n != m) {
                cpu.r[m] = cpu.r[m] +% 1;
            }
        },
        5 => {
            cpu.r[n] = sext16(rw(cpu, cpu.r[m]));
            if (n != m) {
                cpu.r[m] = cpu.r[m] +% 2;
            }
        },
        6 => {
            cpu.r[n] = rl(cpu, cpu.r[m]);
            if (n != m) {
                cpu.r[m] = cpu.r[m] +% 4;
            }
        },
        7 => cpu.r[n] = ~cpu.r[m],
        8 => {
            const temp0 = cpu.r[m] & 0xFFFF0000;
            const temp1 = (cpu.r[m] & 0x000000FF) << 8;
            cpu.r[n] = ((cpu.r[m] >> 8) & 0x000000FF) | temp1 | temp0;
        },
        9 => cpu.r[n] = (cpu.r[m] << 16) | ((cpu.r[m] >> 16) & 0x0000FFFF),
        10 => {
            const temp = cpu.r[m];
            cpu.r[n] = 0 -% temp -% (cpu.sr & FLAG_T);
            set_t(cpu, temp != 0 or (cpu.sr & FLAG_T) != 0);
        },
        11 => cpu.r[n] = 0 -% cpu.r[m],
        12 => cpu.r[n] = cpu.r[m] & 0xFF,
        13 => cpu.r[n] = cpu.r[m] & 0xFFFF,
        14 => cpu.r[n] = sext8(cpu.r[m]),
        15 => cpu.r[n] = sext16(cpu.r[m]),
        else => {},
    }
}

fn execute_group8(cpu: *Cpu, op: u32, m: usize, low: u32) void {
    switch ((op >> 8) & 15) {
        0 => wb(cpu, cpu.r[m] +% (op & 15), cpu.r[0] & 0xFF),
        1 => ww(cpu, cpu.r[m] +% (op & 15) * 2, cpu.r[0] & 0xFFFF),
        4 => cpu.r[0] = sext8(rb(cpu, cpu.r[m] +% (op & 15))),
        5 => cpu.r[0] = sext16(rw(cpu, cpu.r[m] +% (op & 15) * 2)),
        8 => set_t(cpu, cpu.r[0] == sext8(low)),
        9 => {
            if ((cpu.sr & FLAG_T) != 0) {
                cpu.pc = (cpu.pc +% sext8(low) *% 2 +% 2) & ADDRESS_MASK;
                extra(cpu, 2);
            }
        },
        11 => {
            if ((cpu.sr & FLAG_T) == 0) {
                cpu.pc = (cpu.pc +% sext8(low) *% 2 +% 2) & ADDRESS_MASK;
                extra(cpu, 2);
            }
        },
        13 => {
            if ((cpu.sr & FLAG_T) != 0) {
                cpu.delay = cpu.pc;
                cpu.pc = cpu.pc +% sext8(low) *% 2 +% 2;
                extra(cpu, 1);
            }
        },
        15 => {
            if ((cpu.sr & FLAG_T) == 0) {
                cpu.delay = cpu.pc;
                cpu.pc = cpu.pc +% sext8(low) *% 2 +% 2;
                extra(cpu, 1);
            }
        },
        else => {},
    }
}

fn execute_groupc(cpu: *Cpu, op: u32, low: u32) void {
    switch ((op >> 8) & 15) {
        0 => wb(cpu, cpu.gbr +% low, cpu.r[0] & 0xFF),
        1 => ww(cpu, cpu.gbr +% low * 2, cpu.r[0] & 0xFFFF),
        2 => wl(cpu, cpu.gbr +% low * 4, cpu.r[0]),
        3 => {
            const address = cpu.vbr +% low * 4;
            cpu.r[15] = cpu.r[15] -% 4;
            wl(cpu, cpu.r[15], cpu.sr);
            cpu.r[15] = cpu.r[15] -% 4;
            wl(cpu, cpu.r[15], cpu.pc);
            cpu.pc = rl(cpu, address) & ADDRESS_MASK;
            extra(cpu, 7);
        },
        4 => cpu.r[0] = sext8(rb(cpu, cpu.gbr +% low)),
        5 => cpu.r[0] = sext16(rw(cpu, cpu.gbr +% low * 2)),
        6 => cpu.r[0] = rl(cpu, cpu.gbr +% low * 4),
        7 => cpu.r[0] = ((cpu.pc +% 2) & ~@as(u32, 3)) +% low * 4,
        8 => set_t(cpu, (low & cpu.r[0]) == 0),
        9 => cpu.r[0] = cpu.r[0] & low,
        10 => cpu.r[0] = cpu.r[0] ^ low,
        11 => cpu.r[0] = cpu.r[0] | low,
        12 => {
            const address = cpu.gbr +% cpu.r[0];
            set_t(cpu, (low & rb(cpu, address)) == 0);
            extra(cpu, 2);
        },
        13 => {
            const address = cpu.gbr +% cpu.r[0];
            const temp = low & rb(cpu, address);
            wb(cpu, address, temp);
            extra(cpu, 2);
        },
        14 => {
            const address = cpu.gbr +% cpu.r[0];
            const temp = rb(cpu, address) ^ low;
            wb(cpu, address, temp);
            extra(cpu, 2);
        },
        15 => {
            const address = cpu.gbr +% cpu.r[0];
            const temp = rb(cpu, address) | low;
            wb(cpu, address, temp);
            extra(cpu, 2);
        },
        else => {},
    }
}

pub fn run(cpu: *Cpu, cycles: i32) i32 {
    cpu.icount = cycles;
    cpu.cycles_to_run = cycles;
    cpu.end_run = false;
    cpu.busy = true;
    for (0..std.math.maxInt(usize)) |_| {
        var opcode: u32 = 0;
        var in_slot = false;
        var at: u32 = 0;
        if (cpu.delay != 0) {
            at = cpu.delay & ADDRESS_MASK;
            opcode = fetch(cpu, at);
            cpu.pc = cpu.pc & ADDRESS_MASK;
            cpu.delay = 0;
            in_slot = true;
        } else {
            at = cpu.pc & ADDRESS_MASK;
            opcode = fetch(cpu, at);
            cpu.pc = cpu.pc +% 2;
        }
        if (in_slot and is_branch(opcode)) {
            branch_slot_illegal(cpu);
        } else {
            execute(cpu, opcode);
        }
        if (cpu.test_irq and cpu.delay == 0) {
            check_pending_irq(cpu);
            cpu.test_irq = false;
        }
        if ((cpu.wdt_csr & 0x20) != 0 and signed_of(now(cpu) -% cpu.wdt_next) >= 0) {
            watchdog_sync(cpu);
        }
        if ((cpu.m[0x6C] & 7) == 1) {
            for (0..2) |channel| {
                const chcr = cpu.m[0x63 + 4 * channel];
                if ((chcr & 3) == 1 and (chcr & 0x200) != 0) {
                    dmac_unit(cpu, channel);
                    break;
                }
            }
        }
        cpu.total_cycles = cpu.total_cycles +% 1;
        cpu.icount = cpu.icount -% 1;
        if (cpu.timer_active) {
            if (now(cpu) -% cpu.timer_base >= cpu.timer_cycles) {
                timer_callback(cpu);
            }
        }
        if (cpu.delay == 0 and at -% (cpu.pc & ADDRESS_MASK) < LOOP_BYTES and cpu.icount > 0) {
            skip_idle_loop(cpu);
        }
        if (cpu.icount <= 0 or cpu.end_run) {
            break;
        }
    }
    const executed = cycles - cpu.icount;
    cpu.cycle_counts = cpu.cycle_counts +% @as(u32, @bitCast(executed));
    cpu.cycles_to_run = 0;
    cpu.icount = 0;
    return executed;
}
