const cpu = @import("cpu.zig");
const cart = @import("cart.zig");
const sound = @import("sound.zig");
const vdp = @import("vdp.zig");
const multitap = @import("multitap.zig");

const m68000 = cpu.m68000;
const z80 = cpu.z80;

const NTSC_CLOCK: i64 = 53693175;
const PAL_CLOCK: i64 = 53203424;
const SIX_BUTTON_TIMEOUT: i64 = 8192 * 7;

pub const PLAYERS: usize = 8;

pub var pads: [PLAYERS]u32 = @splat(0);
pub var players: u32 = 1;

var main_cpu: m68000.Cpu = undefined;
var sound_cpu: z80.Cpu = undefined;
var work_ram: [0x10000]u8 = @splat(0);
var sound_ram: [0x2000]u8 = @splat(0);
var bus_request = false;
var sound_released = false;
var bus_acknowledge: u32 = 1;
var bank: u32 = 0;
var open_bus: u32 = 0;
var now: i64 = 0;
var sound_last: i64 = 0;
var sound_budget: i64 = 0;
var total_time: i64 = 0;

var port_data: [3]u8 = @splat(0);
var port_bus: [3]u8 = @splat(0x7F);
var port_control: [3]u8 = @splat(0);
var port_transmit: [3]u8 = .{ 0xFF, 0xFF, 0xFB };
var port_serial: [3]u8 = @splat(0);

const Pad = struct {
    count: u32 = 0,
    old_select: bool = false,
    timeout: i64 = 0,
    last: i64 = 0,
};

var pad_state: [PLAYERS]Pad = @splat(.{});
var team_players: [2]multitap.TeamPlayer = @splat(.{});
var four_way: multitap.FourWay = .{};

fn overseas() bool {
    if ((cart.region & 4) != 0) {
        return true;
    }
    if ((cart.region & 1) != 0) {
        return false;
    }
    return (cart.region & 2) == 0;
}

fn is_pal() bool {
    if ((cart.region & 5) != 0) {
        return false;
    }
    return (cart.region & 10) != 0;
}

pub fn clock() i64 {
    return if (is_pal()) PAL_CLOCK else NTSC_CLOCK;
}

pub fn frames_per_second() f64 {
    const lines: f64 = if (is_pal()) 313.0 else 262.0;
    return @as(f64, @floatFromInt(clock())) / (lines * 3420.0);
}

pub fn reset() void {
    work_ram = @splat(0);
    sound_ram = @splat(0);
    bus_request = false;
    sound_released = false;
    bus_acknowledge = 1;
    bank = 0;
    open_bus = 0;
    now = 0;
    sound_last = 0;
    sound_budget = 0;
    total_time = 0;
    port_data = @splat(0);
    port_bus = @splat(0x7F);
    port_control = @splat(0);
    port_transmit = .{ 0xFF, 0xFF, 0xFB };
    port_serial = @splat(0);
    pad_state = @splat(.{});
    team_players = @splat(.{});
    four_way = .{};
    cart.reset();
    vdp.reset(is_pal());
    sound.reset(clock());
    sound_cpu = z80.init(.{
        .read = sound_read,
        .write = sound_write,
        .fetch = sound_read,
        .read_port = sound_read_port,
        .write_port = sound_write_port,
        .acknowledge = sound_acknowledge,
    });
    z80.reset(&sound_cpu);
    main_cpu = m68000.init(.{
        .read8 = read8,
        .read16 = read16,
        .fetch16 = read16,
        .write8 = write8,
        .write16 = write16,
        .acknowledge = acknowledge,
        .reset = reset_line,
    });
    main_cpu.tas_memory_write = false;
    m68000.reset(&main_cpu);
}

pub fn set_main_interrupt(level: u32) void {
    m68000.set_irq(&main_cpu, level);
}

pub fn set_sound_interrupt(asserted: bool) void {
    z80.set_irq(&sound_cpu, asserted);
}

fn run_sound() void {
    if (sound_released and !bus_request) {
        sound_budget = sound_budget + now - sound_last;
        if (sound_budget > 0) {
            const cycles = @divTrunc(sound_budget + 14, 15);
            const ran = z80.run(&sound_cpu, @intCast(cycles));
            sound_budget = sound_budget - @as(i64, ran) * 15;
        }
    }
    sound_last = now;
}

pub fn run_frame() void {
    vdp.frame_done = false;
    for (0..1 << 22) |_| {
        if (vdp.frame_done) {
            break;
        }
        var used: i32 = 4;
        if (!vdp.suspended) {
            main_cpu.cycles = 0;
            m68000.step(&main_cpu);
            if (main_cpu.cycles < 0) {
                used = -main_cpu.cycles;
            }
        }
        now = now + @as(i64, used) * 7;
        run_sound();
        vdp.run(now);
    }
    sound.end_frame(now);
    total_time = total_time + now;
    vdp.reset_time(now);
    now = 0;
    sound_last = 0;
}

fn acknowledge(level: u32) u32 {
    vdp.acknowledge(level);
    return m68000.AUTOVECTOR;
}

fn reset_line() void {}

fn unused16() u32 {
    const values = [3]u32{ 0, 0x7FFF, 0xFFFF };
    const value = values[open_bus];
    open_bus = (open_bus + 1) % 3;
    return value;
}

fn floating16(address: u32) u32 {
    const value = unused16();
    if (address >= 0xC00000) {
        return value;
    }
    return value & 0xFF00;
}

fn floating8(address: u32) u32 {
    const value = floating16(address);
    if ((address & 1) != 0) {
        return value & 0xFF;
    }
    return value >> 8;
}

fn ram_word(address: u32) u32 {
    const at = address & 0xFFFE;
    return (@as(u32, work_ram[at]) << 8) | work_ram[at + 1];
}

fn cart_read8(address: u32) u32 {
    if (cart.read8(address)) |value| {
        return value;
    }
    return floating8(address);
}

fn cart_read16(address: u32) u32 {
    if (cart.read16(address)) |value| {
        return value;
    }
    return floating16(address);
}

fn z80_bus_owned() bool {
    return bus_acknowledge != 1;
}

fn sound_area_read(address: u32) u32 {
    return switch (address & 0x6000) {
        0x0000, 0x2000 => sound_ram[address & 0x1FFF],
        0x4000 => sound.read_fm(now),
        else => 0xFF,
    };
}

fn read8(address: u32) u32 {
    switch (address >> 21) {
        0, 1, 2, 3 => return cart_read8(address),
        7 => return work_ram[address & 0xFFFF],
        5 => {
            if (address <= 0xA0FFFF) {
                if (!z80_bus_owned()) {
                    return floating8(address);
                }
                return sound_area_read(address);
            }
            switch ((address >> 8) & 0xFF) {
                0x00 => {
                    if (address <= 0xA1001F) {
                        return io_read((address >> 1) & 0x0F);
                    }
                    return floating8(address);
                },
                0x11 => {
                    if ((address & 1) == 0) {
                        return bus_acknowledge | (floating8(address) & 0xFE);
                    }
                    return floating8(address);
                },
                0x12, 0x13, 0x20, 0x30 => return cart_read8(address),
                else => return 0xFF,
            }
        },
        6 => {
            if ((address & 0xE700E0) != 0xC00000) {
                return 0xFF;
            }
            return switch (address & 0x1F) {
                0x00, 0x02 => vdp.read_data() >> 8,
                0x01, 0x03 => vdp.read_data() & 0xFF,
                0x04, 0x06 => (floating8(address) & 0xFC) | (vdp.read_control() >> 8),
                0x05, 0x07 => vdp.read_control() & 0xFF,
                0x08, 0x0A, 0x0C, 0x0E => vdp.read_hv_counter(now) >> 8,
                0x09, 0x0B, 0x0D, 0x0F => vdp.read_hv_counter(now) & 0xFF,
                0x10...0x17 => 0xFF,
                else => floating8(address),
            };
        },
        else => return 0xFF,
    }
}

fn read16(input: u32) u32 {
    const address = input & 0xFFFFFE;
    switch (address >> 21) {
        0, 1, 2, 3 => return cart_read16(address),
        7 => return ram_word(address),
        5 => {
            if (address <= 0xA0FFFF) {
                if (!z80_bus_owned()) {
                    return floating16(address);
                }
                const value = sound_area_read(address);
                return (value << 8) | value;
            }
            if (address <= 0xA1001F) {
                const value = io_read((address >> 1) & 0x0F);
                return (value << 8) | value;
            }
            return switch ((address >> 8) & 0xFF) {
                0x10 => floating16(address),
                0x11 => (floating16(address) & 0xFEFF) | (bus_acknowledge << 8),
                0x12, 0x13, 0x20, 0x30 => cart_read16(address),
                else => 0xFFFF,
            };
        },
        6 => {
            if ((address & 0xE700E0) != 0xC00000) {
                return 0xFFFF;
            }
            return switch (address & 0x1F) {
                0x00, 0x02 => vdp.read_data(),
                0x04, 0x06 => vdp.read_control() | (floating16(address) & 0xFC00),
                0x08, 0x0A, 0x0C, 0x0E => vdp.read_hv_counter(now),
                0x10, 0x12, 0x14, 0x16 => 0xFFFF,
                else => floating16(address),
            };
        },
        else => return 0xFFFF,
    }
}

pub fn dma_read(address: u32) u32 {
    switch ((address >> 21) & 7) {
        0, 1, 2, 3 => return cart_read16(address),
        4, 6, 7 => return ram_word(address),
        else => {
            if (address <= 0xA0FFFF) {
                return if (bus_acknowledge == 0) 0xFFFF else ram_word(address);
            }
            if (address <= 0xA1001F) {
                const value = io_read((address >> 1) & 0x0F);
                return (value << 8) | value;
            }
            return ram_word(address);
        },
    }
}

fn set_bus_request(state: u32) void {
    bus_request = (state & 1) != 0;
    bus_acknowledge = 1 ^ @as(u32, @intFromBool(bus_request and sound_released));
}

fn set_sound_reset(state: u32) void {
    sound_released = (state & 1) != 0;
    bus_acknowledge = 1 ^ @as(u32, @intFromBool(bus_request and sound_released));
    sound.set_fm_reset(now, !sound_released);
    if (!sound_released) {
        z80.reset(&sound_cpu);
    }
}

fn shift_bank(state: u32) void {
    bank = ((bank >> 1) | ((state & 1) << 23)) & 0xFF8000;
}

fn write8(address: u32, value: u32) void {
    const byte: u8 = @truncate(value);
    switch (address >> 21) {
        0, 1, 2, 3 => cart.write8(address, value),
        7 => work_ram[address & 0xFFFF] = byte,
        6 => {
            if ((address & 0xE700E0) != 0xC00000) {
                return;
            }
            switch (address & 0x1F) {
                0x00...0x03 => vdp.write_data((value << 8) | value),
                0x04...0x07 => vdp.write_control((value << 8) | value),
                0x11, 0x13, 0x15, 0x17 => sound.write_psg(now, byte),
                else => {},
            }
        },
        5 => {
            if (address <= 0xA0FFFF) {
                if (!z80_bus_owned()) {
                    return;
                }
                switch (address & 0x6000) {
                    0x0000, 0x2000 => sound_ram[address & 0x1FFF] = byte,
                    0x4000 => sound.write_fm(now, address & 3, value),
                    else => {
                        if ((address & 0xFF00) == 0x6000) {
                            shift_bank(value);
                        }
                    },
                }
                return;
            }
            if (address <= 0xA1001F) {
                if ((address & 1) != 0) {
                    io_write((address >> 1) & 0x0F, byte);
                }
                return;
            }
            switch ((address >> 8) & 0xFF) {
                0x11 => {
                    if ((address & 1) == 0) {
                        set_bus_request(value);
                    }
                },
                0x12 => set_sound_reset(value),
                0x13, 0x20, 0x30 => cart.write8(address, value),
                else => {},
            }
        },
        else => {},
    }
}

fn write16(input: u32, value: u32) void {
    const address = input & 0xFFFFFE;
    switch (address >> 21) {
        0, 1, 2, 3 => cart.write16(address, value),
        7 => {
            const at = address & 0xFFFE;
            work_ram[at] = @truncate(value >> 8);
            work_ram[at + 1] = @truncate(value);
        },
        6 => {
            if ((address & 0xE700E0) != 0xC00000) {
                return;
            }
            switch (address & 0x1C) {
                0x00 => vdp.write_data(value),
                0x04 => vdp.write_control(value),
                0x10, 0x14 => sound.write_psg(now, @truncate(value)),
                else => {},
            }
        },
        5 => {
            if (address <= 0xA0FFFF) {
                if (!z80_bus_owned()) {
                    return;
                }
                switch (address & 0x6000) {
                    0x0000, 0x2000 => sound_ram[address & 0x1FFF] = @truncate(value >> 8),
                    0x4000 => sound.write_fm(now, address & 3, (value >> 8) & 0xFF),
                    else => {
                        if ((address & 0x7F00) == 0x6000) {
                            shift_bank(value >> 8);
                        }
                    },
                }
                return;
            }
            if (address <= 0xA1001F) {
                io_write((address >> 1) & 0x0F, @truncate(value));
                return;
            }
            switch ((address >> 8) & 0xFF) {
                0x11 => set_bus_request(value >> 8),
                0x12 => set_sound_reset(value >> 8),
                0x13, 0x20, 0x30 => cart.write16(address, value),
                else => {},
            }
        },
        else => {},
    }
}

fn sound_vdp_read(address: u32) u32 {
    return switch (address & 0x1F) {
        0x00, 0x02 => (vdp.read_data() >> 8) & 0xFF,
        0x01, 0x03 => vdp.read_data() & 0xFF,
        0x04, 0x06 => 0xFC | ((vdp.read_control() >> 8) & 3),
        0x05, 0x07 => vdp.read_control() & 0xFF,
        0x08, 0x0A, 0x0C, 0x0E => (vdp.read_hv_counter(now) >> 8) & 0xFF,
        0x09, 0x0B, 0x0D, 0x0F => vdp.read_hv_counter(now) & 0xFF,
        else => 0xFF,
    };
}

fn sound_vdp_write(address: u32, value: u32) void {
    switch (address & 0x1F) {
        0x00...0x03 => vdp.write_data((value << 8) | value),
        0x04...0x07 => vdp.write_control((value << 8) | value),
        0x11, 0x13, 0x15, 0x17 => sound.write_psg(now, @truncate(value)),
        else => {},
    }
}

fn banked_read(address: u32) u32 {
    switch (address >> 21) {
        0, 1, 2, 3 => return cart_read8(address),
        5 => {
            if (address <= 0xA0FFFF) {
                return 0xFF;
            }
            return switch ((address >> 8) & 0xFF) {
                0x00 => if (address <= 0xA1001F) io_read((address >> 1) & 0x0F) else (address & 1) ^ 1,
                0x11 => 0xFF,
                0x12, 0x13, 0x20, 0x30 => cart_read8(address),
                else => 0xFF,
            };
        },
        6 => {
            if ((address & 0xE700E0) != 0xC00000) {
                return 0xFF;
            }
            return sound_vdp_read(address);
        },
        else => return 0xFF,
    }
}

fn banked_write(address: u32, value: u32) void {
    switch (address >> 21) {
        0, 1, 2, 3 => cart.write8(address, value),
        5 => {
            if (address <= 0xA0FFFF) {
                return;
            }
            switch ((address >> 8) & 0xFF) {
                0x00 => {
                    if (address <= 0xA1001F) {
                        io_write((address >> 1) & 0x0F, @truncate(value));
                    }
                },
                0x11 => {
                    if ((address & 1) == 0) {
                        set_bus_request(value);
                    }
                },
                0x12 => {
                    if ((address & 1) == 0) {
                        set_sound_reset(value);
                    }
                },
                0x13, 0x20, 0x30 => cart.write8(address, value),
                else => {},
            }
        },
        6 => {
            if ((address & 0xE700E0) == 0xC00000) {
                sound_vdp_write(address, value);
            }
        },
        7 => work_ram[address & 0xFFFF] = @truncate(value),
        else => {},
    }
}

fn sound_read(address: u32) u32 {
    return switch ((address >> 13) & 7) {
        0, 1 => sound_ram[address & 0x1FFF],
        2 => sound.read_fm(now),
        3 => if ((address & 0xFF00) == 0x7F00) sound_vdp_read(address) else 0xFF,
        else => banked_read(bank | (address & 0x7FFF)),
    };
}

fn sound_write(address: u32, value: u32) void {
    switch ((address >> 13) & 7) {
        0, 1 => sound_ram[address & 0x1FFF] = @truncate(value),
        2 => sound.write_fm(now, address & 3, value),
        3 => {
            if ((address & 0xFF00) == 0x6000) {
                shift_bank(value);
            } else if ((address & 0xFF00) == 0x7F00) {
                sound_vdp_write(address, value);
            }
        },
        else => banked_write(bank | (address & 0x7FFF), value),
    }
}

fn sound_read_port(_: u32) u32 {
    return 0xFF;
}

fn sound_write_port(_: u32, _: u32) void {}

fn sound_acknowledge() u32 {
    return 0xFF;
}

fn low(value: u32) u32 {
    return value & 0x3F;
}

fn pad_lines(port: usize, select: bool) u32 {
    const buttons = pads[port];
    const pad = &pad_state[port];
    const full = low(~buttons);
    const half = 0x33 & ~(buttons & 0x3) & ~((buttons >> 2) & 0x30);
    if (!cart.six_buttons) {
        return if (select) full else half;
    }
    const time = total_time + now;
    pad.timeout = pad.timeout + (time - pad.last);
    pad.last = time;
    if (pad.timeout >= SIX_BUTTON_TIMEOUT) {
        pad.timeout = 0;
        pad.count = 0;
    }
    if (select != pad.old_select) {
        pad.timeout = 0;
        pad.old_select = select;
        if (!select and pad.count < 5) {
            pad.count = pad.count + 1;
        }
    }
    return switch (pad.count) {
        3 => if (select) (0x30 & ~buttons) | (0x0F & ~(buttons >> 8)) else 0x30 & ~((buttons >> 2) & 0x30),
        4 => if (select) full else 0x3F & ~((buttons >> 2) & 0x30),
        else => if (select) full else half,
    };
}

fn update_ports() void {
    for (0..3) |port| {
        port_bus[port] = port_bus[port] & ~port_control[port];
        port_bus[port] = port_bus[port] | (port_data[port] & port_control[port]);
        if (port < 2) {
            port_bus[port] = device_lines(port, port_bus[port]);
        }
    }
}

fn gamepad_lines(index: usize, bus: u8) u8 {
    if (players > 2 and cart.tap.kind != .none and index >= @min(players, cart.tap.players)) {
        return bus;
    }
    const lines = pad_lines(index, (bus & 0x40) != 0);
    return (bus & ~@as(u8, 0x3F)) | @as(u8, @intCast(lines & 0x3F));
}

fn device_lines(port: usize, bus: u8) u8 {
    const kind = if (players > 2) cart.tap.kind else .none;

    switch (kind) {
        .none => return gamepad_lines(port, bus),
        .four_way => return four_way.update(port, bus, &gamepad_lines),
        .team_player_1 => {
            if (port == 0) {
                return team_players[0].update(0, bus, &gamepad_lines);
            }
            return gamepad_lines(4, bus);
        },
        .team_player_2 => {
            if (port == 1) {
                return team_players[1].update(1, bus, &gamepad_lines);
            }
            return gamepad_lines(0, bus);
        },
        .team_player_both => return team_players[port].update(port * 4, bus, &gamepad_lines),
    }
}

fn io_write(offset: u32, value: u8) void {
    switch (offset) {
        0x01, 0x02, 0x03 => {
            port_data[offset - 1] = value;
            update_ports();
        },
        0x04, 0x05, 0x06 => {
            port_control[offset - 4] = value;
            update_ports();
        },
        0x07, 0x0A, 0x0D => port_transmit[(offset - 7) / 3] = value,
        0x09, 0x0C, 0x0F => port_serial[(offset - 9) / 3] = value & 0xF8,
        else => {},
    }
}

fn io_read(offset: u32) u32 {
    switch (offset) {
        0x00 => {
            var value: u32 = 0x20;
            if (overseas()) {
                value = value | 0x80;
            }
            if (is_pal()) {
                value = value | 0x40;
            }
            return value;
        },
        0x01, 0x02, 0x03 => {
            update_ports();
            return (port_bus[offset - 1] & 0x7F) | (port_control[offset - 1] & 0x80);
        },
        0x04, 0x05, 0x06 => return port_control[offset - 4],
        0x07, 0x0A, 0x0D => return port_transmit[(offset - 7) / 3],
        0x09, 0x0C, 0x0F => return port_serial[(offset - 9) / 3],
        else => return 0,
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &pads,
        &players,
        &main_cpu,
        &sound_cpu,
        &work_ram,
        &sound_ram,
        &bus_request,
        &sound_released,
        &bus_acknowledge,
        &bank,
        &open_bus,
        &now,
        &sound_last,
        &sound_budget,
        &total_time,
        &port_data,
        &port_bus,
        &port_control,
        &port_transmit,
        &port_serial,
        &pad_state,
        &team_players,
        &four_way,
    });
}
