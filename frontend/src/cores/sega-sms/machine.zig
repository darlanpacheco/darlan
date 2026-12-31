const cpu = @import("cpu.zig");
const cart = @import("cart.zig");
const psg = @import("psg.zig");
const vdp = @import("vdp.zig");

const z80 = cpu.z80;

const NTSC_CLOCK: i64 = 3579545;
const PAL_CLOCK: i64 = 3546893;

pub var pads: [2]u8 = @splat(0);
pub var pause = false;

var processor: z80.Cpu = undefined;
var work_ram: [0x2000]u8 = @splat(0);
var port_control: u8 = 0xFF;
var memory_control: u8 = 0xAB;
var budget: i64 = 0;
var frame_start: i64 = 0;

pub fn clock() i64 {
    return if (cart.pal) PAL_CLOCK else NTSC_CLOCK;
}

pub fn frames_per_second() f64 {
    const lines: f64 = if (cart.pal) 313.0 else 262.0;
    return @as(f64, @floatFromInt(clock())) / (lines * 228.0);
}

pub fn frame_time() i64 {
    return processor.total - frame_start;
}

pub fn reset() void {
    processor = z80.init(.{
        .read = read,
        .write = write,
        .fetch = read,
        .read_port = read_port,
        .write_port = write_port,
        .acknowledge = acknowledge,
    });
    z80.reset(&processor);
    processor.sp = 0xFFFF;
    processor.f = 0xFF;
    processor.regs[7] = 0xFF;
    work_ram = @splat(0);
    port_control = 0xFF;
    memory_control = 0xAB;
    budget = 0;
    frame_start = 0;
    pause = false;
    cart.reset();
    psg.reset(clock());
    vdp.reset(cart.pal);
}

pub fn set_irq(asserted: bool) void {
    z80.set_irq(&processor, asserted);
}

pub fn set_pause(pressed: bool) void {
    z80.set_nmi(&processor, pressed);
    pause = pressed;
}

pub fn execute(cycles: i64) void {
    budget = budget + cycles;
    if (budget > 0) {
        budget = budget - z80.run(&processor, @intCast(budget));
    }
}

pub fn run_frame() void {
    frame_start = processor.total;
    vdp.run_frame();
    psg.run_until(processor.total);
}

fn acknowledge() u32 {
    return 0xFF;
}

fn read(address: u32) u32 {
    if (address >= 0xC000) {
        return work_ram[address & 0x1FFF];
    }
    return cart.read(address);
}

fn write(address: u32, value: u32) void {
    const byte: u8 = @truncate(value);
    if (address >= 0xC000) {
        work_ram[address & 0x1FFF] = byte;
    }
    cart.write(address, byte);
}

fn unmapped() u32 {
    return read((processor.pc -% 1) & 0xFFFF);
}

fn output_bit(mask: u8) bool {
    return (port_control & mask) != 0;
}

fn apply(value: u8, bit: u8, level: bool) u8 {
    if (level) {
        return value | bit;
    }
    return value & ~bit;
}

fn read_input(port: u32) u8 {
    if ((memory_control & 0x04) != 0) {
        return @truncate(unmapped());
    }
    var value: u8 = 0xFF;
    if ((port & 1) == 0) {
        value = value & ~(pads[0] & 0x3F);
        value = value & ~((pads[1] & 0x03) << 6);
        if (!output_bit(0x01)) {
            value = apply(value, 0x20, output_bit(0x10));
        }
        return value;
    }
    value = value & ~((pads[1] >> 2) & 0x0F);
    if (!output_bit(0x04)) {
        value = apply(value, 0x08, output_bit(0x40));
    }
    if (!output_bit(0x08)) {
        value = apply(value, 0x80, output_bit(0x80));
    }
    if (!output_bit(0x02)) {
        value = apply(value, 0x40, output_bit(0x20));
    }
    return value;
}

fn read_port(port: u32) u32 {
    return switch (port & 0xC0) {
        0x00 => unmapped(),
        0x40 => if ((port & 1) == 0) vdp.read_v_counter() else vdp.read_h_counter(),
        0x80 => if ((port & 1) == 0) vdp.read_data() else vdp.read_status(),
        else => read_input(port),
    };
}

fn write_port(port: u32, value: u32) void {
    const byte: u8 = @truncate(value);
    switch (port & 0xC1) {
        0x00 => memory_control = byte,
        0x01 => port_control = byte,
        0x40, 0x41 => psg.write(processor.total, byte),
        0x80 => vdp.write_data(byte),
        0x81 => vdp.write_control(byte),
        else => {},
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &pads,
        &pause,
        &processor,
        &work_ram,
        &port_control,
        &memory_control,
        &budget,
        &frame_start,
    });
}
