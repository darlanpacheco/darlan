const cart = @import("cart.zig");
const cpu = @import("cpu/x86_64/m6502.zig");
const expansion = @import("expansion.zig");

var chr_banks: [8]u8 = @splat(0);
var prg_banks: [3]u8 = @splat(0);
var mode: u8 = 0;
var counter: u16 = 0;
var latch: u16 = 0;
var enabled = false;
var enabled_after = false;
var accumulator: u32 = 0;
var selection: u8 = 0;

fn chr_all(shift: u3) void {
    for (0..8) |i| {
        cart.chr1(@intCast(i * 0x400), chr_banks[i] >> shift);
    }
}

fn nibble(slot: usize, high: bool, value: u8) void {
    if (high) {
        chr_banks[slot] = (chr_banks[slot] & 0x0f) | ((value & 0xf) << 4);
    } else {
        chr_banks[slot] = (chr_banks[slot] & 0xf0) | (value & 0xf);
    }
}

fn swapped_prg() void {
    const fixed: u32 = ~@as(u32, 1);
    if (mode & 2 != 0) {
        cart.prg8(0x8000, fixed);
        cart.prg8(0xc000, prg_banks[0]);
    } else {
        cart.prg8(0x8000, prg_banks[0]);
        cart.prg8(0xc000, fixed);
    }
    cart.prg8(0xa000, prg_banks[1]);
}

fn acknowledge() void {
    cpu.irq_end(cpu.IRQ_EXTERNAL);
}

fn start(value: u8) void {
    accumulator = 0;
    counter = latch;
    enabled = value & 2 != 0;
    enabled_after = value & 1 != 0;
    acknowledge();
}

pub fn power() void {
    for (0..8) |i| {
        chr_banks[i] = @intCast(i);
    }
    prg_banks = .{ 0, 1, 2 };
    mode = 0;
    counter = 0;
    latch = 0;
    enabled = false;
    enabled_after = false;
    accumulator = 0;
    selection = 0;
    const mapper = cart.mapper;
    if (mapper != 22 and mapper != 75) {
        cart.ram(0x6000, 0, 0x2000);
    }
    switch (mapper) {
        21, 25 => {
            cart.prg8(0xe000, ~@as(u32, 0));
            swapped_prg();
            chr_all(0);
            cart.mirror(.vertical);
        },
        22 => {
            chr_banks = @splat(0xff);
            cart.prg8(0x8000, 0xff);
            cart.prg8(0xa000, 0xff);
            cart.prg16(0xc000, 0x7f);
            chr_all(1);
            cart.mirror(.high);
        },
        23 => {
            chr_banks = @splat(0xff);
            prg_banks = @splat(0xff);
            cart.prg16(0xc000, 0x7f);
            swapped_prg();
            chr_all(0);
            cart.mirror(.high);
        },
        24, 26 => {
            prg_banks = .{ 0, 0xfe, 0 };
            chr_all(0);
            cart.prg8(0xe000, ~@as(u32, 0));
            cart.prg16(0x8000, 0);
            cart.prg8(0xc000, 0xfe);
            cart.mirror(.vertical);
        },
        73 => {
            cart.prg16(0x8000, 0);
            cart.prg16(0xc000, 0xff);
            cart.chr8(0);
        },
        75 => {
            prg_banks = .{ 0, 1, 0xfe };
            chr_banks[0] = 0;
            chr_banks[1] = 1;
            cart.prg8(0x8000, 0);
            cart.prg8(0xa000, 1);
            cart.prg8(0xc000, 0xfe);
            cart.prg8(0xe000, 0xff);
            vrc1_chr();
            cart.mirror(.vertical);
        },
        else => {
            cart.prg8(0xe000, 0xff);
            chr_all(0);
            cart.prg8(0x8000, 0);
            cart.prg8(0xa000, 1);
            cart.prg8(0xc000, 2);
            cart.mirror(.vertical);
        },
    }
}

fn vrc1_chr() void {
    cart.chr4(0x0000, (@as(u32, mode & 2) << 3) | chr_banks[0]);
    cart.chr4(0x1000, (@as(u32, mode & 4) << 2) | chr_banks[1]);
}

fn latch_nibble(high: bool, value: u8) void {
    if (high) {
        latch = (latch & 0x0f) | (@as(u16, value & 0xf) << 4);
    } else {
        latch = (latch & 0xf0) | (value & 0xf);
    }
}

fn write_21(addr: u16, value: u8) void {
    const a: u32 = @as(u32, addr) | ((addr >> 5) & 0xf);
    if (a & 0xf000 == 0xa000) {
        prg_banks[1] = value;
        swapped_prg();
    } else if (a & 0xf000 == 0x8000) {
        prg_banks[0] = value;
        swapped_prg();
    } else if (a >= 0xb000 and a <= 0xefff) {
        const masked = a & 0xf006;
        const slot = ((masked >> 2) & 1) | ((masked - 0xb000) >> 11);
        nibble(slot & 7, masked & 2 != 0, value);
        chr_all(0);
    } else {
        switch (a & 0xf006) {
            0x9000 => cart.mirror_two_bits(value),
            0x9002, 0x9004, 0x9006 => {
                mode = value;
                swapped_prg();
            },
            0xf000 => latch_nibble(false, value),
            0xf002 => latch_nibble(true, value),
            0xf004 => start(value),
            0xf006 => {
                enabled = enabled_after;
                acknowledge();
            },
            else => {},
        }
    }
}

fn write_22(addr: u16, value: u8) void {
    if (addr <= 0xafff) {
        switch (addr & 0xf000) {
            0x8000 => cart.prg8(0x8000, value),
            0xa000 => cart.prg8(0xa000, value),
            0x9000 => cart.mirror_two_bits(value),
            else => {},
        }
        return;
    }
    const a: u32 = addr & 0xf003;
    if (a >= 0xb000 and a <= 0xe003) {
        const slot = (a & 1) | ((a - 0xb000) >> 11);
        nibble(slot & 7, a & 2 != 0, value);
        chr_all(1);
    }
}

fn write_23(addr: u16, value: u8) void {
    if (addr & 0xf000 == 0x8000) {
        prg_banks[0] = value;
        swapped_prg();
        return;
    }
    if (addr & 0xf000 == 0xa000) {
        prg_banks[1] = value;
        swapped_prg();
        return;
    }
    const a: u32 = (@as(u32, addr) | ((addr >> 2) & 3) | ((addr >> 4) & 3) | ((addr >> 6) & 3)) & 0xf003;
    if (a >= 0xb000 and a <= 0xe003) {
        const slot = ((a >> 1) & 1) | ((a - 0xb000) >> 11);
        nibble(slot & 7, a & 1 != 0, value);
        chr_all(0);
        return;
    }
    switch (a) {
        0xf000 => {
            acknowledge();
            latch_nibble(false, value);
        },
        0xf001 => {
            acknowledge();
            latch_nibble(true, value);
        },
        0xf002 => start(value),
        0xf003 => {
            acknowledge();
            enabled = enabled_after;
        },
        0x9000 => cart.mirror_two_bits(value),
        0x9001, 0x9002, 0x9003 => {
            mode = value;
            swapped_prg();
        },
        else => {},
    }
}

fn write_25(addr: u16, value: u8) void {
    const a: u32 = (@as(u32, addr) & 0xf003) | ((addr & 0xc) >> 2);
    if (a & 0xf000 == 0xa000) {
        prg_banks[1] = value;
        swapped_prg();
    } else if (a >= 0xb000 and a <= 0xefff) {
        const slot = (a & 1) | ((a - 0xb000) >> 11);
        nibble(slot & 7, a & 2 != 0, value);
        chr_all(0);
    } else if (a & 0xf000 == 0x8000) {
        prg_banks[0] = value;
        swapped_prg();
    } else {
        switch (a) {
            0x9000 => cart.mirror_two_bits(value),
            0x9001 => {
                mode = value;
                swapped_prg();
            },
            0xf000 => latch_nibble(false, value),
            0xf002 => latch_nibble(true, value),
            0xf001 => start(value),
            0xf003 => {
                enabled = enabled_after;
                acknowledge();
            },
            else => {},
        }
    }
}

fn write_vrc6(addr: u16, value: u8) void {
    var a: u32 = addr;
    if (cart.mapper == 26) {
        a = (a & 0xfffc) | ((a >> 1) & 1) | ((a << 1) & 2);
    }
    a = a & 0xf003;
    if (a >= 0x9000 and a <= 0xb002) {
        if (a & 3 != 3) {
            expansion.vrc6_registers[(a >> 12) - 9][a & 3] = value;
        }
    } else if (a >= 0xd000 and a <= 0xd003) {
        cart.chr1((a & 3) * 0x400, value);
    } else if (a >= 0xe000 and a <= 0xe003) {
        cart.chr1((4 | (a & 3)) * 0x400, value);
    }
    switch (a) {
        0x8000 => cart.prg16(0x8000, value),
        0xb003 => cart.mirror_two_bits(value >> 2),
        0xc000 => cart.prg8(0xc000, value),
        0xf000 => latch = value,
        0xf001 => {
            enabled = value & 2 != 0;
            enabled_after = value & 1 != 0;
            if (enabled) {
                counter = latch;
                accumulator = 0;
            }
            acknowledge();
        },
        0xf002 => {
            enabled = enabled_after;
            acknowledge();
        },
        else => {},
    }
}

fn write_vrc7(addr: u16, value: u8) void {
    var a: u32 = addr;
    a = a | ((a & 8) << 1);
    if (a >= 0xa000 and a <= 0xdfff) {
        a = a & 0xf010;
        cart.chr1((((a >> 4) & 1) | ((a - 0xa000) >> 11)) * 0x400, value);
        return;
    }
    switch (a & 0xf010) {
        0x8000 => cart.prg8(0x8000, value),
        0x8010 => cart.prg8(0xa000, value),
        0x9000 => cart.prg8(0xc000, value),
        0xe000 => cart.mirror_two_bits(value),
        0xe010 => {
            latch = value;
            acknowledge();
        },
        0xf000 => {
            enabled = value & 2 != 0;
            enabled_after = value & 1 != 0;
            if (enabled) {
                counter = latch;
            }
            accumulator = 0;
            acknowledge();
        },
        0xf010 => {
            enabled = enabled_after;
            acknowledge();
        },
        else => {},
    }
}

fn write_vrc3(addr: u16, value: u8) void {
    acknowledge();
    const digit: u16 = value & 0xf;
    switch (addr & 0xf000) {
        0x8000 => counter = (counter & 0xfff0) | digit,
        0x9000 => counter = (counter & 0xff0f) | (digit << 4),
        0xa000 => counter = (counter & 0xf0ff) | (digit << 8),
        0xb000 => counter = (counter & 0x0fff) | (digit << 12),
        0xc000 => enabled = value & 2 != 0,
        0xf000 => cart.prg16(0x8000, value),
        else => {},
    }
}

fn write_vrc1(addr: u16, value: u8) void {
    switch (addr & 0xf000) {
        0x8000 => cart.prg8(0x8000, value),
        0x9000 => {
            mode = value;
            vrc1_chr();
            cart.mirror(if (mode & 1 != 0) .horizontal else .vertical);
        },
        0xa000 => cart.prg8(0xa000, value),
        0xc000 => cart.prg8(0xc000, value),
        0xe000 => {
            chr_banks[0] = value & 0xf;
            vrc1_chr();
        },
        0xf000 => {
            chr_banks[1] = value & 0xf;
            vrc1_chr();
        },
        else => {},
    }
}

pub fn write(addr: u16, value: u8) bool {
    if (addr < 0x8000) {
        return false;
    }
    switch (cart.mapper) {
        21 => write_21(addr, value),
        22 => write_22(addr, value),
        23 => write_23(addr, value),
        25 => write_25(addr, value),
        24, 26 => write_vrc6(addr, value),
        73 => write_vrc3(addr, value),
        75 => write_vrc1(addr, value),
        else => write_vrc7(addr, value),
    }
    return true;
}

fn prescale(amount: u32, period: u32) void {
    accumulator = accumulator + amount;
    for (0..16) |_| {
        if (accumulator < period) {
            break;
        }
        accumulator = accumulator - period;
        counter = (counter + 1) & 0xff;
        if (counter == 0) {
            cpu.irq_begin(cpu.IRQ_EXTERNAL);
            counter = latch & 0xff;
        }
    }
}

pub fn clock(cycles: u32) void {
    if (!enabled) {
        return;
    }
    switch (cart.mapper) {
        73 => {
            const total: u32 = @as(u32, counter) + cycles;
            if (total >= 0xffff) {
                enabled = false;
                cpu.irq_begin(cpu.IRQ_EXTERNAL);
            } else {
                counter = @intCast(total);
            }
        },
        21 => prescale(cycles * 4, 455),
        22, 75 => {},
        else => prescale(cycles * 3, 341),
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &chr_banks,
        &prg_banks,
        &mode,
        &counter,
        &latch,
        &enabled,
        &enabled_after,
        &accumulator,
        &selection,
    });
}
