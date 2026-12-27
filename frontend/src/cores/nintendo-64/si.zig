const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const mi = @import("mi.zig");
const rdram = @import("rdram.zig");

pub const DRAM_ADDR_REG: usize = 0;
pub const PIF_ADDR_RD64B_REG: usize = 1;
pub const R2_REG: usize = 2;
pub const R3_REG: usize = 3;
pub const PIF_ADDR_WR64B_REG: usize = 4;
pub const R5_REG: usize = 5;
pub const STATUS_REG: usize = 6;
pub const REGS_COUNT: usize = 7;

pub const STATUS_DMA_BUSY: u32 = 0x0001;
pub const STATUS_IO_BUSY: u32 = 0x0002;
pub const STATUS_DMA_ERROR: u32 = 0x0008;
pub const STATUS_INTERRUPT: u32 = 0x1000;

pub const PIF_RAM_WORDS: usize = 16;

const Direction = enum { none, read, write };

pub const PifHooks = struct {
    set_ram_word: *const fn (usize, u32) void,
    get_ram_word: *const fn (usize) u32,
    update_ram: *const fn () void,
    process_ram: *const fn () void,
};

fn no_set_ram_word(_: usize, _: u32) void {}

fn no_get_ram_word(_: usize) u32 {
    return 0;
}

fn no_pif() void {}

pub var pif: PifHooks = .{
    .set_ram_word = no_set_ram_word,
    .get_ram_word = no_get_ram_word,
    .update_ram = no_pif,
    .process_ram = no_pif,
};

pub var regs: [REGS_COUNT]u32 = @splat(0);
pub var dma_duration: u32 = 0x900;
var direction: Direction = .none;
var random_state: u32 = 0x2545F491;

fn reg_of(address: u32) usize {
    return (address & 0x1F) >> 2;
}

pub fn random_delay() u32 {
    random_state = random_state ^ (random_state << 13);
    random_state = random_state ^ (random_state >> 17);
    random_state = random_state ^ (random_state << 5);
    return random_state % 0x40;
}

fn validate_dma(reg: usize) bool {
    if ((regs[reg] & 0x1FFFFFFF) != 0x1FC007C0) {
        return false;
    }

    if ((regs[STATUS_REG] & STATUS_DMA_BUSY) != 0) {
        regs[STATUS_REG] = regs[STATUS_REG] | STATUS_DMA_ERROR;
        return false;
    }

    return true;
}

fn copy_pif_rdram() void {
    const base = (regs[DRAM_ADDR_REG] & ~@as(u32, 3) & 0xFFFFFF) >> 2;

    for (0..PIF_RAM_WORDS) |index| {
        if (base + index >= rdram.dram.len) {
            break;
        }

        if (direction == .write) {
            pif.set_ram_word(index, rdram.dram[base + index]);
        } else if (direction == .read) {
            rdram.dram[base + index] = pif.get_ram_word(index);
        }
    }
}

fn start_dma(new_direction: Direction) void {
    direction = new_direction;
    cpu.cp0_update_count();
    regs[STATUS_REG] = regs[STATUS_REG] | STATUS_DMA_BUSY;
    cpu.interrupt.add_event(cpu.interrupt.SI_INT, dma_duration + random_delay());
}

fn dma_write() void {
    if (!validate_dma(PIF_ADDR_WR64B_REG)) {
        return;
    }

    direction = .write;
    copy_pif_rdram();
    start_dma(.write);
}

fn dma_read() void {
    if (!validate_dma(PIF_ADDR_RD64B_REG)) {
        return;
    }

    direction = .read;
    pif.update_ram();
    start_dma(.read);
}

pub fn begin_pif_write_io() void {
    direction = .write;
    cpu.cp0_update_count();
    regs[STATUS_REG] = regs[STATUS_REG] | STATUS_DMA_BUSY | STATUS_IO_BUSY;
    cpu.interrupt.add_event(cpu.interrupt.SI_INT, dma_duration);
}

pub fn poweron() void {
    regs = @splat(0);
    direction = .none;
}

pub fn read_regs(address: u32) u32 {
    const reg = reg_of(address);

    if (reg < REGS_COUNT) {
        return regs[reg];
    }

    return 0;
}

pub fn write_regs(address: u32, value: u32, mask: u32) void {
    switch (reg_of(address)) {
        DRAM_ADDR_REG => {
            memory.masked_write(&regs[DRAM_ADDR_REG], value, mask);
        },
        PIF_ADDR_RD64B_REG => {
            memory.masked_write(&regs[PIF_ADDR_RD64B_REG], value, mask);
            dma_read();
        },
        PIF_ADDR_WR64B_REG => {
            memory.masked_write(&regs[PIF_ADDR_WR64B_REG], value, mask);
            dma_write();
        },
        STATUS_REG => {
            regs[STATUS_REG] = regs[STATUS_REG] & ~STATUS_INTERRUPT;
            mi.clear_interrupt(mi.INTR_SI);
        },
        else => {},
    }
}

pub fn end_of_dma_event() void {
    if (direction == .write) {
        pif.process_ram();
    } else if (direction == .read) {
        copy_pif_rdram();
    }

    direction = .none;
    regs[STATUS_REG] = regs[STATUS_REG] & ~(STATUS_DMA_BUSY | STATUS_IO_BUSY);
    regs[STATUS_REG] = regs[STATUS_REG] | STATUS_INTERRUPT;
    mi.raise_interrupt(mi.INTR_SI);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &regs, &dma_duration, &direction, &random_state });
}
