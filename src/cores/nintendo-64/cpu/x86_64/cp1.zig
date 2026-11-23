const r4300 = @import("r4300.zig");

pub const FCR31_CMP_BIT: u32 = 0x800000;
const FCR31_FS_BIT: u32 = 0x1000000;
const FCR31_CAUSE_INVALIDOP_BIT: u32 = 0x010000;
const FCR31_CAUSE_UNIMPLOP_BIT: u32 = 0x020000;
const FCR31_CAUSE_BITS: u32 = 0x01F000;
const FCR31_FLAG_INVALIDOP_BIT: u32 = 0x000040;
const MXCSR_DEFAULT: u32 = 0x1F80;

pub var fcr0: u32 = 0xA00;
pub var fcr31: u32 = 0;

var fpr: [32]u64 = @splat(0);
var fr: bool = true;

pub fn poweron() void {
    fpr = @splat(0);
    fcr0 = 0xA00;
    fcr31 = 0;
    set_fr(0x34000000);
}

pub fn set_fr(status: u32) void {
    fr = (status & r4300.CP0_STATUS_FR) != 0;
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

fn set_rounding() void {
    var mxcsr: u32 = MXCSR_DEFAULT;

    if ((fcr31 & 2) != 0) {
        if ((fcr31 & FCR31_FS_BIT) == 0) {
            mxcsr = mxcsr | 0x8000;
        }
    } else {
        mxcsr = mxcsr | 0x8000;
    }

    switch (fcr31 & 3) {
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

fn single_bits(index: usize) u32 {
    if (fr) {
        return @truncate(fpr[index]);
    }

    const register = fpr[index & ~@as(usize, 1)];

    if ((index & 1) != 0) {
        return @truncate(register >> 32);
    }

    return @truncate(register);
}

fn set_single_bits(index: usize, value: u32) void {
    if (fr) {
        fpr[index] = (fpr[index] & 0xFFFFFFFF00000000) | value;
        return;
    }

    const slot = index & ~@as(usize, 1);

    if ((index & 1) != 0) {
        fpr[slot] = (fpr[slot] & 0x00000000FFFFFFFF) | (@as(u64, value) << 32);
    } else {
        fpr[slot] = (fpr[slot] & 0xFFFFFFFF00000000) | value;
    }
}

fn double_bits(index: usize) u64 {
    if (fr) {
        return fpr[index];
    }

    return fpr[index & ~@as(usize, 1)];
}

fn set_double_bits(index: usize, value: u64) void {
    if (fr) {
        fpr[index] = value;
    } else {
        fpr[index & ~@as(usize, 1)] = value;
    }
}

fn get_single(index: usize) f32 {
    return @bitCast(single_bits(index));
}

fn set_single(index: usize, value: f32) void {
    set_single_bits(index, @bitCast(value));
}

fn get_double(index: usize) f64 {
    return @bitCast(double_bits(index));
}

fn set_double(index: usize, value: f64) void {
    set_double_bits(index, @bitCast(value));
}

fn to_i32(value: f64) i32 {
    if (value != value or value >= 2147483648.0 or value < -2147483648.0) {
        return -2147483648;
    }

    return @intFromFloat(value);
}

fn to_i64(value: f64) i64 {
    if (value != value or value >= 9223372036854775808.0 or value < -9223372036854775808.0) {
        return -9223372036854775808;
    }

    return @intFromFloat(value);
}

fn round_nearest_even(value: f64) f64 {
    const remainder = value - @floor(value);

    if (remainder == 0.5) {
        const truncated = @trunc(value);
        const odd = @rem(truncated, 2.0) != 0;

        if (value < 0) {
            if (odd) {
                return @floor(value);
            }

            return @ceil(value);
        }

        if (odd) {
            return @ceil(value);
        }

        return @floor(value);
    }

    return @round(value);
}

fn convert_mode(value: f64, mode: u32) f64 {
    return switch (mode) {
        0 => round_nearest_even(value),
        1 => @trunc(value),
        2 => @ceil(value),
        else => @floor(value),
    };
}

fn compare(funct: u32, nan: bool, equal: bool, less: bool, less_equal: bool, is_double: bool) void {
    const kind = funct & 7;
    const invalid = funct == 48 or funct >= 56;
    var result = false;

    if (nan) {
        result = (funct & 1) != 0;

        if (is_double and funct == 49) {
            result = false;
        }

        if (invalid) {
            fcr31 = fcr31 | FCR31_CAUSE_INVALIDOP_BIT | FCR31_FLAG_INVALIDOP_BIT;
        }
    } else {
        result = switch (kind) {
            2, 3 => equal,
            4, 5 => less,
            6, 7 => less_equal,
            else => false,
        };
    }

    if (result) {
        fcr31 = fcr31 | FCR31_CMP_BIT;
    } else {
        fcr31 = fcr31 & ~FCR31_CMP_BIT;
    }
}

fn single_format(op: u32) void {
    const fs = (op >> 11) & 0x1F;
    const ft = (op >> 16) & 0x1F;
    const fd = (op >> 6) & 0x1F;
    const funct = op & 0x3F;

    if (r4300.check_cop1_unusable()) {
        return;
    }

    switch (funct) {
        0 => {
            set_rounding();
            set_single(fd, get_single(fs) + get_single(ft));
        },
        1 => {
            set_rounding();
            set_single(fd, get_single(fs) - get_single(ft));
        },
        2 => {
            set_rounding();
            set_single(fd, get_single(fs) * get_single(ft));
        },
        3 => {
            set_rounding();
            set_single(fd, get_single(fs) / get_single(ft));
        },
        4 => {
            set_rounding();
            set_single(fd, @sqrt(get_single(fs)));
        },
        5 => set_single(fd, @abs(get_single(fs))),
        6 => set_single_bits(fd, single_bits(fs)),
        7 => set_single(fd, -get_single(fs)),
        8, 9, 10, 11 => {
            const mode: u32 = if (funct == 8) 0 else funct - 8;
            set_double_bits(fd, @bitCast(to_i64(convert_mode(get_single(fs), mode))));
        },
        12, 13, 14, 15 => {
            const mode: u32 = if (funct == 12) 0 else funct - 12;
            set_single_bits(fd, @bitCast(to_i32(convert_mode(get_single(fs), mode))));
        },
        33 => set_double(fd, get_single(fs)),
        36 => set_single_bits(fd, @bitCast(to_i32(convert_mode(get_single(fs), fcr31 & 3)))),
        37 => set_double_bits(fd, @bitCast(to_i64(convert_mode(get_single(fs), fcr31 & 3)))),
        48...63 => {
            const a = get_single(fs);
            const b = get_single(ft);
            compare(funct, a != a or b != b, a == b, a < b, a <= b, false);
        },
        else => {
            r4300.reserved();
            return;
        },
    }

    r4300.next();
}

fn double_format(op: u32) void {
    const fs = (op >> 11) & 0x1F;
    const ft = (op >> 16) & 0x1F;
    const fd = (op >> 6) & 0x1F;
    const funct = op & 0x3F;

    if (r4300.check_cop1_unusable()) {
        return;
    }

    switch (funct) {
        0 => {
            set_rounding();
            set_double(fd, get_double(fs) + get_double(ft));
        },
        1 => {
            set_rounding();
            set_double(fd, get_double(fs) - get_double(ft));
        },
        2 => {
            set_rounding();
            set_double(fd, get_double(fs) * get_double(ft));
        },
        3 => {
            set_rounding();
            set_double(fd, get_double(fs) / get_double(ft));
        },
        4 => {
            set_rounding();
            set_double(fd, @sqrt(get_double(fs)));
        },
        5 => set_double(fd, @abs(get_double(fs))),
        6 => set_double_bits(fd, double_bits(fs)),
        7 => set_double(fd, -get_double(fs)),
        8, 9, 10, 11 => {
            const mode: u32 = if (funct == 8) 0 else funct - 8;
            set_double_bits(fd, @bitCast(to_i64(convert_mode(get_double(fs), mode))));
        },
        12, 13, 14, 15 => {
            const mode: u32 = if (funct == 12) 0 else funct - 12;
            set_single_bits(fd, @bitCast(to_i32(convert_mode(get_double(fs), mode))));
        },
        32 => {
            set_rounding();
            set_single(fd, @floatCast(get_double(fs)));
        },
        36 => set_single_bits(fd, @bitCast(to_i32(convert_mode(get_double(fs), fcr31 & 3)))),
        37 => set_double_bits(fd, @bitCast(to_i64(convert_mode(get_double(fs), fcr31 & 3)))),
        48...63 => {
            const a = get_double(fs);
            const b = get_double(ft);
            compare(funct, a != a or b != b, a == b, a < b, a <= b, true);
        },
        else => {
            r4300.reserved();
            return;
        },
    }

    r4300.next();
}

fn word_format(op: u32) void {
    const fs = (op >> 11) & 0x1F;
    const fd = (op >> 6) & 0x1F;

    if (r4300.check_cop1_unusable()) {
        return;
    }

    const value: i32 = @bitCast(single_bits(fs));

    switch (op & 0x3F) {
        32 => {
            set_rounding();
            set_single(fd, @floatFromInt(value));
        },
        33 => set_double(fd, @floatFromInt(value)),
        else => {
            r4300.reserved();
            return;
        },
    }

    r4300.next();
}

fn long_format(op: u32) void {
    const fs = (op >> 11) & 0x1F;
    const fd = (op >> 6) & 0x1F;

    if (r4300.check_cop1_unusable()) {
        return;
    }

    const value: i64 = @bitCast(double_bits(fs));

    switch (op & 0x3F) {
        32 => {
            set_rounding();
            set_single(fd, @floatFromInt(value));
        },
        33 => {
            set_rounding();
            set_double(fd, @floatFromInt(value));
        },
        else => {
            r4300.reserved();
            return;
        },
    }

    r4300.next();
}

fn unimplemented_operation() void {
    fcr31 = fcr31 & ~FCR31_CAUSE_BITS;
    fcr31 = fcr31 | FCR31_CAUSE_UNIMPLOP_BIT;
    r4300.cp0_regs[r4300.CP0_CAUSE_REG] = r4300.CP0_CAUSE_EXCCODE_FPE;
    r4300.exception_general();
}

fn move_control(op: u32) void {
    const rt = (op >> 16) & 0x1F;
    const fs = (op >> 11) & 0x1F;
    const field = (op >> 21) & 0x1F;

    switch (field) {
        0, 1, 2, 3 => {
            if (rt == 0) {
                r4300.next();
                return;
            }
        },
        else => {},
    }

    if (r4300.check_cop1_unusable()) {
        return;
    }

    switch (field) {
        0 => {
            r4300.regs[rt] = r4300.se32(single_bits(fs));
        },
        1 => {
            r4300.regs[rt] = @bitCast(double_bits(fs));
        },
        2 => {
            if (fs == 31) {
                r4300.regs[rt] = r4300.se32(fcr31);
            }

            if (fs == 0) {
                r4300.regs[rt] = r4300.se32(fcr0);
            }
        },
        3, 7 => {
            unimplemented_operation();
            return;
        },
        4 => {
            set_single_bits(fs, r4300.low32(r4300.regs[rt]));
        },
        5 => {
            set_double_bits(fs, @bitCast(r4300.regs[rt]));
        },
        else => {
            if (fs == 31) {
                fcr31 = r4300.low32(r4300.regs[rt]);
            }
        },
    }

    r4300.next();
}

pub fn execute(op: u32) void {
    switch ((op >> 21) & 0x1F) {
        0, 1, 2, 3, 4, 5, 6, 7 => move_control(op),
        8 => {
            const compare_bit = (fcr31 & FCR31_CMP_BIT) != 0;

            switch ((op >> 16) & 3) {
                0 => r4300.branch(op, !compare_bit, 0, false, true),
                1 => r4300.branch(op, compare_bit, 0, false, true),
                2 => r4300.branch(op, !compare_bit, 0, true, true),
                else => r4300.branch(op, compare_bit, 0, true, true),
            }
        },
        16 => single_format(op),
        17 => double_format(op),
        20 => word_format(op),
        21 => long_format(op),
        else => r4300.reserved(),
    }
}

pub fn execute_memory(op: u32) void {
    const ft = (op >> 16) & 0x1F;
    const address = r4300.low32(r4300.regs[(op >> 21) & 0x1F]) +% r4300.simm32(op);

    if (r4300.check_cop1_unusable()) {
        return;
    }

    r4300.next();

    switch (op >> 26) {
        49 => {
            if (r4300.read_aligned_word(address)) |value| {
                set_single_bits(ft, value);
            }
        },
        53 => {
            if (r4300.read_aligned_dword(address)) |value| {
                set_double_bits(ft, value);
            }
        },
        57 => {
            _ = r4300.write_aligned_word(address, single_bits(ft), 0xFFFFFFFF);
        },
        else => {
            _ = r4300.write_aligned_dword(address, double_bits(ft), 0xFFFFFFFFFFFFFFFF);
        },
    }
}
