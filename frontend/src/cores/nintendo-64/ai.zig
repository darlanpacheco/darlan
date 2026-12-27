const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const mi = @import("mi.zig");
const rdram = @import("rdram.zig");
const vi = @import("vi.zig");

pub const DRAM_ADDR_REG: usize = 0;
pub const LEN_REG: usize = 1;
pub const CONTROL_REG: usize = 2;
pub const STATUS_REG: usize = 3;
pub const DACRATE_REG: usize = 4;
pub const BITRATE_REG: usize = 5;
pub const REGS_COUNT: usize = 6;

pub const OUTPUT_FRAMES_MAX: usize = 8192;
pub const DEFAULT_SAMPLE_RATE: u32 = 44100;

const STATUS_BUSY: u32 = 0x40000000;
const STATUS_FULL: u32 = 0x80000000;

const Dma = struct {
    address: u32 = 0,
    length: u32 = 0,
    duration: u32 = 0,
};

pub var regs: [REGS_COUNT]u32 = @splat(0);
pub var sample_rate: u32 = DEFAULT_SAMPLE_RATE;

var fifo: [2]Dma = @splat(.{});
var last_read: u32 = 0;
var delayed_carry: bool = false;
var output: [OUTPUT_FRAMES_MAX * 2]i16 = @splat(0);
var output_frames: usize = 0;

fn reg_of(address: u32) usize {
    return (address & 0x1F) >> 2;
}

pub fn take_samples() []const i16 {
    const frames = output_frames;
    output_frames = 0;
    return output[0 .. frames * 2];
}

fn push_samples(offset: u32, bytes: u32) void {
    const base = (fifo[0].address +% offset) >> 2;
    const words = bytes >> 2;

    for (0..words) |index| {
        const position = (base + index) & (rdram.dram.len - 1);
        const word = rdram.dram[position];

        if (output_frames >= OUTPUT_FRAMES_MAX) {
            return;
        }

        output[output_frames * 2] = @bitCast(@as(u16, @truncate(word >> 16)));
        output[output_frames * 2 + 1] = @bitCast(@as(u16, @truncate(word)));
        output_frames = output_frames + 1;
    }
}

fn remaining_dma_length() u32 {
    if (fifo[0].duration == 0) {
        return 0;
    }

    cpu.cp0_update_count();

    if (cpu.interrupt.get_event(cpu.interrupt.AI_INT)) |next_event| {
        const count = cpu.cp0_regs[cpu.CP0_COUNT_REG];

        if (@as(i32, @bitCast(count -% next_event)) >= 0) {
            return 0;
        }

        const remaining: u64 = next_event -% count;
        const length = remaining * fifo[0].length / fifo[0].duration;
        return @as(u32, @truncate(length)) & ~@as(u32, 7);
    }

    return 0;
}

fn dma_duration() u32 {
    const samples_per_second = vi.clock / (1 +% regs[DACRATE_REG]);
    const bytes_per_sample: u32 = 4;
    var counts_per_second = vi.clock;

    if (vi.delay != 0) {
        counts_per_second = vi.delay *% vi.expected_refresh_rate;
    }

    if (samples_per_second == 0) {
        return 0;
    }

    return regs[LEN_REG] *% (counts_per_second / (bytes_per_sample * samples_per_second));
}

fn do_dma() void {
    if (regs[DACRATE_REG] == 0) {
        sample_rate = DEFAULT_SAMPLE_RATE;
    } else {
        sample_rate = vi.clock / (1 +% regs[DACRATE_REG]);
    }

    last_read = fifo[0].length;

    if (delayed_carry) {
        fifo[0].address = fifo[0].address +% 0x2000;
    }

    delayed_carry = ((fifo[0].address +% fifo[0].length) & 0x1FFF) == 0;

    cpu.cp0_update_count();
    cpu.interrupt.add_event(cpu.interrupt.AI_INT, fifo[0].duration);
}

fn fifo_push() void {
    const duration = dma_duration();

    if ((regs[STATUS_REG] & STATUS_BUSY) != 0) {
        fifo[1].address = regs[DRAM_ADDR_REG];
        fifo[1].length = regs[LEN_REG] & ~@as(u32, 7);
        fifo[1].duration = duration;
        regs[STATUS_REG] = regs[STATUS_REG] | STATUS_FULL;
    } else {
        fifo[0].address = regs[DRAM_ADDR_REG];
        fifo[0].length = regs[LEN_REG] & ~@as(u32, 7);
        fifo[0].duration = duration;
        regs[STATUS_REG] = regs[STATUS_REG] | STATUS_BUSY;
        do_dma();
    }
}

fn fifo_pop() void {
    if ((regs[STATUS_REG] & STATUS_FULL) != 0) {
        fifo[0] = fifo[1];
        regs[STATUS_REG] = regs[STATUS_REG] & ~STATUS_FULL;
        do_dma();
    } else {
        regs[STATUS_REG] = regs[STATUS_REG] & ~STATUS_BUSY;
        delayed_carry = false;
    }
}

pub fn poweron() void {
    regs = @splat(0);
    fifo = @splat(.{});
    last_read = 0;
    delayed_carry = false;
    sample_rate = DEFAULT_SAMPLE_RATE;
    output_frames = 0;
}

pub fn read_regs(address: u32) u32 {
    const reg = reg_of(address);

    if (reg == LEN_REG) {
        const value = remaining_dma_length();

        if (value < last_read) {
            push_samples(fifo[0].length - last_read, last_read - value);
            last_read = value;
        }

        return value;
    }

    if (reg < REGS_COUNT) {
        return regs[reg];
    }

    return 0;
}

pub fn write_regs(address: u32, value: u32, mask: u32) void {
    const reg = reg_of(address);

    switch (reg) {
        LEN_REG => {
            memory.masked_write(&regs[LEN_REG], value, mask);

            if (regs[LEN_REG] != 0) {
                fifo_push();
            }
        },
        STATUS_REG => {
            mi.clear_interrupt(mi.INTR_AI);
        },
        else => {
            if (reg < REGS_COUNT) {
                memory.masked_write(&regs[reg], value, mask);
            }
        },
    }
}

pub fn end_of_dma_event() void {
    if (last_read != 0) {
        push_samples(fifo[0].length - last_read, last_read);
        last_read = 0;
    }

    fifo_pop();
    mi.raise_interrupt(mi.INTR_AI);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &regs, &sample_rate, &fifo, &last_read, &delayed_carry, &output, &output_frames });
}
