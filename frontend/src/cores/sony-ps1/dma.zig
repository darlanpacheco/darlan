const bus = @import("bus.zig");
const cdc = @import("cdc.zig");
const cpu = @import("cpu/x86_64/r3000.zig");
const events = @import("events.zig");
const gpu = @import("gpu.zig");
const irq = @import("irq.zig");
const mdec = @import("mdec.zig");
const spu = @import("spu.zig");

const EVENT_CYCLES = 128;

const MDEC_IN = 0;
const MDEC_OUT = 1;
const GPU = 2;
const CD = 3;
const SPU = 4;
const EXPANSION = 5;
const ORDERING = 6;

const ENABLE: u32 = 1 << 24;
const FINISH: u32 = 0x11 << 24;

const Channel = struct {
    base: u32 = 0,
    block: u32 = 0,
    control: u32 = 0,
    current: u32 = 0,
    words: u16 = 0,
    clock: i32 = 0,
};

var channels: [7]Channel = @splat(.{});
var cycle_counter: i32 = EVENT_CYCLES;
var enables: u32 = 0;
var interrupt_control: u32 = 0;
var interrupt_status: u32 = 0;
var irq_out = false;
var last: i32 = 0;
pub var cycle_steal: i32 = 0;

pub fn power() void {
    channels = @splat(.{});
    last = 0;
    cycle_counter = EVENT_CYCLES;
    enables = 0;
    interrupt_control = 0;
    interrupt_status = 0;
    cycle_steal = 0;
    update_irq();
}

pub fn reset_time() void {
    last = 0;
}

fn update_irq() void {
    irq_out = interrupt_status != 0 and (interrupt_control >> 23) & 1 != 0;
    irq_out = irq_out or (interrupt_control >> 15) & 1 != 0;
    irq.set(irq.DMA, irq_out);
}

fn ready(ch: usize, mode: u32) bool {
    if (enables & (@as(u32, 8) << @intCast(ch * 4)) == 0) {
        return false;
    }
    return switch (ch) {
        MDEC_IN => mdec.can_write(),
        MDEC_OUT => mdec.can_read(),
        GPU => mode & 1 == 0 or gpu.dma_can_write(),
        CD, SPU => true,
        ORDERING => channels[ch].control & (1 << 28) != 0,
        else => false,
    };
}

fn update_halt() void {
    var halt = false;
    var steal: i32 = 0;
    for (&channels) |*c| {
        if (c.control & ENABLE != 0 and c.control & (7 << 8) == 0 and c.words > 0) {
            halt = true;
            break;
        }
    }
    const g = &channels[GPU];
    if (g.control & ENABLE != 0 and g.control & 0x701 == 0x201) {
        if (g.words != 0 or (enables & (8 << (GPU * 4)) != 0 and gpu.dma_can_write())) {
            halt = true;
        }
    }
    if (!halt and g.control & ENABLE != 0 and g.control & 0x700 == 0x200 and ready(GPU, g.control)) {
        steal = @intCast(g.block & 0xffff);
        if (steal > 0) {
            steal = steal - 1;
        }
    }
    cycle_steal = @min(steal, 200);
    cpu.set_halt(halt);
}

fn transfer(ch: usize, mode: u32, value: *u32, offset: *u32) void {
    var overhead: i32 = 0;
    const to_device = mode & 1 != 0;
    const c = &channels[ch];
    switch (ch) {
        MDEC_IN => {
            if (to_device) {
                mdec.dma_write(value.*);
            } else {
                value.* = 0;
            }
        },
        MDEC_OUT => {
            if (!to_device) {
                value.* = mdec.dma_read(offset);
            }
        },
        GPU => {
            if (to_device) {
                gpu.write_dma(value.*, c.current);
            } else {
                value.* = gpu.read_dma();
            }
        },
        CD => {
            if (!to_device) {
                overhead = 8;
                value.* = cdc.dma_read();
            }
        },
        SPU => {
            overhead = 47;
            if (to_device) {
                spu.write_dma(value.*);
            } else {
                value.* = spu.read_dma();
            }
        },
        EXPANSION => {
            if (!to_device) {
                value.* = 0;
            }
        },
        else => {
            if (c.words == 1) {
                value.* = 0xffffff;
            } else if (c.current & 0x800000 != 0) {
                value.* = (c.current -% 4) & 0xffffff;
            } else {
                value.* = (c.current -% 4) & (bus.RAM_SIZE - 1);
            }
        },
    }
    const slow: i32 = if (mode & 0x100 != 0) 7 else 0;
    c.clock = c.clock - @max(overhead, slow);
}

fn complete(ch: usize) void {
    channels[ch].control = channels[ch].control & ~FINISH;
    if (interrupt_control & (@as(u32, 1) << @intCast(16 + ch)) != 0) {
        interrupt_status = interrupt_status | (@as(u32, 1) << @intCast(ch));
        update_irq();
    }
}

fn bus_error(ch: usize) void {
    channels[ch].control = channels[ch].control & ~FINISH;
    interrupt_control = interrupt_control | 0x8000;
    update_irq();
}

fn run_channel(clocks: i32, ch: usize) void {
    const c = &channels[ch];
    const mode = c.control & ~FINISH;
    c.clock = c.clock +| clocks;
    for (0..1 << 24) |_| {
        if (c.clock <= 0) {
            break;
        }
        var payload = true;
        if (c.words == 0) {
            if (c.control & ENABLE == 0 or !ready(ch, mode)) {
                break;
            }
            c.current = c.base;
            if (mode & (1 << 10) != 0) {
                if (c.current == 0xffffff) {
                    complete(ch);
                    break;
                }
                if (c.current & 0x800000 != 0) {
                    bus_error(ch);
                    break;
                }
                const header = bus.ram_word(c.current);
                c.current = (c.current + 4) & 0xffffff;
                c.words = @intCast(header >> 24);
                c.base = header & 0xffffff;
                c.clock = c.clock - @as(i32, if (c.words != 0) 15 else 10);
                payload = false;
            } else {
                c.words = @truncate(c.block);
                if (mode & (1 << 9) != 0) {
                    if (ch == GPU) {
                        c.clock = c.clock - 7;
                    }
                    c.block = (c.block & 0xffff) | ((c.block -% (1 << 16)) & 0xffff0000);
                }
            }
        } else if (mode & 0x100 != 0) {
            c.current = c.base;
            c.words = @truncate(c.block);
        }
        if (payload) {
            var value: u32 = 0;
            var offset: u32 = 0;
            if (c.current & 0x800000 != 0) {
                bus_error(ch);
                break;
            }
            if (mode & 1 != 0) {
                value = bus.ram_word(c.current);
            }
            transfer(ch, mode, &value, &offset);
            if (mode & 1 == 0) {
                bus.set_ram_word(c.current +% (offset << 2), value);
            }
            c.current = if (mode & 2 != 0) (c.current -% 4) & 0xffffff else (c.current +% 4) & 0xffffff;
            c.words = c.words -% 1;
            c.clock = c.clock - 1;
        }
        if (mode & 0x100 != 0) {
            c.base = c.current;
            c.block = (c.block & 0xffff0000) | c.words;
        }
        if (c.words == 0) {
            if (c.control & ENABLE == 0) {
                break;
            }
            var end = false;
            switch ((mode >> 9) & 0x3) {
                0 => end = true,
                1 => {
                    c.base = c.current;
                    end = (c.block >> 16) == 0;
                },
                else => end = c.base == 0xffffff,
            }
            if (end) {
                complete(ch);
                break;
            }
        }
    }
    if (c.clock > 0) {
        c.clock = 0;
    }
}

fn next_time(timestamp: i32) i32 {
    return timestamp + cycle_counter;
}

pub fn update(timestamp: i32) i32 {
    const clocks = timestamp - last;
    last = timestamp;
    mdec.run(clocks);
    for (0..7) |i| {
        const c = &channels[i];
        if (c.control & ENABLE == 0 and c.words == 0) {
            c.clock = @min(0, c.clock +| clocks);
            continue;
        }
        run_channel(clocks, i);
    }
    cycle_counter = cycle_counter - clocks;
    if (cycle_counter <= 0) {
        cycle_counter = EVENT_CYCLES + @rem(cycle_counter, EVENT_CYCLES);
    }
    update_halt();
    return next_time(timestamp);
}

pub fn write(timestamp: i32, address: u32, data: u32) void {
    const ch = (address & 0x7f) >> 4;
    const value = data << @intCast((address & 3) * 8);
    var reschedule = false;
    _ = update(timestamp);
    switch (address & 0xc) {
        0x0 => {
            if (ch == 7) {
                enables = value;
                update_halt();
            } else {
                channels[ch].base = value & 0xffffff;
                reschedule = true;
            }
        },
        0x4 => {
            if (ch == 7) {
                interrupt_control = value & 0x00ff803f;
                interrupt_status = interrupt_status & ~(value >> 24);
                update_irq();
            } else {
                channels[ch].block = value;
                reschedule = true;
            }
        },
        else => {
            if (ch == 7) {
                return;
            }
            const c = &channels[ch];
            if (c.control & ENABLE != 0) {
                const base = c.base;
                const block = c.block;
                c.control = c.control & ~ENABLE;
                run_channel(128 * 16, ch);
                c.words = 0;
                if (value & ENABLE != 0) {
                    c.base = base;
                    c.block = block;
                }
            }
            c.control = if (ch == ORDERING) (value & 0x51000000) | 0x2 else value & 0x71770703;
            if (value & ENABLE != 0) {
                c.words = 0;
                c.clock = 0;
                run_channel(EVENT_CYCLES / 2, ch);
            }
            update_halt();
            reschedule = true;
        },
    }
    if (reschedule) {
        events.set(events.DMA, next_time(timestamp));
    }
}

pub fn read(address: u32) u32 {
    const ch = (address & 0x7f) >> 4;
    var value: u32 = 0;
    if (ch == 7) {
        switch (address & 0xc) {
            0x0 => value = enables,
            0x4 => value = interrupt_control | (interrupt_status << 24) | (@as(u32, @intFromBool(irq_out)) << 31),
            else => {},
        }
    } else {
        switch (address & 0xc) {
            0x0 => value = channels[ch].base,
            0x4 => value = channels[ch].block,
            else => value = channels[ch].control,
        }
    }
    return value >> @intCast((address & 3) * 8);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &channels,
        &cycle_counter,
        &enables,
        &interrupt_control,
        &interrupt_status,
        &irq_out,
        &last,
        &cycle_steal,
    });
}
