const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const mi = @import("mi.zig");

pub const DRAM_ADDR_REG: usize = 0;
pub const CART_ADDR_REG: usize = 1;
pub const RD_LEN_REG: usize = 2;
pub const WR_LEN_REG: usize = 3;
pub const STATUS_REG: usize = 4;
pub const BSD_DOM1_LAT_REG: usize = 5;
pub const BSD_DOM1_PWD_REG: usize = 6;
pub const BSD_DOM1_PGS_REG: usize = 7;
pub const BSD_DOM1_RLS_REG: usize = 8;
pub const BSD_DOM2_LAT_REG: usize = 9;
pub const BSD_DOM2_PWD_REG: usize = 10;
pub const BSD_DOM2_PGS_REG: usize = 11;
pub const BSD_DOM2_RLS_REG: usize = 12;
pub const REGS_COUNT: usize = 13;

pub const STATUS_DMA_BUSY: u32 = 0x01;
pub const STATUS_IO_BUSY: u32 = 0x02;
pub const STATUS_ERROR: u32 = 0x04;
pub const STATUS_INTERRUPT: u32 = 0x08;
pub const STATUS_RESET: u32 = 0x01;
pub const STATUS_CLR_INTR: u32 = 0x02;

pub const DmaHandler = struct {
    read: *const fn (u32, u32, u32) u32,
    write: *const fn (u32, u32, u32) u32,
};

fn no_dma_handler(_: u32) ?DmaHandler {
    return null;
}

pub var dma_handler_for: *const fn (u32) ?DmaHandler = no_dma_handler;

pub var regs: [REGS_COUNT]u32 = @splat(0);

fn reg_of(address: u32) usize {
    return (address & 0x3F) >> 2;
}

fn validate_request() bool {
    if ((regs[STATUS_REG] & (STATUS_DMA_BUSY | STATUS_IO_BUSY)) != 0) {
        regs[STATUS_REG] = regs[STATUS_REG] | STATUS_ERROR;
        return false;
    }

    return true;
}

fn finish_dma(length: u32, cycles: u32) void {
    regs[STATUS_REG] = regs[STATUS_REG] | STATUS_DMA_BUSY;
    regs[DRAM_ADDR_REG] = (regs[DRAM_ADDR_REG] +% length +% 7) & ~@as(u32, 7);
    regs[CART_ADDR_REG] = (regs[CART_ADDR_REG] +% length +% 1) & ~@as(u32, 1);

    cpu.cp0_update_count();
    cpu.interrupt.add_event(cpu.interrupt.PI_INT, cycles);
}

fn dma_read() void {
    if (!validate_request()) {
        return;
    }

    const cart_address = regs[CART_ADDR_REG] & ~@as(u32, 1);
    const dram_address = regs[DRAM_ADDR_REG] & 0xFFFFFE;
    var length = (regs[RD_LEN_REG] & 0x00FFFFFF) + 1;

    if (dma_handler_for(cart_address)) |handler| {
        if (length >= 0x7F and (length & 1) != 0) {
            length = length + 1;
        }

        const cycles = handler.read(dram_address, cart_address, length);
        finish_dma(length, cycles);
    }
}

fn dma_write() void {
    if (!validate_request()) {
        return;
    }

    const cart_address = regs[CART_ADDR_REG] & ~@as(u32, 1);
    const dram_address = regs[DRAM_ADDR_REG] & 0xFFFFFE;
    var length = (regs[WR_LEN_REG] & 0x00FFFFFF) + 1;

    if (dma_handler_for(cart_address)) |handler| {
        if (length >= 0x7F and (length & 1) != 0) {
            length = length + 1;
        }

        if (length <= 0x80) {
            if (length >= (dram_address & 0x7)) {
                length = length - (dram_address & 0x7);
            } else {
                length = 0;
            }
        }

        const cycles = handler.write(dram_address, cart_address, length);
        finish_dma(length, cycles);
    }
}

pub fn poweron() void {
    regs = @splat(0);
}

pub fn read_regs(address: u32) u32 {
    const reg = reg_of(address);
    var value: u32 = 0;

    if (reg < REGS_COUNT) {
        value = regs[reg];
    }

    if (reg == WR_LEN_REG or reg == RD_LEN_REG) {
        value = 0x7F;
    } else if (reg == CART_ADDR_REG) {
        value = value & 0xFFFFFFFE;
    } else if (reg == DRAM_ADDR_REG) {
        value = value & 0xFFFFFE;
    }

    return value;
}

pub fn write_regs(address: u32, value: u32, mask: u32) void {
    const reg = reg_of(address);

    switch (reg) {
        RD_LEN_REG => {
            memory.masked_write(&regs[RD_LEN_REG], value, mask);
            dma_read();
        },
        WR_LEN_REG => {
            memory.masked_write(&regs[WR_LEN_REG], value, mask);
            dma_write();
        },
        STATUS_REG => {
            if ((value & mask & STATUS_CLR_INTR) != 0) {
                regs[STATUS_REG] = regs[STATUS_REG] & ~STATUS_INTERRUPT;
                mi.clear_interrupt(mi.INTR_PI);
            }

            if ((value & mask & STATUS_RESET) != 0) {
                regs[STATUS_REG] = 0;
            }
        },
        BSD_DOM1_LAT_REG, BSD_DOM1_PWD_REG, BSD_DOM1_PGS_REG, BSD_DOM1_RLS_REG, BSD_DOM2_LAT_REG, BSD_DOM2_PWD_REG, BSD_DOM2_PGS_REG, BSD_DOM2_RLS_REG => {
            memory.masked_write(&regs[reg], value & 0xFF, mask);
        },
        else => {
            if (reg < REGS_COUNT) {
                memory.masked_write(&regs[reg], value, mask);
            }
        },
    }
}

pub fn end_of_dma_event() void {
    regs[STATUS_REG] = regs[STATUS_REG] & ~(STATUS_DMA_BUSY | STATUS_IO_BUSY);
    regs[STATUS_REG] = regs[STATUS_REG] | STATUS_INTERRUPT;
    mi.raise_interrupt(mi.INTR_PI);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &regs });
}
