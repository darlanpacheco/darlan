const cpu = @import("cpu.zig").r4300;
const memory = @import("memory.zig");
const rsp = @import("rsp.zig");
const si = @import("si.zig");
const vi = @import("vi.zig");
const cart = @import("cart.zig");
const controller = @import("controller.zig");

pub const ROM_SIZE: usize = 0x7C0;
pub const RAM_SIZE: usize = 64;
pub const CHANNEL_COUNT: usize = 5;
pub const CART_CHANNEL: usize = 4;

const KSEG1: u32 = 0xA0000000;
const CHALLENGE_LENGTH: usize = 30;

var ram: [RAM_SIZE]u8 = @splat(0);
var channels: [CHANNEL_COUNT]?[]u8 = @splat(null);
var dummy_reset_buffers: [CHANNEL_COUNT][6]u8 = @splat(@splat(0));
var cic_seed: u32 = 0x3F;
var cic_rom_type: u32 = 0;

const CicEntry = struct {
    sum: u64,
    seed: u32,
    rom_type: u32,
};

const cic_table = [_]CicEntry{
    .{ .sum = 0x000000D057C85244, .seed = 0x3F, .rom_type = 0 },
    .{ .sum = 0x000000D0027FDF31, .seed = 0x3F, .rom_type = 0 },
    .{ .sum = 0x000000CFFB631223, .seed = 0x3F, .rom_type = 0 },
    .{ .sum = 0x000000D6497E414B, .seed = 0x78, .rom_type = 0 },
    .{ .sum = 0x0000011A49F60E96, .seed = 0x91, .rom_type = 0 },
    .{ .sum = 0x000000D6D5BE5580, .seed = 0x85, .rom_type = 0 },
    .{ .sum = 0x000001053BC19870, .seed = 0xDD, .rom_type = 0 },
    .{ .sum = 0x000000A5F80BF620, .seed = 0xAC, .rom_type = 0 },
    .{ .sum = 0x000000D2E53EF008, .seed = 0xDD, .rom_type = 1 },
    .{ .sum = 0x000000D2E53EF39F, .seed = 0xDD, .rom_type = 1 },
    .{ .sum = 0x000000D2E53E5DDA, .seed = 0xDE, .rom_type = 1 },
};

fn detect_cic() void {
    var sum: u64 = 0;

    for (0..0xFC0 / 4) |index| {
        sum = sum +% cart.rom_word(0x40 + index * 4);
    }

    cic_seed = 0x3F;
    cic_rom_type = 0;

    for (cic_table) |entry| {
        if (entry.sum == sum) {
            cic_seed = entry.seed;
            cic_rom_type = entry.rom_type;
            return;
        }
    }
}

fn ram_word(index: usize) u32 {
    const offset = index * 4;
    return (@as(u32, ram[offset]) << 24) | (@as(u32, ram[offset + 1]) << 16) | (@as(u32, ram[offset + 2]) << 8) | ram[offset + 3];
}

fn set_ram_word(index: usize, value: u32) void {
    const offset = index * 4;
    ram[offset] = @truncate(value >> 24);
    ram[offset + 1] = @truncate(value >> 16);
    ram[offset + 2] = @truncate(value >> 8);
    ram[offset + 3] = @truncate(value);
}

fn disable_channel(index: usize) void {
    channels[index] = null;
}

fn setup_channel(index: usize, buf: []u8) usize {
    if (buf.len < 2) {
        disable_channel(index);
        return 0;
    }

    const tx: usize = buf[0] & 0x3F;
    const rx: usize = buf[1] & 0x3F;
    const command_size = 2 + tx + rx;

    if (tx == 0 or command_size > buf.len) {
        disable_channel(index);
        return 0;
    }

    channels[index] = buf[0..command_size];
    return command_size;
}

fn process_channel(index: usize) void {
    if (channels[index]) |buf| {
        buf[0] = buf[0] & 0x3F;
        buf[1] = buf[1] & 0x3F;

        if (index < controller.PORT_COUNT) {
            controller.process(index, buf);
        } else {
            cart.joybus_process(buf);
        }
    }
}

fn setup_channels_format() void {
    var i: usize = 0;
    var k: usize = 0;

    for (0..RAM_SIZE + CHANNEL_COUNT) |_| {
        if (i >= RAM_SIZE or k >= CHANNEL_COUNT) {
            break;
        }

        switch (ram[i]) {
            0x00 => {
                disable_channel(k);
                k = k + 1;
                i = i + 1;
            },
            0xFF => {
                i = i + 1;
            },
            0xFE => {
                for (0..CHANNEL_COUNT) |_| {
                    if (k >= CHANNEL_COUNT) {
                        break;
                    }

                    disable_channel(k);
                    k = k + 1;
                }
            },
            0xFD => {
                dummy_reset_buffers[k][0] = 0x01;
                dummy_reset_buffers[k][1] = 0x03;
                dummy_reset_buffers[k][2] = 0xFF;
                _ = setup_channel(k, &dummy_reset_buffers[k]);
                k = k + 1;
                i = i + 1;
            },
            else => {
                if (i + 1 < RAM_SIZE and ram[i + 1] == 0xFE) {
                    i = i + 1;
                    continue;
                }

                if (i + 2 >= RAM_SIZE) {
                    i = RAM_SIZE;
                    continue;
                }

                const command_size = setup_channel(k, ram[i..RAM_SIZE]);
                k = k + 1;

                if (command_size == 0) {
                    i = RAM_SIZE;
                    continue;
                }

                i = i + command_size;
            },
        }
    }
}

fn process_cic_challenge() void {
    var challenge: [CHALLENGE_LENGTH]i32 = @splat(0);
    var response: [CHALLENGE_LENGTH]i32 = @splat(0);

    for (0..15) |index| {
        challenge[index * 2] = (ram[0x30 + index] >> 4) & 0x0F;
        challenge[index * 2 + 1] = ram[0x30 + index] & 0x0F;
    }

    const lut0 = [16]i32{ 0x4, 0x7, 0xA, 0x7, 0xE, 0x5, 0xE, 0x1, 0xC, 0xF, 0x8, 0xF, 0x6, 0x3, 0x6, 0x9 };
    const lut1 = [16]i32{ 0x4, 0x1, 0xA, 0x7, 0xE, 0x5, 0xE, 0x1, 0xC, 0x9, 0x8, 0x5, 0x6, 0x3, 0xC, 0x9 };
    var key: i32 = 0xB;
    var use_lut1 = false;

    for (0..CHALLENGE_LENGTH) |index| {
        response[index] = (key + 5 * challenge[index]) & 0xF;

        if (use_lut1) {
            key = lut1[@intCast(response[index])];
        } else {
            key = lut0[@intCast(response[index])];
        }

        const sign = (response[index] >> 3) & 1;
        var magnitude = response[index];

        if (sign == 1) {
            magnitude = ~magnitude;
        }

        magnitude = magnitude & 7;

        var modifier: i32 = 1 - sign;

        if (@rem(magnitude, 3) == 1) {
            modifier = sign;
        }

        if (use_lut1 and (response[index] == 0x1 or response[index] == 0x9)) {
            modifier = 1;
        }

        if (use_lut1 and (response[index] == 0xB or response[index] == 0xE)) {
            modifier = 0;
        }

        use_lut1 = modifier == 1;
    }

    ram[0x2E] = 0;
    ram[0x2F] = 0;

    for (0..15) |index| {
        ram[0x30 + index] = @intCast((response[index * 2] << 4) + response[index * 2 + 1]);
    }
}

fn process_ram() void {
    const flags = ram[0x3F];
    var clear_mask: u8 = 0;

    if (flags == 0) {
        return;
    }

    if ((flags & 0x01) != 0) {
        setup_channels_format();
        clear_mask = clear_mask | 0x01;
    }

    if ((flags & 0x02) != 0) {
        for (0..CHANNEL_COUNT) |index| {
            disable_channel(index);
        }

        process_cic_challenge();
        clear_mask = clear_mask | 0x02;
    }

    if ((flags & 0x08) != 0) {
        clear_mask = clear_mask | 0x08;
    }

    if ((flags & 0x30) != 0) {
        ram[0x3F] = 0x80;
    }

    ram[0x3F] = ram[0x3F] & ~clear_mask;
}

fn update_ram() void {
    for (0..CHANNEL_COUNT) |index| {
        process_channel(index);
    }
}

fn reset(reset_type: u32) void {
    for (0..CHANNEL_COUNT) |index| {
        disable_channel(index);
    }

    const pif24 = ((cic_rom_type & 1) << 19) | ((reset_type & 1) << 17) | ((cic_seed & 0xFF) << 8) | 0x3F;
    set_ram_word(0x24 / 4, pif24);
    ram[0x3F] = 0;
}

pub fn poweron() void {
    @memset(&ram, 0);
    detect_cic();
    reset(0);
    controller.poweron();
}

pub fn start() void {
    si.pif = .{
        .set_ram_word = set_ram_word,
        .get_ram_word = ram_word,
        .update_ram = update_ram,
        .process_ram = process_ram,
    };

    cpu.interrupt.handlers[cpu.interrupt.HANDLER_HW2] = hw2_interrupt_event;
}

fn hw2_interrupt_event() void {
    cpu.interrupt.raise_maskable_interrupt(cpu.CP0_CAUSE_IP4);
}

pub fn read_mem(address: u32) u32 {
    const offset = address & 0xFFFC;

    if (offset < ROM_SIZE or offset >= ROM_SIZE + RAM_SIZE) {
        return 0;
    }

    return ram_word((offset - ROM_SIZE) / 4);
}

pub fn write_mem(address: u32, value: u32, mask: u32) void {
    const offset = address & 0xFFFC;

    if (offset < ROM_SIZE or offset >= ROM_SIZE + RAM_SIZE) {
        return;
    }

    const index = (offset - ROM_SIZE) / 4;
    var word = ram_word(index);
    memory.masked_write(&word, value, mask);
    set_ram_word(index, word);
    si.begin_pif_write_io();
}

fn tv_type() u32 {
    if (cart.system == .pal) {
        return 0;
    }

    return 1;
}

fn sign_extend(value: u32) i64 {
    return @as(i32, @bitCast(value));
}

pub fn boot() void {
    cpu.cp0_regs[cpu.CP0_STATUS_REG] = 0x34000000;
    cpu.cp0_regs[cpu.CP0_CONFIG_REG] = 0x7006E463;

    memory.write_word(0x04040010, 0x0A, 0xFFFFFFFF);
    memory.write_word(0x04600010, 0x3, 0xFFFFFFFF);
    memory.write_word(0x0440000C, 1023, 0xFFFFFFFF);
    memory.write_word(0x04400010, 0, 0xFFFFFFFF);
    memory.write_word(0x04400024, 0, 0xFFFFFFFF);
    memory.write_word(0x04500000, 0, 0xFFFFFFFF);
    memory.write_word(0x04500004, 0, 0xFFFFFFFF);

    const pif24 = ram_word(0x24 / 4);
    const rom_type = (pif24 >> 19) & 0x01;
    const s7 = (pif24 >> 18) & 0x01;
    const reset_type = (pif24 >> 17) & 0x01;
    const seed = (pif24 >> 8) & 0xFF;

    cpu.regs[19] = rom_type;
    cpu.regs[20] = tv_type();
    cpu.regs[21] = reset_type;
    cpu.regs[22] = seed;
    cpu.regs[23] = s7;

    const bsd_dom1_config = cart.rom_word(0);
    memory.write_word(0x04600014, bsd_dom1_config & 0xFF, 0xFFFFFFFF);
    memory.write_word(0x04600018, (bsd_dom1_config >> 8) & 0xFF, 0xFFFFFFFF);
    memory.write_word(0x0460001C, (bsd_dom1_config >> 16) & 0x0F, 0xFFFFFFFF);
    memory.write_word(0x04600020, (bsd_dom1_config >> 20) & 0x03, 0xFFFFFFFF);

    for (0..0xFC0 / 4) |index| {
        rsp.set_word(0x40 + index * 4, cart.rom_word(0x40 + index * 4));
    }

    rsp.set_word(0x1000, 0x3C0DBFC0);
    rsp.set_word(0x1004, 0x8DA807FC);
    rsp.set_word(0x1008, 0x25AD07C0);
    rsp.set_word(0x100C, 0x31080080);
    rsp.set_word(0x1010, 0x5500FFFC);
    rsp.set_word(0x1014, 0x3C0DBFC0);
    rsp.set_word(0x1018, 0x8DA80024);
    rsp.set_word(0x101C, 0x3C0BB000);

    cpu.regs[11] = sign_extend(0xA4000040);
    cpu.regs[29] = sign_extend(0xA4001FF0);
    cpu.regs[31] = sign_extend(0xA4001550);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &ram, &dummy_reset_buffers, &cic_seed, &cic_rom_type });
    // each channel points at its command, in the RAM or in the reset buffers
    for (&channels) |*channel| {
        var found = channel.* != null;
        var length: u32 = 0;
        var first_byte: ?[*]u8 = null;
        if (channel.*) |command| {
            length = @intCast(command.len);
            first_byte = command.ptr;
        }
        stream.fields(.{ &found, &length });
        stream.pointer(&first_byte, &.{ &ram, std.mem.asBytes(&dummy_reset_buffers) });
        if (stream.mode == .load) {
            channel.* = if (found) first_byte.?[0..length] else null;
        }
    }
}

const std = @import("std");
