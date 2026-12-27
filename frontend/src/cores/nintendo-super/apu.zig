const bus = @import("bus.zig");
const cpu_module = @import("cpu.zig");
const dsp = @import("dsp.zig");

const spc700 = cpu_module.spc700;
const cpum = &bus.cpum;

pub var ram: [65536]u8 = @splat(0);

var ipl: [64]u8 = @splat(0xFF);
var io_from_spc: [4]u8 = @splat(0);
var io_to_spc: [4]u8 = @splat(0);
var control: u8 = 0;
var wizard_ram: [2]u8 = @splat(0xFF);
var dsp_addr: u8 = 0;
var t01_pre_div: u32 = 4;
var target: [3]u8 = @splat(0);
var count: [3]u8 = @splat(0);
var out: [3]u8 = @splat(0);
var last_master_timestamp: u32 = 0;
var run_count_mod: u32 = 0;
var clock_multiplier: u32 = 3129;

const spc_bus: spc700.Bus = .{
    .read = &spc_read,
    .write = &spc_write,
    .io = &dsp.cycle,
};

pub var spc: spc700.Core = .{ .bus = &spc_bus };

pub fn tick_timer(which: usize) void {
    if ((control & (@as(u8, 1) << @as(u3, @intCast(which)))) != 0) {
        count[which] = count[which] +% 1;
        if (count[which] == target[which]) {
            count[which] = 0;
            out[which] = (out[which] +% 1) & 0xF;
        }
    }
}

pub fn tick_t01_pre_div() void {
    t01_pre_div = t01_pre_div -% 1;
    if (t01_pre_div == 0) {
        t01_pre_div = 4;
        tick_timer(0);
        tick_timer(1);
    }
}

fn spc_read(address: u16) u8 {
    dsp.cycle();
    var ret = ram[address];
    if (address >= 0xFFC0) {
        if ((control & 0x80) != 0) {
            ret = ipl[address - 0xFFC0];
        }
    } else if (address >= 0x00F0 and address <= 0x00FF) {
        ret = 0;
        switch (address) {
            0xF2 => ret = dsp_addr,
            0xF3 => ret = dsp.read(dsp_addr),
            0xF4, 0xF5, 0xF6, 0xF7 => ret = io_to_spc[address & 3],
            0xF8, 0xF9 => ret = wizard_ram[address & 1],
            0xFD, 0xFE, 0xFF => {
                ret = out[address - 0xFD];
                out[address - 0xFD] = 0;
            },
            else => {},
        }
    }
    return ret;
}

fn spc_write(address: u16, value: u8) void {
    dsp.cycle();
    ram[address] = value;
    if (address >= 0x00F0 and address <= 0x00FF) {
        switch (address) {
            0xF1 => {
                for (0..3) |t| {
                    const bit: u8 = @as(u8, 1) << @as(u3, @intCast(t));
                    if (((control ^ value) & value & bit) != 0) {
                        count[t] = 0;
                        out[t] = 0;
                    }
                }
                if ((value & 0x10) != 0) {
                    io_to_spc[0] = 0;
                    io_to_spc[1] = 0;
                }
                if ((value & 0x20) != 0) {
                    io_to_spc[2] = 0;
                    io_to_spc[3] = 0;
                }
                control = value & 0x87;
            },
            0xF2 => dsp_addr = value,
            0xF3 => dsp.write(dsp_addr, value),
            0xF4, 0xF5, 0xF6, 0xF7 => io_from_spc[address & 3] = value,
            0xF8, 0xF9 => wizard_ram[address & 1] = value,
            0xFA, 0xFB, 0xFC => target[address - 0xFA] = value,
            else => {},
        }
    }
}

pub fn update(master_timestamp: u32) void {
    const diff: u32 = master_timestamp -% last_master_timestamp;
    const total: u32 = diff *% clock_multiplier +% run_count_mod;
    const tmp: i32 = @bitCast(total);
    last_master_timestamp = master_timestamp;
    run_count_mod = total & 0xFFFF;
    const run_count: i32 = tmp >> 16;
    if (run_count > 0) {
        spc.run(run_count);
    }
}

fn main_read(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST / 2;
    update(cpum.timestamp);
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST / 2;
    return io_from_spc[address & 3];
}

fn main_write(address: u32, value: u8) void {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    update(cpum.timestamp);
    io_to_spc[address & 3] = value;
}

pub fn init(is_pal: bool) void {
    ipl = @splat(0xFF);
    ipl[0x3E] = 0xC0;
    ipl[0x3F] = 0xFF;
    last_master_timestamp = 0;
    run_count_mod = 0;
    clock_multiplier = if (is_pal) 3158 else 3129;
    bus.set_b_handlers(0x40, 0x7F, &main_read, &main_write);
}

pub fn reset(powering_up: bool) void {
    io_from_spc = @splat(0);
    io_to_spc = @splat(0);
    if (powering_up) {
        for (0..65536) |i| {
            ram[i] = if ((i & 0x20) != 0) 0xFF else 0x00;
        }
    }
    control = 0x80;
    wizard_ram = @splat(0xFF);
    dsp_addr = 0;
    t01_pre_div = 4;
    count = @splat(0);
    target = @splat(0);
    out = @splat(0);
    dsp.reset();
    spc.reset();
}

pub fn end_frame() void {
    update(cpum.timestamp);
    last_master_timestamp = 0;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &ram,
        &io_from_spc,
        &io_to_spc,
        &control,
        &wizard_ram,
        &dsp_addr,
        &t01_pre_div,
        &target,
        &count,
        &out,
        &last_master_timestamp,
        &run_count_mod,
        &clock_multiplier,
    });
}
