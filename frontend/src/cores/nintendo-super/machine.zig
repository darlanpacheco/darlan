const apu = @import("apu.zig");
const bus = @import("bus.zig");
const cart = @import("cart.zig");
const cpu_module = @import("cpu.zig");
const dma = @import("dma.zig");
const input = @import("input.zig");
const ppu = @import("ppu.zig");
const render = @import("render.zig");

const w65816 = cpu_module.w65816;
const cpum = &bus.cpum;

pub var core_cpu: w65816.Core = .{ .bus = &bus.cpum };

var wram: [0x20000]u8 = @splat(0);
var multiplicand: u8 = 0;
var mult_product: u16 = 0;
var dividend: u16 = 0;
var div_quotient: u16 = 0;
var wram_address: u32 = 0;

fn wram_read_1fff(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    return wram[address & 0x1FFF];
}

fn wram_write_1fff(address: u32, value: u8) void {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    wram[address & 0x1FFF] = value;
}

fn wram_read_1ffff(address: u32) u8 {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    return wram[address & 0x1FFFF];
}

fn wram_write_1ffff(address: u32, value: u8) void {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_SLOW;
    wram[address & 0x1FFFF] = value;
}

fn ic_regs_write(address: u32, value: u8) void {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    switch (address & 0xFFFF) {
        0x4202 => multiplicand = value,
        0x4203 => mult_product = @as(u16, multiplicand) *% value,
        0x4204 => dividend = (dividend & 0xFF00) | value,
        0x4205 => dividend = (dividend & 0x00FF) | (@as(u16, value) << 8),
        0x4206 => {
            if (value == 0) {
                div_quotient = 0xFFFF;
                mult_product = dividend;
            } else {
                div_quotient = dividend / value;
                mult_product = dividend % value;
            }
        },
        0x420D => cpum.mem_select_cycles = if ((value & 1) != 0) @intCast(bus.MEMCYC_FAST) else @intCast(bus.MEMCYC_SLOW),
        else => {},
    }
}

fn read_4214(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    return @truncate(div_quotient);
}

fn read_4215(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    return @truncate(div_quotient >> 8);
}

fn read_4216(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    return @truncate(mult_product);
}

fn read_4217(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    return @truncate(mult_product >> 8);
}

fn write_2180(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    wram[wram_address] = value;
    wram_address = (wram_address + 1) & 0x1FFFF;
}

fn write_2181(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    wram_address = (wram_address & 0xFFFF00) | value;
}

fn write_2182(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    wram_address = (wram_address & 0xFF00FF) | (@as(u32, value) << 8);
}

fn write_2183(address: u32, value: u8) void {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    wram_address = (wram_address & 0x00FFFF) | ((@as(u32, value) & 1) << 16);
}

fn read_2180(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
    const value = wram[wram_address];
    wram_address = (wram_address + 1) & 0x1FFFF;
    return value;
}

fn ic_regs_reset(powering_up: bool) void {
    if (powering_up) {
        multiplicand = 0xFF;
        mult_product = 0xFFFF;
        dividend = 0xFFFF;
        div_quotient = 0xFFFF;
    }
    wram_address = 0;
    cpum.mem_select_cycles = @intCast(bus.MEMCYC_SLOW);
}

pub fn reset(powering_up: bool) void {
    if (powering_up) {
        var p: u32 = 0xCAFEBEEF;
        for (0..wram.len) |index| {
            const i: u32 = @intCast(index);
            wram[index] = @intCast(((p +% i *% 3) % 192) + 32);
            p = (p << 1) | (((p >> 31) ^ (p >> 21) ^ (p >> 1) ^ p) & 1);
        }
    }
    ic_regs_reset(powering_up);
    dma.reset(powering_up);
    ppu.reset(powering_up);
    render.reset();
    apu.reset(powering_up);
    cart.reset(powering_up);
    input.reset(powering_up);
    core_cpu.cpu_reset(powering_up);
    bus.init_events(&ppu.update, &ppu.update_line_irq, &dma.update, cart.get_event_handler());
    bus.force_event_updates(0);
}

pub fn load(content: []const u8, save: ?[*]const u8, save_size: usize) bool {
    bus.reset_handlers();
    cpum.run_dma = &dma.run_dma;
    cpum.handle_events = &bus.handle_events;
    cpum.timestamp = 0;
    cpum.pin_delay = 0;
    cpum.combined_ni_state = 0;
    cpum.multi_irq_state = 0;
    cpum.nmi_line_state = false;
    cpum.previous_nmi_line_state = false;

    for (0..256) |bank| {
        var cart_read: bus.ReadFn = &bus.ob_read_slow;
        var cart_write: bus.WriteFn = &bus.ob_write_slow;
        if (bank >= 0x80) {
            cart_read = &bus.ob_read_var;
            cart_write = &bus.ob_write_var;
        }
        const base: u32 = @intCast(bank << 16);
        if (bank <= 0x3F or (bank >= 0x80 and bank <= 0xBF)) {
            bus.set_a_handlers(base | 0x2000, base | 0x3FFF, &bus.ob_read_fast, &bus.ob_write_fast);
            bus.set_a_handlers(base | 0x4000, base | 0x41FF, &bus.ob_read_xslow, &bus.ob_write_xslow);
            bus.set_a_handlers(base | 0x4200, base | 0x5FFF, &bus.ob_read_fast, &bus.ob_write_fast);
            bus.set_a_handlers(base | 0x6000, base | 0x7FFF, &bus.ob_read_slow, &bus.ob_write_slow);
            bus.set_a_handlers(base | 0x8000, base | 0xFFFF, cart_read, cart_write);
        } else if (bank != 0x7E and bank != 0x7F) {
            bus.set_a_handlers(base | 0x0000, base | 0xFFFF, cart_read, cart_write);
        }
    }
    bus.set_b_handlers(0x00, 0xFF, &bus.ob_read_fast, &bus.ob_write_fast);
    bus.set_a_handlers(0x7E0000, 0x7FFFFF, &wram_read_1ffff, &wram_write_1ffff);
    bus.set_b_handler(0x80, &read_2180, &write_2180);
    bus.set_b_handler(0x81, &bus.ob_read_fast, &write_2181);
    bus.set_b_handler(0x82, &bus.ob_read_fast, &write_2182);
    bus.set_b_handler(0x83, &bus.ob_read_fast, &write_2183);
    for (0..256) |bank| {
        if (bank <= 0x3F or (bank >= 0x80 and bank <= 0xBF)) {
            const base: u32 = @intCast(bank << 16);
            bus.set_a_handlers(base | 0x0000, base | 0x1FFF, &wram_read_1fff, &wram_write_1fff);
            bus.set_a_handlers(base | 0x4202, base | 0x4206, &bus.ob_read_fast, &ic_regs_write);
            bus.set_a_handler(base | 0x420D, &bus.ob_read_fast, &ic_regs_write);
            bus.set_a_handler(base | 0x4214, &read_4214, &bus.ob_write_fast);
            bus.set_a_handler(base | 0x4215, &read_4215, &bus.ob_write_fast);
            bus.set_a_handler(base | 0x4216, &read_4216, &bus.ob_write_fast);
            bus.set_a_handler(base | 0x4217, &read_4217, &bus.ob_write_fast);
        }
    }
    dma.init();
    if (!cart.load(content, save, save_size)) {
        return false;
    }
    input.init();
    ppu.init(cart.is_pal, cart.is_pal);
    render.init();
    apu.init(cart.is_pal);
    reset(true);
    return true;
}

pub fn run_frame() void {
    ppu.start_frame();
    core_cpu.run();
    bus.force_event_updates(cpum.timestamp);
    apu.end_frame();
    cart.adjust_ts(@as(i32, 0) -% @as(i32, @bitCast(cpum.timestamp)));
    ppu.reset_timestamps();
    bus.rebase_timestamps(cpum.timestamp);
    cpum.timestamp = 0;
}

pub fn frames_per_second() f64 {
    if (cart.is_pal) {
        return 21281370.0 / (1364.0 * 312.0);
    }
    return 21477272.7 / (1364.0 * 262.0);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &wram,
        &multiplicand,
        &mult_product,
        &dividend,
        &div_quotient,
        &wram_address,
    });
}
