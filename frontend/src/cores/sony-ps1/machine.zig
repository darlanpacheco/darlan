const bus = @import("bus.zig");
const card = @import("card.zig");
const cdc = @import("cdc.zig");
const cpu = @import("cpu/x86_64/r3000.zig");
const disc = @import("disc.zig");
const dma = @import("dma.zig");
const events = @import("events.zig");
const gpu = @import("gpu.zig");
const irq = @import("irq.zig");
const mdec = @import("mdec.zig");
const pad = @import("pad.zig");
const sio = @import("sio.zig");
const timer = @import("timer.zig");

pub fn power() void {
    bus.power();
    cpu.power();
    events.reset();
    timer.power();
    dma.power();
    pad.power();
    sio.power();
    mdec.power();
    cdc.power();
    gpu.power();
    irq.power();
    events.force(0);
}

pub fn load(content: []const u8) bool {
    if (!disc.open(content)) {
        return false;
    }
    power();
    return true;
}

pub fn run_frame() void {
    gpu.start_frame();
    events.start_frame();
    const timestamp = cpu.run(0);
    events.force(timestamp);
    timer.reset_time();
    dma.reset_time();
    cdc.reset_time();
    gpu.reset_time();
    pad.reset_time();
    events.rebase(timestamp);
    cpu.last_check_ts = 0;
}

pub fn unload() void {
    disc.close();
    card.changed = false;
}
