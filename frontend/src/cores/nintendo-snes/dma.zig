const bus = @import("bus.zig");
const cpu_module = @import("cpu.zig");

const w65816 = cpu_module.w65816;
const cpum = &bus.cpum;

const Channel = struct {
    control: u8 = 0,
    b_address: u8 = 0,
    a_address: u16 = 0,
    a_bank: u8 = 0,
    indirect_bank: u8 = 0,
    count_indirect: u16 = 0,
    table_address: u16 = 0,
    line_counter: u8 = 0,
    unknown: u8 = 0,
    offset: u8 = 0,
    do_transfer: bool = false,
};

const TransferMode = struct {
    mask: u8,
    offsets: [4]u8,
};

const modes = [8]TransferMode{
    .{ .mask = 0, .offsets = .{ 0, 0, 0, 0 } },
    .{ .mask = 1, .offsets = .{ 0, 1, 0, 0 } },
    .{ .mask = 1, .offsets = .{ 0, 0, 0, 0 } },
    .{ .mask = 3, .offsets = .{ 0, 0, 1, 1 } },
    .{ .mask = 3, .offsets = .{ 0, 1, 2, 3 } },
    .{ .mask = 3, .offsets = .{ 0, 1, 0, 1 } },
    .{ .mask = 1, .offsets = .{ 0, 0, 0, 0 } },
    .{ .mask = 3, .offsets = .{ 0, 0, 1, 1 } },
};

var channels: [8]Channel = @splat(.{});
var dma_enable: u8 = 0;
var hdma_enable: u8 = 0;
var hdma_enable_mask: u8 = 0;

pub var in_bus_access: bool = false;

fn unhalt() void {
    cpum.halted = cpum.halted & ~w65816.HALTED_DMA;
    cpum.trigger_irq_nmi_delay_kludge();
}

pub fn run_dma() void {
    in_bus_access = true;
    for (0..8) |channel| {
        const bit: u8 = @as(u8, 1) << @intCast(channel);
        if ((dma_enable & bit) == 0) {
            continue;
        }
        const ch = &channels[channel];
        const mode = modes[ch.control & 7];
        const delta: u16 = if ((ch.control & 0x08) != 0) 0 else if ((ch.control & 0x10) != 0) 0xFFFF else 1;
        for (0..0x20000) |_| {
            if (cpum.timestamp >= cpum.next_event_ts) {
                in_bus_access = false;
                return;
            }
            const a_address = (@as(u32, ch.a_bank) << 16) +% ch.a_address;
            const b_address = ch.b_address +% mode.offsets[ch.offset];
            const saved = cpum.timestamp;
            if ((ch.control & 0x80) != 0) {
                const value = cpum.read_b(b_address);
                cpum.timestamp = saved;
                cpum.write_a(a_address, value);
            } else {
                const value = cpum.read_a(a_address);
                cpum.timestamp = saved;
                cpum.write_b(b_address, value);
            }
            cpum.timestamp = saved +% bus.MEMCYC_SLOW;
            ch.a_address = ch.a_address +% delta;
            ch.offset = (ch.offset + 1) & mode.mask;
            ch.count_indirect = ch.count_indirect -% 1;
            if (ch.count_indirect == 0) {
                break;
            }
        }
        dma_enable = dma_enable & ~bit;
        ch.offset = 0;
    }
    in_bus_access = false;
    if (dma_enable == 0) {
        unhalt();
    }
}

pub fn update(timestamp: u32) u32 {
    _ = timestamp;
    if (dma_enable != 0) {
        cpum.halted = cpum.halted | w65816.HALTED_DMA;
    }
    return bus.EVENT_MAXTS;
}

pub fn init_hdma() void {
    in_bus_access = true;
    dma_enable = dma_enable & ~hdma_enable;
    if ((cpum.halted & w65816.HALTED_DMA) != 0 and dma_enable == 0) {
        unhalt();
    }
    hdma_enable_mask = 0xFF;
    for (0..8) |channel| {
        const bit: u8 = @as(u8, 1) << @intCast(channel);
        const ch = &channels[channel];
        ch.do_transfer = false;
        if ((hdma_enable & bit) == 0) {
            continue;
        }
        ch.table_address = ch.a_address;
        ch.line_counter = cpum.read_a((@as(u32, ch.a_bank) << 16) + ch.table_address);
        ch.table_address = ch.table_address +% 1;
        if (ch.line_counter == 0) {
            hdma_enable_mask = hdma_enable_mask & ~bit;
        } else {
            if ((ch.control & 0x40) != 0) {
                ch.count_indirect = cpum.read_a((@as(u32, ch.a_bank) << 16) + ch.table_address);
                ch.table_address = ch.table_address +% 1;
                ch.count_indirect = ch.count_indirect | (@as(u16, cpum.read_a((@as(u32, ch.a_bank) << 16) + ch.table_address)) << 8);
                ch.table_address = ch.table_address +% 1;
            }
            ch.do_transfer = true;
        }
    }
}

pub fn run_hdma() void {
    in_bus_access = true;
    for (0..8) |channel| {
        const bit: u8 = @as(u8, 1) << @intCast(channel);
        if ((hdma_enable & hdma_enable_mask & bit) == 0) {
            continue;
        }
        dma_enable = dma_enable & ~bit;
        const ch = &channels[channel];
        if (ch.do_transfer) {
            const mode = modes[ch.control & 7];
            ch.offset = 0;
            for (0..5) |_| {
                if (ch.offset > mode.mask) {
                    break;
                }
                const indirect = (ch.control & 0x40) != 0;
                const a_address: u32 = if (indirect) (@as(u32, ch.indirect_bank) << 16) +% ch.count_indirect else (@as(u32, ch.a_bank) << 16) +% ch.table_address;
                const b_address = ch.b_address +% mode.offsets[ch.offset];
                const saved = cpum.timestamp;
                if ((ch.control & 0x80) != 0) {
                    const value = cpum.read_b(b_address);
                    cpum.timestamp = saved;
                    cpum.write_a(a_address, value);
                } else {
                    const value = cpum.read_a(a_address);
                    cpum.timestamp = saved;
                    cpum.write_b(b_address, value);
                }
                cpum.timestamp = saved +% bus.MEMCYC_SLOW;
                if (indirect) {
                    ch.count_indirect = ch.count_indirect +% 1;
                } else {
                    ch.table_address = ch.table_address +% 1;
                }
                ch.offset = ch.offset + 1;
            }
            ch.offset = 0;
        }
    }
    for (0..8) |channel| {
        const bit: u8 = @as(u8, 1) << @intCast(channel);
        if ((hdma_enable & hdma_enable_mask & bit) == 0) {
            continue;
        }
        const ch = &channels[channel];
        ch.line_counter = ch.line_counter -% 1;
        ch.do_transfer = (ch.line_counter & 0x80) != 0;
        if ((ch.line_counter & 0x7F) == 0) {
            const saved = cpum.timestamp;
            ch.line_counter = cpum.read_a((@as(u32, ch.a_bank) << 16) + ch.table_address);
            ch.table_address = ch.table_address +% 1;
            cpum.timestamp = saved +% bus.MEMCYC_SLOW;
            if ((ch.control & 0x40) != 0) {
                const upper_mask: u8 = @truncate(@as(u32, 0xFE) << @intCast(channel));
                if (ch.line_counter == 0 and (hdma_enable & hdma_enable_mask & upper_mask) == 0) {
                    ch.count_indirect = 0;
                } else {
                    ch.count_indirect = cpum.read_a((@as(u32, ch.a_bank) << 16) + ch.table_address);
                    ch.table_address = ch.table_address +% 1;
                }
                ch.count_indirect = ch.count_indirect | (@as(u16, cpum.read_a((@as(u32, ch.a_bank) << 16) + ch.table_address)) << 8);
                ch.table_address = ch.table_address +% 1;
            }
            if (ch.line_counter == 0) {
                hdma_enable_mask = hdma_enable_mask & ~bit;
            }
            ch.do_transfer = true;
        } else {
            cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
        }
    }
    in_bus_access = false;
    if ((cpum.halted & w65816.HALTED_DMA) != 0 and dma_enable == 0) {
        cpum.halted = cpum.halted & ~w65816.HALTED_DMA;
    }
}

fn write_420b(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    dma_enable = value;
    if (dma_enable != 0) {
        bus.set_event(bus.EVENT_DMA, cpum.timestamp);
    }
}

fn write_420c(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    hdma_enable = value;
}

fn channel_of(address: u32) *Channel {
    return &channels[(address >> 4) & 7];
}

fn tick() void {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
}

fn read_43x0(address: u32) u8 {
    tick();
    return channel_of(address).control;
}
pub fn write_43x0(address: u32, value: u8) void {
    tick();
    channel_of(address).control = value;
}
fn read_43x1(address: u32) u8 {
    tick();
    return channel_of(address).b_address;
}
fn write_43x1(address: u32, value: u8) void {
    tick();
    channel_of(address).b_address = value;
}
fn read_43x2(address: u32) u8 {
    tick();
    return @truncate(channel_of(address).a_address);
}
pub fn write_43x2(address: u32, value: u8) void {
    tick();
    const ch = channel_of(address);
    ch.a_address = (ch.a_address & 0xFF00) | value;
}
fn read_43x3(address: u32) u8 {
    tick();
    return @truncate(channel_of(address).a_address >> 8);
}
pub fn write_43x3(address: u32, value: u8) void {
    tick();
    const ch = channel_of(address);
    ch.a_address = (ch.a_address & 0x00FF) | (@as(u16, value) << 8);
}
fn read_43x4(address: u32) u8 {
    tick();
    return channel_of(address).a_bank;
}
pub fn write_43x4(address: u32, value: u8) void {
    tick();
    channel_of(address).a_bank = value;
}
fn read_43x5(address: u32) u8 {
    tick();
    return @truncate(channel_of(address).count_indirect);
}
pub fn write_43x5(address: u32, value: u8) void {
    tick();
    const ch = channel_of(address);
    ch.count_indirect = (ch.count_indirect & 0xFF00) | value;
}
fn read_43x6(address: u32) u8 {
    tick();
    return @truncate(channel_of(address).count_indirect >> 8);
}
pub fn write_43x6(address: u32, value: u8) void {
    tick();
    const ch = channel_of(address);
    ch.count_indirect = (ch.count_indirect & 0x00FF) | (@as(u16, value) << 8);
}
fn read_43x7(address: u32) u8 {
    tick();
    return channel_of(address).indirect_bank;
}
fn write_43x7(address: u32, value: u8) void {
    tick();
    channel_of(address).indirect_bank = value;
}
fn read_43x8(address: u32) u8 {
    tick();
    return @truncate(channel_of(address).table_address);
}
fn write_43x8(address: u32, value: u8) void {
    tick();
    const ch = channel_of(address);
    ch.table_address = (ch.table_address & 0xFF00) | value;
}
fn read_43x9(address: u32) u8 {
    tick();
    return @truncate(channel_of(address).table_address >> 8);
}
fn write_43x9(address: u32, value: u8) void {
    tick();
    const ch = channel_of(address);
    ch.table_address = (ch.table_address & 0x00FF) | (@as(u16, value) << 8);
}
fn read_43xa(address: u32) u8 {
    tick();
    return channel_of(address).line_counter;
}
fn write_43xa(address: u32, value: u8) void {
    tick();
    channel_of(address).line_counter = value;
}
fn read_43xb(address: u32) u8 {
    tick();
    return channel_of(address).unknown;
}
fn write_43xb(address: u32, value: u8) void {
    tick();
    channel_of(address).unknown = value;
}

pub fn reset(powering_up: bool) void {
    dma_enable = 0;
    hdma_enable = 0;
    hdma_enable_mask = 0;
    if (powering_up) {
        for (0..8) |channel| {
            channels[channel] = .{
                .control = 0xFF,
                .b_address = 0xFF,
                .a_address = 0xFFFF,
                .a_bank = 0xFF,
                .count_indirect = 0xFFFF,
                .indirect_bank = 0xFF,
                .table_address = 0xFFFF,
                .line_counter = 0xFF,
                .unknown = 0xFF,
                .offset = 0,
                .do_transfer = false,
            };
        }
    }
}

pub fn init() void {
    cpum.run_dma = &run_dma;
    for (0..256) |bank| {
        if (bank <= 0x3F or (bank >= 0x80 and bank <= 0xBF)) {
            const base: u32 = @intCast(bank << 16);
            bus.set_a_handler(base | 0x420B, &bus.ob_read_fast, &write_420b);
            bus.set_a_handler(base | 0x420C, &bus.ob_read_fast, &write_420c);
            for (0..8) |channel| {
                const chba: u32 = base + 0x4300 + @as(u32, @intCast(channel << 4));
                bus.set_a_handler(chba + 0x0, &read_43x0, &write_43x0);
                bus.set_a_handler(chba + 0x1, &read_43x1, &write_43x1);
                bus.set_a_handler(chba + 0x2, &read_43x2, &write_43x2);
                bus.set_a_handler(chba + 0x3, &read_43x3, &write_43x3);
                bus.set_a_handler(chba + 0x4, &read_43x4, &write_43x4);
                bus.set_a_handler(chba + 0x5, &read_43x5, &write_43x5);
                bus.set_a_handler(chba + 0x6, &read_43x6, &write_43x6);
                bus.set_a_handler(chba + 0x7, &read_43x7, &write_43x7);
                bus.set_a_handler(chba + 0x8, &read_43x8, &write_43x8);
                bus.set_a_handler(chba + 0x9, &read_43x9, &write_43x9);
                bus.set_a_handler(chba + 0xA, &read_43xa, &write_43xa);
                bus.set_a_handler(chba + 0xB, &read_43xb, &write_43xb);
                bus.set_a_handler(chba + 0xF, &read_43xb, &write_43xb);
            }
        }
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &channels,
        &dma_enable,
        &hdma_enable,
        &hdma_enable_mask,
        &in_bus_access,
    });
}
