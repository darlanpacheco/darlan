const bus = @import("bus.zig");
const cart = @import("cart.zig");
const dma = @import("dma.zig");

const main = &bus.cpum;
const NO_RAM: usize = @import("std").math.maxInt(usize);

const EvEntry = struct {
    next0: u8 = 0,
    next1: u8 = 0,
    golomb_n: u32 = 0,
    mps_update_mask: bool = false,
};

const Context = struct {
    mps: bool = false,
    pred: u8 = 0x20,
};

const BitGen = struct {
    run_counter: u8 = 0,
    run_end_bit: bool = false,
};

var rom_bank: [4]u8 = @splat(0);
var rom_base: [8]i64 = @splat(0);
var dma_enable: [2]u8 = @splat(0);
var dma_regs: [0x80]u8 = @splat(0xFF);

var dma_trigger_addr: u32 = 0;
var dma_count: u32 = 0;
var depth: u32 = 0;
var depth_planes: u32 = 0;
var input_addr: u32 = 0;
var input_bits: u32 = 0;
var input_bits_count: u32 = 0;
var prev_bits_mask: [2]u32 = @splat(0);
var prev_bits: [8]u32 = @splat(0);
var output_buf_pos: u32 = 0;
var output_buf_pos_mask: u32 = 0;
var output_buf: [0x40]u8 = @splat(0);
var bitgen: [8]BitGen = @splat(.{});
var contexts: [0x20]Context = @splat(.{});
var rev_inv_table: [0x100]u8 = @splat(0);
var ev_table: [0x21]EvEntry = @splat(.{});

fn recalc_rom_base(rbi: usize) void {
    const bank: u32 = rom_bank[rbi];
    const low: u32 = if ((bank & 0x80) != 0) ((bank & 0x7) << 20) else @as(u32, @intCast(rbi)) << 20;
    rom_base[rbi] = low;
    rom_base[4 + rbi] = @as(i64, (bank & 0x7) << 20) - @as(i64, (0xC0 + (@as(u32, @intCast(rbi)) << 4)) << 16);
}

fn read_rom_high(address: u32) u8 {
    const w: usize = (address >> 20) & 0x3;
    const index: i64 = rom_base[4 + w] + @as(i64, address);
    return cart.rom[@as(usize, @intCast(index)) & (cart.MAX_ROM_SIZE - 1)];
}

fn ready_input_bits(count: u32) void {
    if (input_bits_count < count) {
        input_bits = input_bits | (@as(u32, read_rom_high(input_addr)) << @as(u5, @intCast(8 - input_bits_count)));
        input_addr = input_addr +% 1;
        input_bits_count = input_bits_count + 8;
    }
}

fn advance_input_bits(count: u32) void {
    input_bits = input_bits << @as(u5, @intCast(count));
    input_bits_count = input_bits_count -% count;
}

fn get_input_bits(count: u32) u8 {
    ready_input_bits(count);
    const ret: u32 = (input_bits >> @as(u5, @intCast(16 - count))) & ((@as(u32, 1) << @as(u5, @intCast(count))) - 1);
    advance_input_bits(count);
    return @truncate(ret);
}

fn peek_input_byte() u8 {
    ready_input_bits(8);
    return @truncate(input_bits >> 8);
}

fn init_decomp(addr: u32) void {
    for (0..0x20) |c| {
        contexts[c].mps = false;
        contexts[c].pred = 0x20;
    }
    prev_bits = @splat(0);
    bitgen = @splat(.{});
    input_addr = addr;
    input_bits = 0;
    input_bits_count = 0;
    output_buf_pos = 0;
    depth = get_input_bits(2);
    const prevsel: u32 = get_input_bits(2);
    switch (depth) {
        0 => {
            output_buf_pos_mask = 0x0F;
            depth_planes = 2;
        },
        2 => {
            output_buf_pos_mask = 0x1F;
            depth_planes = 4;
        },
        else => {
            output_buf_pos_mask = 0x3F;
            depth_planes = 8;
        },
    }
    prev_bits_mask[0] = 0x1;
    switch (prevsel) {
        0 => prev_bits_mask[1] = 0x7 << 1,
        1 => prev_bits_mask[1] = 0x6 << 1,
        2 => prev_bits_mask[1] = 0x3 << 1,
        else => {
            prev_bits_mask[1] = 0x6 << 1;
            prev_bits_mask[0] = 0x3;
        },
    }
}

fn decomp_bit(plane: usize) void {
    var c: u32 = (prev_bits[plane] & prev_bits_mask[0]) | ((prev_bits[plane] >> 5) & prev_bits_mask[1]);
    c = c | ((@as(u32, @intCast(plane)) & 0x1) << 4);
    const ctx = &contexts[c];
    const gn: u32 = ev_table[ctx.pred].golomb_n;
    const bg = &bitgen[gn];
    var ret = ctx.mps;
    if (bg.run_counter == 0) {
        const tmp = peek_input_byte();
        bg.run_end_bit = (tmp >> 7) != 0;
        const mask: u32 = (@as(u32, 1) << @as(u5, @intCast(gn))) - 1;
        bg.run_counter = @truncate(1 + (@as(u32, rev_inv_table[tmp]) & mask));
        const extra: u32 = if ((tmp & 0x80) != 0) gn else 0;
        advance_input_bits(1 + extra);
    }
    bg.run_counter = bg.run_counter -% 1;
    if (bg.run_counter == 0) {
        ret = ret != bg.run_end_bit;
        if (bg.run_end_bit and ev_table[ctx.pred].mps_update_mask) {
            ctx.mps = !ctx.mps;
        }
        ctx.pred = if (bg.run_end_bit) ev_table[ctx.pred].next1 else ev_table[ctx.pred].next0;
    }
    prev_bits[plane] = (prev_bits[plane] << 1) | @intFromBool(ret);
}

fn do_decomp() void {
    if (depth == 3) {
        for (0..64) |i| {
            var tmp: u8 = 0;
            for (0..8) |p| {
                decomp_bit(p);
                tmp = tmp | (@as(u8, @intCast(prev_bits[p] & 1)) << @as(u3, @intCast(p)));
            }
            output_buf[i] = tmp;
        }
    } else {
        var p: usize = 0;
        for (0..4) |_| {
            if (p >= depth_planes) {
                break;
            }
            for (0..8) |y| {
                for (0..8) |_| {
                    decomp_bit(p + 0);
                    decomp_bit(p + 1);
                }
                output_buf[(p << 3) + (y << 1) + 0] = @truncate(prev_bits[p + 0]);
                output_buf[(p << 3) + (y << 1) + 1] = @truncate(prev_bits[p + 1]);
            }
            p = p + 2;
        }
    }
}

fn decomp_byte() u8 {
    if (output_buf_pos == 0) {
        do_decomp();
    }
    const ret = output_buf[output_buf_pos];
    output_buf_pos = (output_buf_pos + 1) & output_buf_pos_mask;
    dma_count = dma_count -% 1;
    if (dma_count == 0) {
        dma_trigger_addr = 0xFFFFFFFF;
    }
    return ret;
}

fn write_43xx(address: u32, value: u8) void {
    switch (address & 0xF) {
        0 => dma.write_43x0(address, value),
        2 => dma.write_43x2(address, value),
        3 => dma.write_43x3(address, value),
        4 => dma.write_43x4(address, value),
        5 => dma.write_43x5(address, value),
        6 => dma.write_43x6(address, value),
        else => {},
    }
    dma_regs[((address >> 1) & 0x78) + (address & 0x7)] = value;
}

fn read_lorom_slow(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    return lorom_byte(address);
}

fn read_lorom_var(address: u32) u8 {
    main.timestamp = main.timestamp +% main.mem_select_cycles;
    return lorom_byte(address);
}

fn lorom_byte(address: u32) u8 {
    const w: usize = (address >> 21) & 0x3;
    const index: i64 = rom_base[w] + @as(i64, address & 0x7FFF) + @as(i64, (address >> 1) & 0xF8000);
    return cart.rom[@intCast(index)];
}

fn read_hirom_var(address: u32) u8 {
    main.timestamp = main.timestamp +% main.mem_select_cycles;
    if (address == dma_trigger_addr) {
        return decomp_byte();
    }
    return read_rom_high(address);
}

fn de24(base: usize) u32 {
    return @as(u32, dma_regs[base]) | (@as(u32, dma_regs[base + 1]) << 8) | (@as(u32, dma_regs[base + 2]) << 16);
}

fn write_io(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    const w = address & 0x7;
    switch (w) {
        0x0 => dma_enable[0] = value,
        0x1 => {
            dma_enable[1] = value;
            dma_trigger_addr = 0xFFFFFFFF;
            for (0..8) |ch| {
                const bit: u8 = @as(u8, 1) << @as(u3, @intCast(ch));
                if ((dma_enable[0] & dma_enable[1] & bit) != 0 and (dma_regs[(ch << 3) + 0] & 0x88) == 0x08) {
                    dma_trigger_addr = de24((ch << 3) + 2);
                    dma_count = @as(u32, dma_regs[(ch << 3) + 5]) | (@as(u32, dma_regs[(ch << 3) + 6]) << 8);
                    init_decomp(dma_trigger_addr);
                    break;
                }
            }
        },
        0x4, 0x5, 0x6, 0x7 => {
            const rbi: usize = w & 0x3;
            rom_bank[rbi] = value;
            recalc_rom_base(rbi);
        },
        else => {},
    }
}

fn read_io(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    const w = address & 0x7;
    return switch (w) {
        0x0 => dma_enable[0],
        0x4, 0x5, 0x6, 0x7 => rom_bank[w & 0x3],
        else => 0,
    };
}

fn read_sram(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    return cart.ram[address & cart.ram_mask];
}

fn write_sram(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    cart.ram[address & cart.ram_mask] = value;
}

fn read_sram_8k(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    return cart.ram[address & 0x1FFF & cart.ram_mask];
}

fn write_sram_8k(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    cart.ram[address & 0x1FFF & cart.ram_mask] = value;
}

fn reset(powering_up: bool) void {
    _ = powering_up;
    for (0..4) |rbi| {
        rom_bank[rbi] = @intCast(rbi);
        recalc_rom_base(rbi);
    }
    dma_enable = @splat(0);
    dma_regs = @splat(0xFF);
    dma_trigger_addr = 0;
    dma_count = 0;
    depth = 0;
    depth_planes = 0;
    input_addr = 0;
    input_bits = 0;
    input_bits_count = 0;
    prev_bits_mask = @splat(0);
    prev_bits = @splat(0);
    output_buf_pos = 0;
    output_buf_pos_mask = 0;
    output_buf = @splat(0);
    bitgen = @splat(.{});
    for (0..0x20) |i| {
        contexts[i].mps = false;
        contexts[i].pred = 0x20;
    }
}

pub fn init() void {
    const have_ram = cart.ram_size != 0 and cart.ram_mask != NO_RAM;
    if (have_ram) {
        bus.set_a_handlers(0x700000, 0x73FFFF, &read_sram, &write_sram);
    }
    for (0..256) |bank| {
        const base: u32 = @intCast(bank << 16);
        if ((bank & 0x40) == 0) {
            for (0..8) |i| {
                bus.set_a_handler(base | (0x4800 + @as(u32, @intCast(i))), &read_io, &write_io);
            }
            if (have_ram) {
                bus.set_a_handlers(base | 0x6000, base | 0x7FFF, &read_sram_8k, &write_sram_8k);
            }
            const read: bus.ReadFn = if ((bank & 0x80) != 0) &read_lorom_var else &read_lorom_slow;
            const write: bus.WriteFn = if ((bank & 0x80) != 0) &bus.ob_write_var else &bus.ob_write_slow;
            bus.set_a_handlers(base | 0x8000, base | 0xFFFF, read, write);
            for (0..8) |ch| {
                const chba: u32 = base + 0x4300 + @as(u32, @intCast(ch << 4));
                for ([_]u32{ 0, 2, 3, 4, 5, 6 }) |off| {
                    const address = chba + off;
                    const existing = main.read_funcs[main.rw_index[address]];
                    bus.set_a_handler(address, existing, &write_43xx);
                }
            }
        } else if ((bank & 0x80) != 0) {
            bus.set_a_handlers(base, base | 0xFFFF, &read_hirom_var, &bus.ob_write_var);
        }
    }
    for (0..0x21) |i| {
        const e = &ev_table[i];
        e.mps_update_mask = (i & 0x1F) == 0;
        if (i < 0x18) {
            if (i < 0x10) {
                e.golomb_n = @intCast(i >> 2);
            } else {
                e.golomb_n = @intCast(4 + ((i >> 1) & 0x3));
            }
            e.next0 = @intCast(@min(0x17, i + 1));
            e.next1 = @intCast(if (i > 0) i - 1 else 0);
        } else if (i < 0x20) {
            const tab = [8]u8{ 0, 1, 3, 7, 11, 15, 17, 21 };
            e.golomb_n = @intCast(i - 0x18);
            e.next0 = @intCast(if (i == 0x1F) 0x17 else i + 1);
            e.next1 = tab[i & 0x7];
        } else {
            e.golomb_n = 0;
            e.next0 = 0x18;
            e.next1 = 0x18;
        }
    }
    for (0..0x100) |i| {
        var tmp: u8 = 0xFF;
        if ((i & 0x80) != 0) {
            const k: u32 = ~@as(u32, @intCast(i));
            tmp = @truncate(((k >> 6) & 0x1) | ((k >> 4) & 0x2) | ((k >> 2) & 0x4) | ((k >> 0) & 0x8) | ((k << 2) & 0x10) | ((k << 4) & 0x20) | ((k << 6) & 0x40));
        }
        rev_inv_table[i] = tmp;
    }
    cart.chip_reset = &reset;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &rom_bank,
        &rom_base,
        &dma_enable,
        &dma_regs,
        &dma_trigger_addr,
        &dma_count,
        &depth,
        &depth_planes,
        &input_addr,
        &input_bits,
        &input_bits_count,
        &prev_bits_mask,
        &prev_bits,
        &output_buf_pos,
        &output_buf_pos_mask,
        &output_buf,
        &bitgen,
        &contexts,
    });
}
