const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const mi = @import("mi.zig");

pub const STATUS_REG: usize = 0;
pub const ORIGIN_REG: usize = 1;
pub const WIDTH_REG: usize = 2;
pub const V_INTR_REG: usize = 3;
pub const CURRENT_REG: usize = 4;
pub const BURST_REG: usize = 5;
pub const V_SYNC_REG: usize = 6;
pub const H_SYNC_REG: usize = 7;
pub const LEAP_REG: usize = 8;
pub const H_START_REG: usize = 9;
pub const V_START_REG: usize = 10;
pub const V_BURST_REG: usize = 11;
pub const X_SCALE_REG: usize = 12;
pub const Y_SCALE_REG: usize = 13;
pub const REGS_COUNT: usize = 14;

pub const CLOCK_NTSC: u32 = 48681812;
pub const CLOCK_PAL: u32 = 49656530;
pub const CLOCK_MPAL: u32 = 48628316;

pub var regs: [REGS_COUNT]u32 = @splat(0);
pub var clock: u32 = CLOCK_NTSC;
pub var expected_refresh_rate: u32 = 60;
pub var delay: u32 = 0;
pub var frame_ready: bool = false;

var field: u32 = 0;
var count_per_scanline: u32 = 0;

fn no_change() void {}

pub var status_changed: *const fn () void = no_change;
pub var width_changed: *const fn () void = no_change;
pub var update_screen: *const fn () void = no_change;

fn reg_of(address: u32) usize {
    return (address & 0x3F) >> 2;
}

pub fn set_standard(new_clock: u32, new_refresh_rate: u32) void {
    clock = new_clock;
    expected_refresh_rate = new_refresh_rate;
}

fn set_vertical_interrupt() void {
    if (cpu.interrupt.get_event(cpu.interrupt.VI_INT) == null and regs[V_INTR_REG] < regs[V_SYNC_REG]) {
        cpu.cp0_update_count();
        cpu.interrupt.add_event(cpu.interrupt.VI_INT, delay);
    }
}

pub fn poweron() void {
    regs = @splat(0);
    field = 0;
    delay = 0;
    count_per_scanline = 0;
    frame_ready = false;
}

pub fn read_regs(address: u32) u32 {
    const reg = reg_of(address);

    if (reg == CURRENT_REG) {
        if (cpu.interrupt.get_event(cpu.interrupt.VI_INT)) |next_vi| {
            cpu.cp0_update_count();

            if (count_per_scanline != 0) {
                regs[CURRENT_REG] = (delay -% (next_vi -% cpu.cp0_regs[cpu.CP0_COUNT_REG])) / count_per_scanline;
            }

            if (regs[CURRENT_REG] >= regs[V_SYNC_REG]) {
                regs[CURRENT_REG] = regs[CURRENT_REG] -% regs[V_SYNC_REG];
            }
        }

        regs[CURRENT_REG] = (regs[CURRENT_REG] & ~@as(u32, 1)) | field;
    }

    if (reg < REGS_COUNT) {
        return regs[reg];
    }

    return 0;
}

pub fn write_regs(address: u32, value: u32, mask: u32) void {
    const reg = reg_of(address);

    switch (reg) {
        STATUS_REG => {
            if ((regs[STATUS_REG] & mask) != (value & mask)) {
                memory.masked_write(&regs[STATUS_REG], value, mask);
                status_changed();
            }
        },
        WIDTH_REG => {
            if ((regs[WIDTH_REG] & mask) != (value & mask)) {
                memory.masked_write(&regs[WIDTH_REG], value, mask);
                width_changed();
            }
        },
        CURRENT_REG => {
            mi.clear_interrupt(mi.INTR_VI);
        },
        V_SYNC_REG => {
            if ((regs[V_SYNC_REG] & mask) != (value & mask)) {
                memory.masked_write(&regs[V_SYNC_REG], value, mask);
                count_per_scanline = (clock / expected_refresh_rate) / (regs[V_SYNC_REG] +% 1);
                delay = (regs[V_SYNC_REG] +% 1) *% count_per_scanline;
                set_vertical_interrupt();
            }
        },
        V_INTR_REG => {
            memory.masked_write(&regs[V_INTR_REG], value, mask);
            set_vertical_interrupt();
        },
        else => {
            if (reg < REGS_COUNT) {
                memory.masked_write(&regs[reg], value, mask);
            }
        },
    }
}

pub fn vertical_interrupt_event() void {
    update_screen();
    frame_ready = true;

    field = field ^ ((regs[STATUS_REG] >> 6) & 1);

    if (cpu.interrupt.get_event(cpu.interrupt.VI_INT)) |current| {
        const next_vi = current +% delay;
        cpu.interrupt.remove_first_event();
        cpu.interrupt.add_event_count(cpu.interrupt.VI_INT, next_vi);
    }

    mi.raise_interrupt(mi.INTR_VI);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &regs, &clock, &expected_refresh_rate, &delay, &frame_ready, &field, &count_per_scanline });
}
