const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");

pub const INIT_MODE_REG: usize = 0;
pub const VERSION_REG: usize = 1;
pub const INTR_REG: usize = 2;
pub const INTR_MASK_REG: usize = 3;
pub const REGS_COUNT: usize = 4;

pub const INTR_SP: u32 = 0x01;
pub const INTR_SI: u32 = 0x02;
pub const INTR_AI: u32 = 0x04;
pub const INTR_VI: u32 = 0x08;
pub const INTR_PI: u32 = 0x10;
pub const INTR_DP: u32 = 0x20;

pub var regs: [REGS_COUNT]u32 = @splat(0);

fn reg_of(address: u32) usize {
    return (address & 0xF) >> 2;
}

fn update_init_mode(write: u32) bool {
    var clear_dp = false;

    regs[INIT_MODE_REG] = (regs[INIT_MODE_REG] & ~@as(u32, 0x7F)) | (write & 0x7F);

    if ((write & 0x80) != 0) {
        regs[INIT_MODE_REG] = regs[INIT_MODE_REG] & ~@as(u32, 0x80);
    }

    if ((write & 0x100) != 0) {
        regs[INIT_MODE_REG] = regs[INIT_MODE_REG] | 0x80;
    }

    if ((write & 0x200) != 0) {
        regs[INIT_MODE_REG] = regs[INIT_MODE_REG] & ~@as(u32, 0x100);
    }

    if ((write & 0x400) != 0) {
        regs[INIT_MODE_REG] = regs[INIT_MODE_REG] | 0x100;
    }

    if ((write & 0x800) != 0) {
        clear_dp = true;
    }

    if ((write & 0x1000) != 0) {
        regs[INIT_MODE_REG] = regs[INIT_MODE_REG] & ~@as(u32, 0x200);
    }

    if ((write & 0x2000) != 0) {
        regs[INIT_MODE_REG] = regs[INIT_MODE_REG] | 0x200;
    }

    return clear_dp;
}

fn update_interrupt_mask(write: u32) void {
    const clear_bits = [6]u32{ 0x1, 0x4, 0x10, 0x40, 0x100, 0x400 };
    const set_bits = [6]u32{ 0x2, 0x8, 0x20, 0x80, 0x200, 0x800 };
    const sources = [6]u32{ INTR_SP, INTR_SI, INTR_AI, INTR_VI, INTR_PI, INTR_DP };

    for (0..6) |index| {
        if ((write & clear_bits[index]) != 0) {
            regs[INTR_MASK_REG] = regs[INTR_MASK_REG] & ~sources[index];
        }

        if ((write & set_bits[index]) != 0) {
            regs[INTR_MASK_REG] = regs[INTR_MASK_REG] | sources[index];
        }
    }
}

pub fn pending() bool {
    return (regs[INTR_REG] & regs[INTR_MASK_REG]) != 0;
}

pub fn poweron() void {
    regs = @splat(0);
    regs[VERSION_REG] = 0x02020102;
}

pub fn read_regs(address: u32) u32 {
    return regs[reg_of(address)];
}

pub fn write_regs(address: u32, value: u32, mask: u32) void {
    switch (reg_of(address)) {
        INIT_MODE_REG => {
            if (update_init_mode(value & mask)) {
                clear_interrupt(INTR_DP);
            }
        },
        INTR_MASK_REG => {
            update_interrupt_mask(value & mask);
            cpu.interrupt.check_interrupt(cpu.CP0_CAUSE_IP2, pending());
            cpu.cp0_update_count();

            if (cpu.cycle_count.* >= 0) {
                cpu.interrupt.gen_interrupt();
            }
        },
        else => {},
    }
}

pub fn raise_interrupt(source: u32) void {
    regs[INTR_REG] = regs[INTR_REG] | source;

    if (pending()) {
        cpu.interrupt.raise_maskable_interrupt(cpu.CP0_CAUSE_IP2);
    }
}

pub fn signal_interrupt(source: u32) void {
    regs[INTR_REG] = regs[INTR_REG] | source;
    cpu.interrupt.check_interrupt(cpu.CP0_CAUSE_IP2, pending());
}

pub fn clear_interrupt(source: u32) void {
    regs[INTR_REG] = regs[INTR_REG] & ~source;
    cpu.interrupt.check_interrupt(cpu.CP0_CAUSE_IP2, pending());
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &regs });
}
