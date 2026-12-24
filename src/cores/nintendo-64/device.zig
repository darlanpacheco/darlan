const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const rdram = @import("rdram.zig");
const rsp = @import("rsp.zig");
const mi = @import("mi.zig");
const vi = @import("vi.zig");
const ai = @import("ai.zig");
const pi = @import("pi.zig");
const ri = @import("ri.zig");
const si = @import("si.zig");
const rdp = @import("rdp.zig");
const cart = @import("cart.zig");
const pif = @import("pif.zig");

pub const MM_RDRAM_DRAM: u32 = 0x00000000;
pub const MM_RDRAM_REGS: u32 = 0x03F00000;
pub const MM_RSP_MEM: u32 = 0x04000000;
pub const MM_RSP_REGS: u32 = 0x04040000;
pub const MM_RSP_REGS2: u32 = 0x04080000;
pub const MM_DPC_REGS: u32 = 0x04100000;
pub const MM_DPS_REGS: u32 = 0x04200000;
pub const MM_MI_REGS: u32 = 0x04300000;
pub const MM_VI_REGS: u32 = 0x04400000;
pub const MM_AI_REGS: u32 = 0x04500000;
pub const MM_PI_REGS: u32 = 0x04600000;
pub const MM_RI_REGS: u32 = 0x04700000;
pub const MM_SI_REGS: u32 = 0x04800000;
pub const MM_CART_ROM: u32 = 0x10000000;
pub const MM_PIF_MEM: u32 = 0x1FC00000;

fn frame_ready() bool {
    return vi.frame_ready;
}

fn pending() bool {
    return mi.pending();
}

pub fn start() void {
    memory.reset();

    memory.map(MM_RDRAM_DRAM, MM_RDRAM_DRAM | 0x3EFFFFF, .{ .read = rdram.read_dram, .write = rdram.write_dram });
    memory.map(MM_RDRAM_REGS, MM_RDRAM_REGS | 0xFFFFF, .{ .read = rdram.read_regs, .write = rdram.write_regs });
    memory.map(MM_RSP_MEM, MM_RSP_MEM | 0xFFFF, .{ .read = rsp.read_mem, .write = rsp.write_mem });
    memory.map(MM_RSP_REGS, MM_RSP_REGS | 0xFFFF, .{ .read = rsp.read_regs, .write = rsp.write_regs });
    memory.map(MM_RSP_REGS2, MM_RSP_REGS2 | 0xFFFF, .{ .read = rsp.read_regs2, .write = rsp.write_regs2 });
    memory.map(MM_DPC_REGS, MM_DPC_REGS | 0xFFFF, .{ .read = rdp.read_dpc, .write = rdp.write_dpc });
    memory.map(MM_DPS_REGS, MM_DPS_REGS | 0xFFFF, .{ .read = rdp.read_dps, .write = rdp.write_dps });
    memory.map(MM_MI_REGS, MM_MI_REGS | 0xFFFF, .{ .read = mi.read_regs, .write = mi.write_regs });
    memory.map(MM_VI_REGS, MM_VI_REGS | 0xFFFF, .{ .read = vi.read_regs, .write = vi.write_regs });
    memory.map(MM_AI_REGS, MM_AI_REGS | 0xFFFF, .{ .read = ai.read_regs, .write = ai.write_regs });
    memory.map(MM_PI_REGS, MM_PI_REGS | 0xFFFF, .{ .read = pi.read_regs, .write = pi.write_regs });
    memory.map(MM_RI_REGS, MM_RI_REGS | 0xFFFF, .{ .read = ri.read_regs, .write = ri.write_regs });
    memory.map(MM_SI_REGS, MM_SI_REGS | 0xFFFF, .{ .read = si.read_regs, .write = si.write_regs });

    memory.map(MM_PIF_MEM, MM_PIF_MEM | 0xFFFF, .{ .read = pif.read_mem, .write = pif.write_mem });
    cart.map();
    pif.start();

    cpu.bus = .{
        .read_word = memory.read_word,
        .write_word = memory.write_word,
        .interrupt_pending = pending,
        .frame_ready = frame_ready,
        .sp_word = rsp.read_mem,
        .rdram = &rdram.dram,
        .rom = cart.get_rom(),
    };

    cpu.interrupt.handlers[cpu.interrupt.HANDLER_VI] = vi.vertical_interrupt_event;
    cpu.interrupt.handlers[cpu.interrupt.HANDLER_SI] = si.end_of_dma_event;
    cpu.interrupt.handlers[cpu.interrupt.HANDLER_PI] = pi.end_of_dma_event;
    cpu.interrupt.handlers[cpu.interrupt.HANDLER_AI] = ai.end_of_dma_event;
    cpu.interrupt.handlers[cpu.interrupt.HANDLER_SP] = rsp.interrupt_event;
    cpu.interrupt.handlers[cpu.interrupt.HANDLER_DP] = rdp.interrupt_event;
    cpu.interrupt.handlers[cpu.interrupt.HANDLER_RSP_DMA] = rsp.end_of_dma_event;
}

pub fn poweron() void {
    rdram.poweron();
    cpu.poweron();

    if (cart.system == .pal) {
        vi.set_standard(vi.CLOCK_PAL, 50);
    } else {
        vi.set_standard(vi.CLOCK_NTSC, 60);
    }

    rsp.poweron();
    rdp.poweron();
    ai.poweron();
    mi.poweron();
    pi.poweron();
    ri.poweron();
    si.poweron();
    vi.poweron();
    cart.poweron();
    pif.poweron();
}

pub fn boot() void {
    pif.boot();
    cpu.start(0xA4000040);
}
