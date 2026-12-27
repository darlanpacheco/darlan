const bus = @import("bus.zig");
const cart = @import("cart.zig");
const cpu_module = @import("cpu.zig");

const w65816 = cpu_module.w65816;
const main = &bus.cpum;

const NO_RAM: usize = @import("std").math.maxInt(usize);

pub var sa1: w65816.Misc = .{ .rw_index = &bus.rw_index_storage };
pub var core: w65816.Core = .{ .bus = &sa1 };

var read_funcs: [768]w65816.ReadFn = @splat(&empty_read);
var write_funcs: [768]w65816.WriteFn = @splat(&empty_write);
var rw_index: [0x8001]u16 = @splat(0);

var vector_space: [16]u8 = @splat(0);
var vector_mask: [16]u8 = @splat(0);
var main_vectors: [4]u8 = @splat(0);

var sa1_cpu_control: u8 = 0;
var sa1_cpu_irq_enable: u8 = 0;
var sa1_cpu_irq_pending: u8 = 0;
var main_cpu_control: u8 = 0;
var main_cpu_irq_enable: u8 = 0;
var main_cpu_irq_pending: u8 = 0;

var dma_control: u8 = 0;
var dma_char_conv_param: u8 = 0;
var dma_source_addr: u32 = 0;
var dma_dest_addr: u32 = 0;
var dma_length: u32 = 0;
var dma_finish_ts: u32 = 0x7FFFFFFF;

var dma_char_conv_source_x_tile: u32 = 0;
var dma_char_conv_source_y_tile: u32 = 0;
var dma_char_conv_ccv_counter: u32 = 0;
var char_conv_tile_y: u32 = 0;
var char_conv_bm_regs: [16]u8 = @splat(0);
var dma_char_conv_auto_active: bool = false;
var rom_bank: [4]u8 = @splat(0);
var rom_base: [8]i64 = @splat(0);
var main_bwram_bank: u8 = 0;
var sa1_bwram_bank: u8 = 0;
var bwram_write_enable: [2]bool = @splat(false);
var bwram_write_protect_size: u8 = 0;
var iwram_write_enable: [2]u8 = @splat(0);
var bwram_bitmap_format: bool = false;

var math_control: u8 = 0;
var var_len_control: u8 = 0;
var math_param: [2]u16 = @splat(0);
var math_result: u64 = 0;
var var_len_addr: u32 = 0;
var var_len_cur_addr: u32 = 0;
var var_len_cur_bit_offs: u32 = 0;
var var_len_buffer: u32 = 0;
var sa1_cpu_bound_ts: u32 = 0;

var iram: [0x800]u8 = @splat(0);

fn empty_read(address: u32) u8 {
    _ = address;
    return 0;
}

fn empty_write(address: u32, value: u8) void {
    _ = address;
    _ = value;
}

fn sa1_read(address: u32) u8 {
    const i: usize = rw_index[address >> 9];
    const slot: usize = if (i != 0) i else (address & 0x1FF);
    return read_funcs[slot](address);
}

fn sa1_write(address: u32, value: u8) void {
    const i: usize = rw_index[address >> 9];
    const slot: usize = if (i != 0) i else (address & 0x1FF);
    write_funcs[slot](address, value);
}

fn set_sa1_handlers(a1: u32, a2: u32, read_handler: w65816.ReadFn, write_handler: w65816.WriteFn, special: bool) void {
    if (special) {
        rw_index[a1 >> 9] = 0;
        var a = a1;
        for (0..0x10000) |_| {
            if (a > a2) {
                break;
            }
            read_funcs[a & 0x1FF] = read_handler;
            write_funcs[a & 0x1FF] = write_handler;
            a = a + 1;
        }
    } else {
        var index: usize = 512;
        for (0..256) |_| {
            if (index >= 768) {
                break;
            }
            const free = read_funcs[index] == &empty_read and write_funcs[index] == &empty_write;
            if (free or (read_funcs[index] == read_handler and write_funcs[index] == write_handler)) {
                break;
            }
            index = index + 1;
        }
        read_funcs[index] = read_handler;
        write_funcs[index] = write_handler;
        var a = a1;
        for (0..0x8000) |_| {
            if (a > a2) {
                break;
            }
            rw_index[a >> 9] = @intCast(index);
            a = a + 512;
        }
        rw_index[0x8000] = rw_index[0x7FFF];
    }
}

fn sa1_set_irq(active: bool) void {
    sa1.combined_ni_state = sa1.combined_ni_state & ~@as(u8, 0x04);
    if (active) {
        sa1.combined_ni_state = sa1.combined_ni_state | 0x04;
    }
}

fn recalc_rom_base(w: usize) void {
    const bank: u32 = rom_bank[w];
    const low: u32 = if ((bank & 0x80) != 0) ((bank & 0x7) << 20) else @as(u32, @intCast(w)) << 20;
    rom_base[w] = low;
    const high: i64 = @as(i64, (bank & 0x7) << 20) - @as(i64, (0xC0 + (@as(u32, @intCast(w)) << 4)) << 16);
    rom_base[4 + w] = high;
}

fn read_rom_at(region: usize, address: u32) u8 {
    var index: i64 = 0;
    if (region < 4) {
        index = rom_base[region] + @as(i64, address & 0x7FFF) + @as(i64, (address >> 1) & 0xF8000);
    } else {
        index = rom_base[region] + @as(i64, address);
    }
    return cart.rom[@intCast(index)];
}

fn dma_read_rom(address: u32) u8 {
    var region: usize = 0;
    if (address >= 0xC00000) {
        region = (address >> 20) & 0x7;
    } else {
        region = ((address >> 22) & 0x2) + ((address >> 21) & 0x1);
    }
    return read_rom_at(region, address);
}

fn region_of(address: u32) usize {
    const bank = address >> 16;
    if (bank >= 0xC0) {
        return 4 + ((bank - 0xC0) >> 4);
    }
    if (bank >= 0xA0) {
        return 3;
    }
    if (bank >= 0x80) {
        return 2;
    }
    if (bank >= 0x20) {
        return 1;
    }
    return 0;
}

fn update(timestamp: u32) void {
    sa1_cpu_bound_ts = timestamp;
    sa1.next_event_ts = @min(dma_finish_ts, sa1_cpu_bound_ts);
    core.run();
}

fn event_handler(timestamp: u32) u32 {
    update(timestamp);
    return timestamp +% 256;
}

fn sa1_run_dma() void {
    sa1.timestamp = sa1.next_event_ts;
}

fn sa1_handle_events() void {
    if (sa1.timestamp >= dma_finish_ts) {
        if ((sa1_cpu_irq_enable & 0x20) != 0) {
            sa1_cpu_irq_pending = sa1_cpu_irq_pending | 0x20;
            sa1_set_irq((sa1_cpu_irq_pending & 0xE0) != 0);
        }
        dma_finish_ts = 0x7FFFFFFF;
    }
    sa1.next_event_ts = @min(dma_finish_ts, sa1_cpu_bound_ts);
    if (sa1.timestamp >= sa1_cpu_bound_ts) {
        sa1.exit();
    }
}

fn adjust_ts(delta: i32) void {
    sa1.timestamp = sa1.timestamp +% @as(u32, @bitCast(delta));
    if (dma_finish_ts != 0x7FFFFFFF) {
        const moved: i64 = @as(i64, dma_finish_ts) + @as(i64, delta);
        dma_finish_ts = if (moved < 0) 0 else @intCast(moved);
    }
}

fn iram_write_main(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    update(main.timestamp);
    const a = address & 0x7FF;
    if (((iwram_write_enable[0] >> @as(u3, @intCast(a >> 8))) & 1) != 0) {
        iram[a] = value;
    }
}

fn iram_write_sa1(address: u32, value: u8) void {
    sa1.timestamp = sa1.timestamp +% 2;
    const a = address & 0x7FF;
    if (((iwram_write_enable[1] >> @as(u3, @intCast(a >> 8))) & 1) != 0) {
        iram[a] = value;
    }
}

fn iram_read_main(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    update(main.timestamp);
    return iram[address & 0x7FF];
}

fn iram_read_sa1(address: u32) u8 {
    sa1.timestamp = sa1.timestamp +% 2;
    return iram[address & 0x7FF];
}

fn dma_run_normal(timestamp: u32) void {
    var cur_source: u32 = dma_source_addr;
    var cur_dest: u32 = dma_dest_addr;
    var cur_count: u32 = dma_length;
    const source_mem: u32 = dma_control & 0x3;
    const dest_mem: u32 = if ((dma_control & 0x4) != 0) 1 else 0;
    const shift: u5 = if (source_mem == 1 or dest_mem == 1) 1 else 0;
    dma_finish_ts = timestamp +% (dma_length << shift);
    if (((source_mem & 2) != 0 and dest_mem == 0) or (source_mem == 1 and dest_mem == 1)) {
        return;
    }
    if (cur_count == 0) {
        return;
    }
    for (0..0x10000) |_| {
        if (cur_count == 0) {
            break;
        }
        var tmp: u8 = 0xFF;
        if ((source_mem & 2) != 0) {
            tmp = iram[cur_source & 0x7FF];
        } else if (source_mem == 1 and cart.ram_mask != NO_RAM) {
            tmp = cart.ram[cur_source & cart.ram_mask];
        } else if (source_mem == 0) {
            tmp = dma_read_rom(cur_source & 0xFFFFFF);
        }
        if (dest_mem == 1 and cart.ram_mask != NO_RAM) {
            cart.ram[cur_dest & cart.ram_mask] = tmp;
        } else if (dest_mem == 0) {
            iram[cur_dest & 0x7FF] = tmp;
        }
        cur_count = cur_count - 1;
        cur_source = cur_source +% 1;
        cur_dest = cur_dest +% 1;
    }
}

fn write_char_conv_bm_reg(which: usize, value: u8) void {
    char_conv_bm_regs[which] = value;
    const depth: u3 = @intCast(dma_char_conv_param & 0x3);
    const bpp: usize = @as(usize, 8) >> depth;
    if (which == 0x7 or which == 0xF) {
        var tmp: [8]u8 = @splat(0);
        for (0..8) |x| {
            const pix: u32 = char_conv_bm_regs[x + (which & 8)];
            for (0..bpp) |i| {
                tmp[i] = tmp[i] | (@as(u8, @intCast((pix >> @as(u5, @intCast(i))) & 1)) << @as(u3, @intCast(7 - x)));
            }
        }
        const tile_hi: u32 = if ((char_conv_tile_y & 8) != 0) 1 else 0;
        const iro: u32 = dma_dest_addr +% ((char_conv_tile_y & 0x7) << 1) +% (tile_hi << @as(u5, @intCast(6 - depth)));
        for (0..bpp) |i| {
            const index: u32 = (iro +% (@as(u32, @intCast(i)) & 1) +% ((@as(u32, @intCast(i)) >> 1) << 4)) & 0x7FF;
            iram[index] = tmp[i];
        }
        char_conv_tile_y = (char_conv_tile_y + 1) & 0xF;
    }
}

fn dma_run_char_conv_iter() void {
    const depth: u5 = @intCast(dma_char_conv_param & 0x3);
    const vw: u5 = @intCast((dma_char_conv_param >> 2) & 0x7);
    if (cart.ram_mask == NO_RAM) {
        for (0..64) |i| {
            write_char_conv_bm_reg(i & 0xF, 0xFF);
        }
    } else {
        for (0..8) |y| {
            for (0..8) |x| {
                const source_x: u32 = @as(u32, @intCast(x)) + (dma_char_conv_source_x_tile << 3);
                const source_y: u32 = @as(u32, @intCast(y)) + (dma_char_conv_source_y_tile << 3);
                const bwoffs: u32 = dma_source_addr +% (((source_y << (3 + vw)) +% source_x) >> depth);
                const src_shift: u5 = @intCast((x & ((@as(usize, 1) << @as(u3, @intCast(depth))) - 1)) << @as(u3, @intCast(3 - depth)));
                const pix: u32 = @as(u32, cart.ram[bwoffs & cart.ram_mask]) >> src_shift;
                write_char_conv_bm_reg(((y & 1) << 3) + x, @truncate(pix));
            }
        }
    }
    dma_char_conv_source_x_tile = (dma_char_conv_source_x_tile + 1) & ((@as(u32, 1) << vw) - 1);
    if (dma_char_conv_source_x_tile == 0) {
        dma_char_conv_source_y_tile = dma_char_conv_source_y_tile + 1;
    }
}

fn dma_read_ccv_bwram() u8 {
    const depth: u5 = @intCast(dma_char_conv_param & 0x3);
    if ((dma_char_conv_ccv_counter & (@as(u32, 0x3F) >> depth)) == 0) {
        dma_run_char_conv_iter();
    }
    const ret = iram[(dma_dest_addr +% (dma_char_conv_ccv_counter & (@as(u32, 0x7F) >> depth))) & 0x7FF];
    dma_char_conv_ccv_counter = dma_char_conv_ccv_counter +% 1;
    return ret;
}

fn write_shared_dma_reg(timestamp: u32, reg: u32, value: u8) void {
    if (reg == 0x2231) {
        dma_char_conv_param = value & 0x1F;
        if ((value & 0x80) != 0) {
            dma_char_conv_auto_active = false;
        }
    } else if (reg >= 0x2232 and reg <= 0x2234) {
        const shift: u5 = @intCast(((reg - 0x2232) & 0x3) << 3);
        dma_source_addr = (dma_source_addr & ~(@as(u32, 0xFF) << shift)) | (@as(u32, value) << shift);
    } else if (reg >= 0x2235 and reg <= 0x2237) {
        const offs: u32 = (reg - 0x2235) & 0x3;
        const shift: u5 = @intCast(offs << 3);
        dma_dest_addr = (dma_dest_addr & ~(@as(u32, 0xFF) << shift)) | (@as(u32, value) << shift);
        const need: u32 = 1 + (if ((dma_control & 0x4) != 0) @as(u32, 1) else 0);
        if ((dma_control & 0xA0) == 0x80 and offs == need) {
            dma_run_normal(timestamp);
        } else if ((dma_control & 0xA0) == 0xA0 and offs == 1) {
            char_conv_tile_y = 0;
            if ((dma_control & 0x10) != 0) {
                dma_char_conv_auto_active = true;
                dma_char_conv_source_x_tile = 0;
                dma_char_conv_source_y_tile = 0;
                dma_char_conv_ccv_counter = 0;
                if ((main_cpu_irq_enable & 0x20) != 0) {
                    main_cpu_irq_pending = main_cpu_irq_pending | 0x20;
                    main.set_irq(main_cpu_irq_pending != 0, w65816.IRQ_SOURCE_CART);
                }
            }
        }
    }
}

fn main_write_io(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    update(main.timestamp);
    const reg = address & 0xFFFF;
    switch (reg) {
        0x2200 => {
            const old = sa1_cpu_control;
            if ((value & sa1_cpu_irq_enable & 0x10) != 0) {
                sa1_cpu_irq_pending = sa1_cpu_irq_pending | 0x10;
                sa1.set_nmi((sa1_cpu_irq_pending & 0x10) != 0);
            }
            if ((value & sa1_cpu_irq_enable & 0x80) != 0) {
                sa1_cpu_irq_pending = sa1_cpu_irq_pending | 0x80;
                sa1_set_irq((sa1_cpu_irq_pending & 0xE0) != 0);
            }
            sa1_cpu_control = value;
            if (((old ^ sa1_cpu_control) & old & 0x20) != 0) {
                sa1.halted = 0;
                core.cpu_reset(false);
                sa1_set_irq((sa1_cpu_irq_pending & 0xE0) != 0);
            } else if ((sa1_cpu_control & 0x20) != 0) {
                sa1.halted = w65816.HALTED_DMA;
            }
        },
        0x2201 => main_cpu_irq_enable = value & 0xA0,
        0x2202 => {
            main_cpu_irq_pending = main_cpu_irq_pending & ~value;
            main.set_irq(main_cpu_irq_pending != 0, w65816.IRQ_SOURCE_CART);
        },
        0x2203, 0x2204, 0x2205, 0x2206, 0x2207, 0x2208 => {
            const table = [6]usize{ 0xFFEC, 0xFFED, 0xFFEA, 0xFFEB, 0xFFEE, 0xFFEF };
            vector_space[table[reg - 0x2203] & 0xF] = value;
        },
        0x2220, 0x2221, 0x2222, 0x2223 => {
            rom_bank[reg & 0x3] = value & 0x87;
            recalc_rom_base(reg & 0x3);
        },
        0x2224 => main_bwram_bank = value & 0x1F,
        0x2226 => bwram_write_enable[0] = (value >> 7) != 0,
        0x2228 => bwram_write_protect_size = value & 0xF,
        0x2229 => iwram_write_enable[0] = value,
        0x2231, 0x2232, 0x2233, 0x2234, 0x2235, 0x2236, 0x2237 => write_shared_dma_reg(main.timestamp, reg, value),
        else => {},
    }
}

fn main_read_io(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    update(main.timestamp);
    return switch (address & 0xFFFF) {
        0x2300 => main_cpu_control | main_cpu_irq_pending,
        0x230E => 0x23,
        else => 0,
    };
}

fn main_read_vector(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    const w: u32 = (address >> 2) & 1;
    const bit: u8 = if (w != 0) 0x40 else 0x10;
    if ((main_cpu_control & bit) != 0) {
        return main_vectors[(w << 1) + (address & 1)];
    }
    return read_rom_at(0, address);
}

fn sa1_read_vector(address: u32) u8 {
    sa1.timestamp = sa1.timestamp +% 2;
    var ret = read_rom_at(0, address);
    if (address >= 0xFFE0 and sa1.vector_pull) {
        const index = address & 0xF;
        ret = (ret & vector_mask[index]) | vector_space[index];
    }
    return ret;
}

fn main_read_rom(address: u32) u8 {
    const region = region_of(address);
    main.timestamp = main.timestamp +% (if (region >= 2) @as(u32, main.mem_select_cycles) else bus.MEMCYC_SLOW);
    return read_rom_at(region, address);
}

fn sa1_read_rom(address: u32) u8 {
    sa1.timestamp = sa1.timestamp +% 2;
    return read_rom_at(region_of(address), address);
}

fn main_read_bwram_40(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    update(main.timestamp);
    if (dma_char_conv_auto_active) {
        return dma_read_ccv_bwram();
    }
    return cart.ram[address & cart.ram_mask];
}

fn sa1_read_bwram_40(address: u32) u8 {
    sa1.timestamp = sa1.timestamp +% 4;
    return cart.ram[address & cart.ram_mask];
}

fn main_write_bwram_40(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    update(main.timestamp);
    cart.ram[address & cart.ram_mask] = value;
}

fn sa1_write_bwram_40(address: u32, value: u8) void {
    sa1.timestamp = sa1.timestamp +% 4;
    cart.ram[address & cart.ram_mask] = value;
}

fn main_read_bwram_banked(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    update(main.timestamp);
    return cart.ram[((address & 0x1FFF) + (@as(u32, main_bwram_bank) << 13)) & cart.ram_mask];
}

fn main_write_bwram_banked(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    update(main.timestamp);
    cart.ram[((address & 0x1FFF) + (@as(u32, main_bwram_bank) << 13)) & cart.ram_mask] = value;
}

fn read_bw_bitmap(address: u32) u8 {
    if (bwram_bitmap_format) {
        return (cart.ram[(address >> 2) & cart.ram_mask] >> @as(u3, @intCast((address & 3) << 1))) & 0x3;
    }
    return (cart.ram[(address >> 1) & cart.ram_mask] >> @as(u3, @intCast((address & 1) << 2))) & 0xF;
}

fn write_bw_bitmap(address: u32, value: u8) void {
    if (bwram_bitmap_format) {
        const shift: u3 = @intCast((address & 3) << 1);
        const index = (address >> 2) & cart.ram_mask;
        cart.ram[index] = (cart.ram[index] & ~(@as(u8, 0x3) << shift)) | ((value & 0x3) << shift);
    } else {
        const shift: u3 = @intCast((address & 1) << 2);
        const index = (address >> 1) & cart.ram_mask;
        cart.ram[index] = (cart.ram[index] & (@as(u8, 0xF0) >> shift)) | ((value & 0xF) << shift);
    }
}

fn sa1_read_bwram_banked(address: u32) u8 {
    sa1.timestamp = sa1.timestamp +% 4;
    const index: u32 = (address & 0x1FFF) + (@as(u32, sa1_bwram_bank & 0x7F) << 13);
    if ((sa1_bwram_bank & 0x80) != 0) {
        return read_bw_bitmap(index);
    }
    return cart.ram[index & cart.ram_mask];
}

fn sa1_write_bwram_banked(address: u32, value: u8) void {
    sa1.timestamp = sa1.timestamp +% 4;
    const index: u32 = (address & 0x1FFF) + (@as(u32, sa1_bwram_bank & 0x7F) << 13);
    if ((sa1_bwram_bank & 0x80) != 0) {
        write_bw_bitmap(index, value);
    } else {
        cart.ram[index & cart.ram_mask] = value;
    }
}

fn sa1_read_bwram_bitmap(address: u32) u8 {
    sa1.timestamp = sa1.timestamp +% 4;
    return read_bw_bitmap(address);
}

fn sa1_write_bwram_bitmap(address: u32, value: u8) void {
    sa1.timestamp = sa1.timestamp +% 4;
    if (!bwram_write_enable[1]) {
        return;
    }
    write_bw_bitmap(address, value);
}

fn sa1_ob_write(address: u32, value: u8) void {
    _ = address;
    _ = value;
    sa1.timestamp = sa1.timestamp +% 2;
}

fn sa1_ob_read(address: u32) u8 {
    _ = address;
    sa1.timestamp = sa1.timestamp +% 2;
    return main.mdr;
}

fn var_len_start() void {
    var_len_cur_bit_offs = 0;
    var_len_cur_addr = var_len_addr;
    var_len_buffer = 0;
    for (0..3) |i| {
        const tmp: u32 = dma_read_rom(var_len_cur_addr & 0xFFFFFF);
        var_len_buffer = var_len_buffer | (tmp << @as(u5, @intCast(i << 3)));
        var_len_cur_addr = var_len_cur_addr +% 1;
    }
}

fn var_len_advance() void {
    var_len_cur_bit_offs = var_len_cur_bit_offs +% (((@as(u32, var_len_control) -% 1) & 0xF) + 1);
    for (0..4) |_| {
        if (var_len_cur_bit_offs < 8) {
            break;
        }
        var_len_cur_bit_offs = var_len_cur_bit_offs - 8;
        var_len_buffer = var_len_buffer >> 8;
        const tmp: u32 = dma_read_rom(var_len_cur_addr & 0xFFFFFF);
        var_len_buffer = var_len_buffer | (tmp << 16);
        var_len_cur_addr = var_len_cur_addr +% 1;
    }
}

fn math_result_set(value: i32) void {
    const wide: i64 = value;
    math_result = @bitCast(wide);
}

fn sa1_write_io(address: u32, value: u8) void {
    sa1.timestamp = sa1.timestamp +% 2;
    const reg = address & 0xFFFF;
    switch (reg) {
        0x2209 => {
            if ((value & main_cpu_irq_enable & 0x80) != 0) {
                main_cpu_irq_pending = main_cpu_irq_pending | 0x80;
                main.set_irq(main_cpu_irq_pending != 0, w65816.IRQ_SOURCE_CART);
            }
            main_cpu_control = value & 0x5F;
        },
        0x220A => sa1_cpu_irq_enable = value & 0xF0,
        0x220B => {
            sa1_cpu_irq_pending = sa1_cpu_irq_pending & ~value;
            sa1.set_nmi((sa1_cpu_irq_pending & 0x10) != 0);
            sa1_set_irq((sa1_cpu_irq_pending & 0xE0) != 0);
        },
        0x220C, 0x220D, 0x220E, 0x220F => main_vectors[reg & 0x3] = value,
        0x2225 => sa1_bwram_bank = value,
        0x2227 => bwram_write_enable[1] = (value >> 7) != 0,
        0x222A => iwram_write_enable[1] = value,
        0x2230 => dma_control = value & 0xF7,
        0x2231, 0x2232, 0x2233, 0x2234, 0x2235, 0x2236, 0x2237 => write_shared_dma_reg(sa1.timestamp, reg, value),
        0x2238 => dma_length = (dma_length & 0xFF00) | value,
        0x2239 => dma_length = (dma_length & 0x00FF) | (@as(u32, value) << 8),
        0x223F => bwram_bitmap_format = (value >> 7) != 0,
        0x2240, 0x2241, 0x2242, 0x2243, 0x2244, 0x2245, 0x2246, 0x2247, 0x2248, 0x2249, 0x224A, 0x224B, 0x224C, 0x224D, 0x224E, 0x224F => write_char_conv_bm_reg(reg & 0xF, value),
        0x2250 => {
            math_control = value & 0x3;
            if ((value & 2) != 0) {
                math_result = 0;
            }
        },
        0x2251 => math_param[0] = (math_param[0] & 0xFF00) | value,
        0x2252 => math_param[0] = (math_param[0] & 0x00FF) | (@as(u16, value) << 8),
        0x2253 => math_param[1] = (math_param[1] & 0xFF00) | value,
        0x2254 => {
            math_param[1] = (math_param[1] & 0x00FF) | (@as(u16, value) << 8);
            const p0: i16 = @bitCast(math_param[0]);
            const p1: i16 = @bitCast(math_param[1]);
            switch (math_control) {
                0 => math_result_set(@as(i32, p0) * @as(i32, p1)),
                1 => {
                    if (math_param[1] == 0) {
                        math_result = 0;
                    } else {
                        const divisor: i32 = math_param[1];
                        const a: u16 = @truncate(@as(u32, @bitCast(@divTrunc(@as(i32, p0), divisor))));
                        const b: u16 = @truncate(@as(u32, @bitCast(@rem(@as(i32, p0), divisor))));
                        math_result = @as(u64, a) | (@as(u64, b) << 16);
                    }
                },
                2 => {
                    const wide: i64 = @as(i32, p0) * @as(i32, p1);
                    math_result = math_result +% @as(u64, @bitCast(wide));
                },
                else => {},
            }
        },
        0x2258 => {
            var_len_control = value & 0x8F;
            var_len_advance();
        },
        0x2259 => var_len_addr = (var_len_addr & 0xFFFF00) | value,
        0x225A => var_len_addr = (var_len_addr & 0xFF00FF) | (@as(u32, value) << 8),
        0x225B => {
            var_len_addr = (var_len_addr & 0x00FFFF) | (@as(u32, value) << 16);
            var_len_start();
        },
        else => {},
    }
}

fn sa1_read_io(address: u32) u8 {
    sa1.timestamp = sa1.timestamp +% 2;
    const reg = address & 0xFFFF;
    switch (reg) {
        0x2301 => return (sa1_cpu_control & 0x0F) | sa1_cpu_irq_pending,
        0x2306, 0x2307, 0x2308, 0x2309, 0x230A => return @truncate(math_result >> @as(u6, @intCast(((reg - 0x2306) & 0x7) << 3))),
        0x230C => return @truncate(var_len_buffer >> @as(u5, @intCast(var_len_cur_bit_offs))),
        0x230D => {
            const ret: u8 = @truncate(var_len_buffer >> @as(u5, @intCast(8 + var_len_cur_bit_offs)));
            if ((var_len_control & 0x80) != 0) {
                var_len_advance();
            }
            return ret;
        },
        else => return 0,
    }
}

fn reset(powering_up: bool) void {
    if (powering_up) {
        core.cpu_reset(true);
    }
    vector_space = @splat(0);
    main_vectors = @splat(0);
    sa1_cpu_control = 0x20;
    sa1.halted = w65816.HALTED_DMA;
    sa1_cpu_irq_enable = 0;
    sa1_cpu_irq_pending = 0;
    main_cpu_control = 0;
    main_cpu_irq_enable = 0;
    main_cpu_irq_pending = 0;
    main.set_irq(false, w65816.IRQ_SOURCE_CART);
    dma_control = 0;
    dma_char_conv_param = 0;
    dma_source_addr = 0;
    dma_dest_addr = 0;
    dma_length = 0;
    dma_finish_ts = 0x7FFFFFFF;
    dma_char_conv_auto_active = false;
    dma_char_conv_source_x_tile = 0;
    dma_char_conv_source_y_tile = 0;
    dma_char_conv_ccv_counter = 0;
    char_conv_bm_regs = @splat(0);
    char_conv_tile_y = 0;
    for (0..4) |i| {
        rom_bank[i] = @intCast(i);
        recalc_rom_base(i);
    }
    main_bwram_bank = 0;
    sa1_bwram_bank = 0;
    bwram_write_enable = @splat(false);
    iwram_write_enable = @splat(0);
    bwram_write_protect_size = 0;
    bwram_bitmap_format = false;
    math_control = 0;
    math_param = @splat(0);
    math_result = 0;
    var_len_control = 0;
    var_len_addr = 0;
    var_len_cur_addr = 0;
    var_len_cur_bit_offs = 0;
    var_len_buffer = 0;
    if (powering_up) {
        iram = @splat(0);
    }
}

pub fn init() void {
    for (0..16) |i| {
        vector_mask[i] = if (i >= 0xA) 0x00 else 0xFF;
        vector_space[i] = 0;
    }
    sa1 = .{ .rw_index = &bus.rw_index_storage };
    sa1.io_cycles = 2;
    sa1.alt_read = &sa1_read;
    sa1.alt_write = &sa1_write;
    sa1.run_dma = &sa1_run_dma;
    sa1.handle_events = &sa1_handle_events;
    core = .{ .bus = &sa1 };
    read_funcs = @splat(&empty_read);
    write_funcs = @splat(&empty_write);
    rw_index = @splat(0);
    set_sa1_handlers(0x000000, 0xFFFFFF, &sa1_ob_read, &sa1_ob_write, false);
    bus.set_a_handlers(0x400000, 0x7DFFFF, &bus.ob_read_slow, &bus.ob_write_slow);
    const have_ram = cart.ram_mask != NO_RAM;
    for (0..256) |bank| {
        const base: u32 = @intCast(bank << 16);
        if (bank >= 0x40 and bank <= 0x4F) {
            if (have_ram) {
                bus.set_a_handlers(base, base | 0xFFFF, &main_read_bwram_40, &main_write_bwram_40);
                set_sa1_handlers(base, base | 0xFFFF, &sa1_read_bwram_40, &sa1_write_bwram_40, false);
            }
        } else if ((bank & 0x40) == 0) {
            const write: bus.WriteFn = if ((bank & 0x80) != 0) &bus.ob_write_var else &bus.ob_write_slow;
            bus.set_a_handlers(base | 0x8000, base | 0xFFFF, &main_read_rom, write);
            set_sa1_handlers(base | 0x8000, base | 0xFFFF, &sa1_read_rom, &sa1_ob_write, false);
            if (bank == 0) {
                const offsets = [4]u32{ 0, 1, 16, 17 };
                for (offsets) |offs| {
                    bus.set_a_handler(0xFFEA + offs, &main_read_vector, &bus.ob_write_slow);
                    bus.set_a_handler(0xFFEE + offs, &main_read_vector, &bus.ob_write_slow);
                }
                set_sa1_handlers(0xFE00, 0xFFFF, &sa1_read_vector, &sa1_ob_write, false);
            }
        } else if (bank >= 0xC0) {
            bus.set_a_handlers(base, base | 0xFFFF, &main_read_rom, &bus.ob_write_var);
            set_sa1_handlers(base, base | 0xFFFF, &sa1_read_rom, &sa1_ob_write, false);
        }
        if (bank >= 0x60 and bank <= 0x6F) {
            set_sa1_handlers(base, base | 0xFFFF, &sa1_read_bwram_bitmap, &sa1_write_bwram_bitmap, false);
        }
        if ((bank & 0x40) == 0) {
            bus.set_a_handlers(base | 0x3000, base | 0x37FF, &iram_read_main, &iram_write_main);
            set_sa1_handlers(base | 0x3000, base | 0x37FF, &iram_read_sa1, &iram_write_sa1, false);
            set_sa1_handlers(base, base | 0x07FF, &iram_read_sa1, &iram_write_sa1, false);
            if (have_ram) {
                bus.set_a_handlers(base | 0x6000, base | 0x7FFF, &main_read_bwram_banked, &main_write_bwram_banked);
                set_sa1_handlers(base | 0x6000, base | 0x7FFF, &sa1_read_bwram_banked, &sa1_write_bwram_banked, false);
            }
            set_sa1_handlers(base | 0x2200, base | 0x23FF, &sa1_ob_read, &sa1_ob_write, true);
            const main_writes = [_]u32{ 0x2200, 0x2201, 0x2202, 0x2203, 0x2204, 0x2205, 0x2206, 0x2207, 0x2208, 0x2220, 0x2221, 0x2222, 0x2223, 0x2224, 0x2226, 0x2228, 0x2229, 0x2231, 0x2232, 0x2233, 0x2234, 0x2235, 0x2236, 0x2237 };
            for (main_writes) |reg| {
                bus.set_a_handler(base | reg, &bus.ob_read_fast, &main_write_io);
            }
            bus.set_a_handler(base | 0x2300, &main_read_io, &bus.ob_write_fast);
            bus.set_a_handler(base | 0x230E, &main_read_io, &bus.ob_write_fast);
            const sa1_writes = [_]u32{
                0x2209, 0x220A, 0x220B, 0x220C, 0x220D, 0x220E, 0x220F, 0x2210, 0x2211, 0x2212, 0x2213, 0x2214, 0x2215, 0x2225, 0x2227, 0x222A,
                0x2230, 0x2231, 0x2232, 0x2233, 0x2234, 0x2235, 0x2236, 0x2237, 0x2238, 0x2239, 0x223F, 0x2240, 0x2241, 0x2242, 0x2243, 0x2244,
                0x2245, 0x2246, 0x2247, 0x2248, 0x2249, 0x224A, 0x224B, 0x224C, 0x224D, 0x224E, 0x224F, 0x2250, 0x2251, 0x2252, 0x2253, 0x2254,
                0x2258, 0x2259, 0x225A, 0x225B,
            };
            for (sa1_writes) |reg| {
                set_sa1_handlers(base | reg, base | reg, &sa1_ob_read, &sa1_write_io, true);
            }
            const sa1_reads = [_]u32{ 0x2301, 0x2302, 0x2303, 0x2304, 0x2305, 0x2306, 0x2307, 0x2308, 0x2309, 0x230A, 0x230B, 0x230C, 0x230D };
            for (sa1_reads) |reg| {
                set_sa1_handlers(base | reg, base | reg, &sa1_read_io, &sa1_ob_write, true);
            }
        }
    }
    cart.chip_reset = &reset;
    cart.chip_event = &event_handler;
    cart.chip_adjust_ts = &adjust_ts;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &read_funcs,
        &write_funcs,
        &rw_index,
        &vector_space,
        &vector_mask,
        &main_vectors,
        &sa1_cpu_control,
        &sa1_cpu_irq_enable,
        &sa1_cpu_irq_pending,
        &main_cpu_control,
        &main_cpu_irq_enable,
        &main_cpu_irq_pending,
        &dma_control,
        &dma_char_conv_param,
        &dma_source_addr,
        &dma_dest_addr,
        &dma_length,
        &dma_finish_ts,
        &dma_char_conv_source_x_tile,
        &dma_char_conv_source_y_tile,
        &dma_char_conv_ccv_counter,
        &char_conv_tile_y,
        &char_conv_bm_regs,
        &dma_char_conv_auto_active,
        &rom_bank,
        &rom_base,
        &main_bwram_bank,
        &sa1_bwram_bank,
        &bwram_write_enable,
        &bwram_write_protect_size,
        &iwram_write_enable,
        &bwram_bitmap_format,
        &math_control,
        &var_len_control,
        &math_param,
        &math_result,
        &var_len_addr,
        &var_len_cur_addr,
        &var_len_cur_bit_offs,
        &var_len_buffer,
        &sa1_cpu_bound_ts,
        &iram,
    });
}
