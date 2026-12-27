const gba = @import("gba.zig");
const io = @import("io.zig");
const timing = @import("timing.zig");
const dma = @import("dma.zig");
const renderer = @import("renderer.zig");

pub const HORIZONTAL_PIXELS: u32 = 240;
pub const VERTICAL_PIXELS: u32 = 160;
pub const VERTICAL_TOTAL_PIXELS: u32 = 228;

const HDRAW_LENGTH: i32 = 1008;
const HBLANK_LENGTH: i32 = 224;

const DISPSTAT_IN_VBLANK: u32 = 0x0001;
const DISPSTAT_IN_HBLANK: u32 = 0x0002;
const DISPSTAT_VCOUNTER: u32 = 0x0004;
const DISPSTAT_VBLANK_IRQ: u32 = 0x0008;
const DISPSTAT_HBLANK_IRQ: u32 = 0x0010;
const DISPSTAT_VCOUNTER_IRQ: u32 = 0x0020;

const VSTALL_A2: u32 = 0x100;
const VSTALL_A3: u32 = 0x200;
const VSTALL_B: u32 = 0x400;

pub var palette: [0x400]u8 align(4) = @splat(0);
pub var vram: [0x18000]u8 align(4) = @splat(0);
pub var oam: [0x400]u8 align(4) = @splat(0);

pub var stall_mask: u32 = 0;
pub var vcount: u32 = 0;
pub var frame_counter: u32 = 0;
pub var frame_ready: bool = false;

pub var event: timing.Event = .{ .callback = &start_hblank, .priority = 8 };

pub fn start() void {
    renderer.start();
}

pub fn reset() void {
    vcount = 0x7E;
    io.registers[io.REG_VCOUNT] = vcount;

    event.callback = &start_hblank;
    timing.schedule(&gba.timing_state, &event, 120);

    frame_counter = 0;
    stall_mask = 0;
    frame_ready = false;

    @memset(&palette, 0);
    @memset(&oam, 0);
    @memset(&vram, 0);

    renderer.reset();
}

pub fn write_register(address: u32, value: u32) u32 {
    return renderer.write_register(address, value);
}

pub fn write_palette(address: u32, value: u32) void {
    renderer.write_palette(address, value);
}

pub fn invalidate_picture() void {
    renderer.invalidate();
}

pub fn write_vram(_: u32) void {
    renderer.write_vram();
}

pub fn write_oam(_: u32) void {
    renderer.write_oam();
}

pub fn reset_renderer() void {
    renderer.reset();
    _ = renderer.write_register(io.ADDRESS_DISPCNT, io.registers[io.REG_DISPCNT]);

    var address: u32 = io.ADDRESS_BG0CNT;
    for (0..64) |_| {
        if (address >= io.ADDRESS_SOUND1CNT_LO) {
            break;
        }
        _ = renderer.write_register(address, io.registers[address >> 1]);
        address = address + 2;
    }
}

fn get_vcount_setting(dispstat: u32) u32 {
    return (dispstat >> 8) & 0xFF;
}

pub fn write_dispstat(value: u32) u32 {
    var dispstat = io.registers[io.REG_DISPSTAT] & 0x7;
    dispstat = dispstat | (value & 0xFFF8);

    if (vcount == get_vcount_setting(dispstat)) {
        if (dispstat & DISPSTAT_VCOUNTER_IRQ != 0 and dispstat & DISPSTAT_VCOUNTER == 0) {
            gba.raise_irq(gba.IRQ_VCOUNTER, 0);
        }
        dispstat = dispstat | DISPSTAT_VCOUNTER;
    } else {
        dispstat = dispstat & ~DISPSTAT_VCOUNTER;
    }

    return dispstat;
}

fn start_hdraw(target: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    const late: i32 = @intCast(cycles_late);

    event.callback = &start_hblank;
    timing.schedule(target, &event, HDRAW_LENGTH - late);

    vcount = vcount + 1;
    if (vcount == VERTICAL_TOTAL_PIXELS) {
        vcount = 0;
    }
    io.registers[io.REG_VCOUNT] = vcount;

    if (vcount < VERTICAL_PIXELS) {
        stall_mask = calculate_stall_mask(io.registers[io.REG_DISPCNT]);
    }

    var dispstat = io.registers[io.REG_DISPSTAT];
    dispstat = dispstat & ~DISPSTAT_IN_HBLANK;

    if (vcount == get_vcount_setting(dispstat)) {
        dispstat = dispstat | DISPSTAT_VCOUNTER;
        if (dispstat & DISPSTAT_VCOUNTER_IRQ != 0) {
            gba.raise_irq(gba.IRQ_VCOUNTER, cycles_late);
        }
    } else {
        dispstat = dispstat & ~DISPSTAT_VCOUNTER;
    }
    io.registers[io.REG_DISPSTAT] = dispstat;

    if (vcount == 0) {
        gba.frame_started();
    } else if (vcount == VERTICAL_PIXELS) {
        io.registers[io.REG_DISPSTAT] = dispstat | DISPSTAT_IN_VBLANK;
        renderer.finish_frame();
        dma.run_vblank(-late);
        if (dispstat & DISPSTAT_VBLANK_IRQ != 0) {
            gba.raise_irq(gba.IRQ_VBLANK, cycles_late);
        }
        gba.frame_ended();
        frame_counter = frame_counter +% 1;
        frame_ready = true;
        gba.interrupt();
    } else if (vcount == VERTICAL_TOTAL_PIXELS - 1) {
        io.registers[io.REG_DISPSTAT] = dispstat & ~DISPSTAT_IN_VBLANK;
    }
}

fn start_hblank(target: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    const late: i32 = @intCast(cycles_late);

    event.callback = &start_hdraw;
    timing.schedule(target, &event, HBLANK_LENGTH - late);

    var dispstat = io.registers[io.REG_DISPSTAT];
    dispstat = dispstat | DISPSTAT_IN_HBLANK;

    if (vcount < VERTICAL_PIXELS) {
        renderer.draw_scanline(vcount);
        dma.run_hblank(-late);
    }
    if (vcount >= 2 and vcount < VERTICAL_PIXELS + 2) {
        dma.run_display_start(-late);
    }
    if (dispstat & DISPSTAT_HBLANK_IRQ != 0) {
        gba.raise_irq(gba.IRQ_HBLANK, @bitCast(late - 6));
    }

    stall_mask = 0;
    io.registers[io.REG_DISPSTAT] = dispstat;
}

fn get_tile_stall(background: u5) u32 {
    if (io.registers[(io.ADDRESS_BG0CNT >> 1) + background] & 0x80 != 0) {
        return @as(u32, 0x010) << background;
    }

    return @as(u32, 0x011) << background;
}

fn calculate_stall_mask(dispcnt: u32) u32 {
    if (dispcnt & 0x80 != 0) {
        return 0;
    }

    var mask: u32 = 0;
    const mode = dispcnt & 7;

    if (mode == 0) {
        for (0..4) |index| {
            if (dispcnt & (@as(u32, 0x100) << @intCast(index)) != 0) {
                mask = mask | get_tile_stall(@intCast(index));
            }
        }
    } else if (mode == 1) {
        for (0..2) |index| {
            if (dispcnt & (@as(u32, 0x100) << @intCast(index)) != 0) {
                mask = mask | get_tile_stall(@intCast(index));
            }
        }
        if (dispcnt & 0x400 != 0) {
            mask = mask | VSTALL_A2;
        }
    } else if (mode == 2) {
        if (dispcnt & 0x400 != 0) {
            mask = mask | VSTALL_A2;
        }
        if (dispcnt & 0x800 != 0) {
            mask = mask | VSTALL_A3;
        }
    } else if (mode <= 5) {
        if (dispcnt & 0x400 != 0) {
            mask = mask | VSTALL_B;
        }
    }

    return mask;
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &palette,
        &vram,
        &oam,
        &stall_mask,
        &vcount,
        &frame_counter,
        &frame_ready,
    });
}

pub fn scheduled_event() *timing.Event {
    return &event;
}
