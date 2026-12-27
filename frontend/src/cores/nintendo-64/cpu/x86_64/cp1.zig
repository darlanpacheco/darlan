const r4300 = @import("r4300.zig");
const state = @import("state.zig");

const FCR31_FS_BIT: u32 = 0x1000000;
const MXCSR_DEFAULT: u32 = 0x1F80;

pub const fcr0 = &state.hot.cp1_fcr0;
pub const fcr31 = &state.hot.cp1_fcr31;

var fpr: [32]u64 = @splat(0);

pub fn poweron() void {
    fpr = @splat(0);
    fcr0.* = 0xA00;
    fcr31.* = 0;
    set_fr(0x34000000);
}

pub fn set_fr(status: u32) void {
    const full = (status & r4300.CP0_STATUS_FR) != 0;
    for (0..32) |index| {
        const register = if (full) index else index & ~@as(usize, 1);
        const part: usize = if (full) 0 else index & 1;
        state.hot.cp1_regs_simple[index] = @ptrFromInt(@intFromPtr(&fpr[register]) + part * 4);
        state.hot.cp1_regs_double[index] = @ptrCast(&fpr[register]);
    }
}

var mxcsr_slot: u32 align(16) = MXCSR_DEFAULT;

fn load_mxcsr(value: u32) void {
    mxcsr_slot = value;
    asm volatile ("ldmxcsr (%%rax)"
        :
        : [address] "{rax}" (&mxcsr_slot),
        : .{ .memory = true });
}

pub fn restore_host() void {
    load_mxcsr(MXCSR_DEFAULT);
}

pub fn set_rounding() void {
    var mxcsr: u32 = MXCSR_DEFAULT;

    if ((fcr31.* & 2) != 0) {
        if ((fcr31.* & FCR31_FS_BIT) == 0) {
            mxcsr = mxcsr | 0x8000;
        }
    } else {
        mxcsr = mxcsr | 0x8000;
    }

    switch (fcr31.* & 3) {
        1 => {
            mxcsr = mxcsr | 0x6000;
        },
        2 => {
            mxcsr = mxcsr | 0x4000;
        },
        3 => {
            mxcsr = mxcsr | 0x2000;
        },
        else => {},
    }

    load_mxcsr(mxcsr);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &fpr });
}
