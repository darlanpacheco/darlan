const bus = @import("bus.zig");
const cart = @import("cart.zig");
const cpu_module = @import("cpu.zig");

const w65816 = cpu_module.w65816;
const main = &bus.cpum;

const tno_shift_tab: [4]u32 = .{ 4, 5, 6, 6 };
const wtt: [4]u32 = .{ 2 * 3, 4 * 3, 8 * 3, 8 * 3 };
const mask_tab: [4]u32 = .{ 0x3, 0xF, 0xFF, 0xFF };

const KIND_DUMMY: u8 = 0;
const KIND_ROM: u8 = 1;
const KIND_RAM: u8 = 2;

var r: [17]u16 = @splat(0);
var prefix_sl8: u32 = 0;
var prefetch: u8 = 0;
var prefix_b: bool = false;
var rs: u8 = 0;
var rd: u8 = 0;
var pbr_kind: u8 = 0;
var pbr_offset: usize = 0;
var pbr_mask: usize = 0;
var cbr: u16 = 0;
var pbr: u8 = 0;
var rombr: u8 = 0;
var rambr: u8 = 0;
var vcr: u8 = 0x04;
var clock_select: bool = false;
var mult_speed: bool = false;
var scbr: u8 = 0;
var scmr: u8 = 0;
var por: u8 = 0;
var color_data: u8 = 0;

var cache_tag_x: u8 = 0;
var cache_tag_y: u8 = 0;
var cache_data: [8]u8 = @splat(0);
var cache_opaque: u8 = 0;

var last_ram_offset: u16 = 0;
var rom_buffer: u8 = 0;
var flag_v: bool = false;
var flag_s: bool = false;
var flag_c: bool = false;
var flag_z: bool = false;
var running: bool = false;
var irq_pending: bool = false;
var irq_mask: bool = false;
var gpr_write_latch: u8 = 0;

var sfx_ts: u32 = 0;
var rom_read_finish_ts: u32 = 0;
var ram_write_finish_ts: u32 = 0;
var pixcache_write_finish_ts: u32 = 0;
var cycles_per_op: u32 = 2;
var cycles_per_rom_read: u32 = 6;
var cycles_per_ram: u32 = 3;
var cycles_per_8x8mult: u32 = 2;
var cycles_per_16x16mult: u32 = 14;

var map_kind: [0x80]u8 = @splat(0);
var map_offset: [0x80]usize = @splat(0);
var map_mask: [0x80]usize = @splat(0);

var cache_ram: [0x200]u8 = @splat(0);

var last_master_timestamp: u32 = 0;
var run_count_mod: u32 = 0;
var clock_multiplier: u32 = 65536;
var run_until: u32 = 0;

fn prog_read(bank: u8, offset: u32) u8 {
    const index: usize = bank & 0x7F;
    const o: usize = offset & map_mask[index];
    return switch (map_kind[index]) {
        KIND_ROM => cart.rom[map_offset[index] + o],
        KIND_RAM => cart.ram[map_offset[index] + o],
        else => 0xFF,
    };
}

fn recalc_mult_timing() void {
    if (clock_select or mult_speed) {
        cycles_per_16x16mult = 6;
        cycles_per_8x8mult = 0;
    } else {
        cycles_per_16x16mult = 14;
        cycles_per_8x8mult = 2;
    }
}

fn set_cfgr(value: u8) void {
    mult_speed = ((value >> 5) & 1) != 0;
    irq_mask = (value >> 7) != 0;
    main.set_irq(irq_pending and !irq_mask, w65816.IRQ_SOURCE_CART);
    recalc_mult_timing();
}

fn set_clsr(value: u8) void {
    clock_select = (value & 1) != 0;
    if (clock_select) {
        cycles_per_op = 1;
        cycles_per_rom_read = 5;
        cycles_per_ram = 3;
    } else {
        cycles_per_op = 2;
        cycles_per_rom_read = 6;
        cycles_per_ram = 3;
    }
    recalc_mult_timing();
}

fn set_pbr(value: u8) void {
    pbr = value;
    const index: usize = value & 0x7F;
    pbr_kind = map_kind[index];
    pbr_offset = map_offset[index];
    pbr_mask = map_mask[index];
}

fn pbr_read(offset: u32) u8 {
    const o: usize = offset & pbr_mask;
    return switch (pbr_kind) {
        KIND_ROM => cart.rom[pbr_offset + o],
        KIND_RAM => cart.ram[pbr_offset + o],
        else => 0xFF,
    };
}

fn do_rom_read() void {
    sfx_ts = @max(sfx_ts, rom_read_finish_ts);
    rom_buffer = prog_read(rombr, r[14]);
    rom_read_finish_ts = sfx_ts +% cycles_per_rom_read;
}

fn get_rom_buffer() u8 {
    sfx_ts = @max(sfx_ts, rom_read_finish_ts);
    return rom_buffer;
}

fn write_r(w: usize, value: u16) void {
    r[w] = value;
    if (w == 14) {
        do_rom_read();
    }
}

fn read_r(w: usize) u16 {
    return r[if (w == 15) 16 else w];
}

fn write_color_data(value: u8) void {
    var tmp: u8 = (value & 0xF0) +% ((value >> @as(u3, @intCast(por & 0x4))) & 0x0F);
    if ((por & 0x8) != 0) {
        tmp = (color_data & 0xF0) +% (tmp & 0x0F);
    }
    color_data = tmp;
}

fn calc_sz(v: u16) void {
    flag_s = (v >> 15) != 0;
    flag_z = v == 0;
}

fn calc_tno(x: u32, y: u32) u32 {
    const shs: u32 = ((scmr >> 2) & 0x1) | ((scmr >> 4) & 0x2);
    var tno: u32 = 0;
    if (shs == 0x3 or (por & 0x10) != 0) {
        tno = ((y >> 7) << 9) +% ((x >> 7) << 8) +% (((y >> 3) & 0xF) << 4) +% ((x >> 3) & 0xF);
    } else {
        switch (shs) {
            0 => tno = (x >> 3) *% 0x10 +% (y >> 3),
            1 => tno = (x >> 3) *% 0x14 +% (y >> 3),
            else => tno = (x >> 3) *% 0x18 +% (y >> 3),
        }
    }
    return tno & 0x3FF;
}

fn ram_index(base: u32) usize {
    return @as(usize, base) & cart.ram_mask;
}

fn flush_pixel_cache() void {
    if (cache_opaque == 0) {
        return;
    }
    sfx_ts = @max(sfx_ts, pixcache_write_finish_ts);
    pixcache_write_finish_ts = @max(sfx_ts, ram_write_finish_ts);
    const bpp: u32 = scmr & 0x3;
    const x: u32 = cache_tag_x;
    const y: u32 = cache_tag_y;
    const finey: u32 = y & 7;
    const tno = calc_tno(x, y);
    const tra: u32 = (tno << @as(u5, @intCast(tno_shift_tab[bpp]))) +% (@as(u32, scbr) << 10) +% (finey << 1);
    const base: usize = @as(usize, tra) & cart.ram_mask;
    if (cache_opaque != 0xFF) {
        pixcache_write_finish_ts = pixcache_write_finish_ts +% wtt[bpp];
    }
    const mask: u8 = ~cache_opaque;
    cart.ram[base] = cart.ram[base] & mask;
    cart.ram[base + 1] = cart.ram[base + 1] & mask;
    if (bpp >= 1) {
        cart.ram[base + 0x10] = cart.ram[base + 0x10] & mask;
        cart.ram[base + 0x11] = cart.ram[base + 0x11] & mask;
        if (bpp >= 2) {
            cart.ram[base + 0x20] = cart.ram[base + 0x20] & mask;
            cart.ram[base + 0x21] = cart.ram[base + 0x21] & mask;
            cart.ram[base + 0x30] = cart.ram[base + 0x30] & mask;
            cart.ram[base + 0x31] = cart.ram[base + 0x31] & mask;
        }
    }
    for (0..8) |i| {
        const sh: u3 = @intCast(i);
        if ((cache_opaque & 0x01) != 0) {
            const color: u32 = cache_data[i];
            cart.ram[base] = cart.ram[base] | (@as(u8, @intCast((color >> 0) & 1)) << sh);
            cart.ram[base + 1] = cart.ram[base + 1] | (@as(u8, @intCast((color >> 1) & 1)) << sh);
            if (bpp >= 1) {
                cart.ram[base + 0x10] = cart.ram[base + 0x10] | (@as(u8, @intCast((color >> 2) & 1)) << sh);
                cart.ram[base + 0x11] = cart.ram[base + 0x11] | (@as(u8, @intCast((color >> 3) & 1)) << sh);
                if (bpp >= 2) {
                    cart.ram[base + 0x20] = cart.ram[base + 0x20] | (@as(u8, @intCast((color >> 4) & 1)) << sh);
                    cart.ram[base + 0x21] = cart.ram[base + 0x21] | (@as(u8, @intCast((color >> 5) & 1)) << sh);
                    cart.ram[base + 0x30] = cart.ram[base + 0x30] | (@as(u8, @intCast((color >> 6) & 1)) << sh);
                    cart.ram[base + 0x31] = cart.ram[base + 0x31] | (@as(u8, @intCast((color >> 7) & 1)) << sh);
                }
            }
        }
        cache_opaque = cache_opaque >> 1;
    }
    pixcache_write_finish_ts = pixcache_write_finish_ts +% wtt[bpp];
    ram_write_finish_ts = pixcache_write_finish_ts;
}

fn op_plot() void {
    const x: u32 = @as(u8, @truncate(r[1]));
    const y: u32 = @as(u8, @truncate(r[2]));
    if (cache_tag_x != (x & 0xF8) or cache_tag_y != y) {
        flush_pixel_cache();
        cache_tag_x = @intCast(x & 0xF8);
        cache_tag_y = @intCast(y);
    }
    const finex: u32 = x & 7;
    const bpp: u32 = scmr & 0x3;
    var color: u8 = color_data;
    var visible = true;
    const t: u32 = (((x ^ y) & 1) << 1) & por & ~bpp;
    color = color >> @as(u3, @intCast(t << 1));
    if ((por & 0x1) == 0) {
        const limit: u32 = if ((por & 8) != 0) 0xF else 0xFF;
        if ((@as(u32, color) & mask_tab[bpp] & limit) == 0) {
            visible = false;
        }
    }
    cache_data[7 - finex] = color;
    if (visible) {
        cache_opaque = cache_opaque | (@as(u8, 1) << @as(u3, @intCast(7 - finex)));
    }
    if (cache_opaque == 0xFF) {
        flush_pixel_cache();
    }
    write_r(1, r[1] +% 1);
}

fn op_rpix() void {
    flush_pixel_cache();
    const x: u32 = @as(u8, @truncate(r[1]));
    const y: u32 = @as(u8, @truncate(r[2]));
    const finex: u32 = x & 7;
    const finey: u32 = y & 7;
    const tno = calc_tno(x, y);
    const bpp: u32 = scmr & 0x3;
    const tra: u32 = (tno << @as(u5, @intCast(tno_shift_tab[bpp]))) +% (@as(u32, scbr) << 10) +% (finey << 1);
    const base: usize = @as(usize, tra) & cart.ram_mask;
    var color: u32 = 0;
    const shift: u3 = @intCast(7 - finex);
    color = color | (((@as(u32, cart.ram[base]) >> shift) & 1) << 0);
    color = color | (((@as(u32, cart.ram[base + 1]) >> shift) & 1) << 1);
    if (bpp >= 1) {
        color = color | (((@as(u32, cart.ram[base + 0x10]) >> shift) & 1) << 2);
        color = color | (((@as(u32, cart.ram[base + 0x11]) >> shift) & 1) << 3);
        if (bpp >= 2) {
            color = color | (((@as(u32, cart.ram[base + 0x20]) >> shift) & 1) << 4);
            color = color | (((@as(u32, cart.ram[base + 0x21]) >> shift) & 1) << 5);
            color = color | (((@as(u32, cart.ram[base + 0x30]) >> shift) & 1) << 6);
            color = color | (((@as(u32, cart.ram[base + 0x31]) >> shift) & 1) << 7);
        }
    }
    calc_sz(@intCast(color));
    write_r(rd, @intCast(color));
}

fn op_stop() void {
    running = false;
    irq_pending = true;
}

fn op_add(arg: u16, carry: bool) void {
    const a: u32 = read_r(rs);
    const b: u32 = arg;
    const tmp: u32 = a +% b +% @intFromBool(carry);
    flag_v = (((a ^ ~b) & (a ^ tmp)) & 0x8000) != 0;
    flag_c = (tmp >> 16) != 0;
    calc_sz(@truncate(tmp));
    write_r(rd, @truncate(tmp));
}

fn op_sub(arg: u16, borrow: bool, store: bool) void {
    const a: u32 = read_r(rs);
    const b: u32 = arg;
    const tmp: u32 = a -% b -% @intFromBool(borrow);
    flag_v = (((a ^ b) & (a ^ tmp)) & 0x8000) != 0;
    flag_c = ((tmp >> 16) & 1) == 0;
    calc_sz(@truncate(tmp));
    if (store) {
        write_r(rd, @truncate(tmp));
    }
}

fn store_sz(tmp: u16) void {
    calc_sz(tmp);
    write_r(rd, tmp);
}

fn op_lsr() void {
    const v = read_r(rs);
    flag_c = (v & 1) != 0;
    store_sz(v >> 1);
}

fn op_asr() void {
    const v = read_r(rs);
    const signed: i16 = @bitCast(v);
    flag_c = (v & 1) != 0;
    store_sz(@bitCast(signed >> 1));
}

fn op_rol() void {
    const v = read_r(rs);
    const new_c = (v >> 15) != 0;
    const tmp: u16 = (v << 1) | @intFromBool(flag_c);
    flag_c = new_c;
    store_sz(tmp);
}

fn op_ror() void {
    const v = read_r(rs);
    const new_c = (v & 1) != 0;
    const tmp: u16 = (v >> 1) | (@as(u16, @intFromBool(flag_c)) << 15);
    flag_c = new_c;
    store_sz(tmp);
}

fn op_div2() void {
    const v = read_r(rs);
    const signed: i16 = @bitCast(v);
    var tmp: u16 = @bitCast(signed >> 1);
    if (tmp == 0xFFFF) {
        tmp = 0;
    }
    flag_c = (v & 1) != 0;
    store_sz(tmp);
}

fn op_inc(w: usize) void {
    const tmp = r[w] +% 1;
    calc_sz(tmp);
    write_r(w, tmp);
}

fn op_dec(w: usize) void {
    const tmp = r[w] -% 1;
    calc_sz(tmp);
    write_r(w, tmp);
}

fn op_merge() void {
    const tmp: u16 = (r[7] & 0xFF00) +% (r[8] >> 8);
    flag_s = (tmp & 0x8080) != 0;
    flag_v = (tmp & 0xC0C0) != 0;
    flag_c = (tmp & 0xE0E0) != 0;
    flag_z = (tmp & 0xF0F0) != 0;
    write_r(rd, tmp);
}

fn signed16_product() u32 {
    const a: i16 = @bitCast(read_r(rs));
    const b: i16 = @bitCast(r[6]);
    return @bitCast(@as(i32, a) * @as(i32, b));
}

fn op_fmult() void {
    sfx_ts = sfx_ts +% cycles_per_16x16mult;
    const tmp = signed16_product();
    flag_s = (tmp >> 31) != 0;
    flag_z = tmp == 0;
    flag_c = ((tmp >> 15) & 1) != 0;
    write_r(rd, @truncate(tmp >> 16));
}

fn op_lmult() void {
    sfx_ts = sfx_ts +% cycles_per_16x16mult;
    const tmp = signed16_product();
    flag_s = (tmp >> 31) != 0;
    flag_z = tmp == 0;
    flag_c = ((tmp >> 15) & 1) != 0;
    write_r(rd, @truncate(tmp >> 16));
    write_r(4, @truncate(tmp));
}

fn op_mult(arg: u16) void {
    sfx_ts = sfx_ts +% cycles_per_8x8mult;
    const a: i8 = @bitCast(@as(u8, @truncate(read_r(rs))));
    const b: i8 = @bitCast(@as(u8, @truncate(arg)));
    const tmp: i32 = @as(i32, a) * @as(i32, b);
    store_sz(@truncate(@as(u32, @bitCast(tmp))));
}

fn op_umult(arg: u16) void {
    sfx_ts = sfx_ts +% cycles_per_8x8mult;
    const a: u16 = @as(u8, @truncate(read_r(rs)));
    const b: u16 = @as(u8, @truncate(arg));
    store_sz(a *% b);
}

fn read_op_part2() void {
    if ((pbr & 0x7F) < 0x60) {
        sfx_ts = @max(sfx_ts, rom_read_finish_ts);
        sfx_ts = sfx_ts +% cycles_per_rom_read;
    } else {
        sfx_ts = @max(sfx_ts, ram_write_finish_ts);
        sfx_ts = sfx_ts +% 3;
    }
}

fn read_op() u8 {
    const addr: u16 = r[15];
    const ret = prefetch;
    prefetch = pbr_read(addr);
    const cindex: u32 = @bitCast(@as(i32, addr) - @as(i32, cbr));
    if (cindex >= 0x200) {
        read_op_part2();
    }
    r[16] = r[15];
    r[15] = r[15] +% 1;
    sfx_ts = sfx_ts +% cycles_per_op;
    return ret;
}

fn read_op16() u16 {
    var ret: u16 = read_op();
    ret = ret | (@as(u16, read_op()) << 8);
    return ret;
}

fn rel_branch(cond: bool) void {
    const disp: i8 = @bitCast(read_op());
    if (cond) {
        const wide: i16 = disp;
        write_r(15, read_r(15) +% @as(u16, @bitCast(wide)));
    }
}

fn read_ram8(offs: u16) u8 {
    sfx_ts = @max(sfx_ts, ram_write_finish_ts);
    sfx_ts = sfx_ts +% 4;
    return cart.ram[ram_index((@as(u32, rambr) << 16) +% offs)];
}

fn read_ram16(offs: u16) u16 {
    sfx_ts = @max(sfx_ts, ram_write_finish_ts);
    sfx_ts = sfx_ts +% 6;
    var ret: u16 = cart.ram[ram_index((@as(u32, rambr) << 16) +% (offs ^ 0))];
    ret = ret | (@as(u16, cart.ram[ram_index((@as(u32, rambr) << 16) +% (offs ^ 1))]) << 8);
    return ret;
}

fn write_ram8(offs: u16, value: u8) void {
    sfx_ts = @max(sfx_ts, ram_write_finish_ts);
    ram_write_finish_ts = sfx_ts +% 3;
    cart.ram[ram_index((@as(u32, rambr) << 16) +% offs)] = value;
}

fn write_ram16(offs: u16, value: u16) void {
    sfx_ts = @max(sfx_ts, ram_write_finish_ts);
    ram_write_finish_ts = sfx_ts +% 5;
    cart.ram[ram_index((@as(u32, rambr) << 16) +% (offs ^ 0))] = @truncate(value);
    cart.ram[ram_index((@as(u32, rambr) << 16) +% (offs ^ 1))] = @truncate(value >> 8);
}

const Next = enum { reset, skip };

fn execute(opcode: u8) Next {
    const n: usize = opcode & 0xF;
    const p: u32 = prefix_sl8 >> 8;
    switch (opcode) {
        0x00 => {
            op_stop();
            sfx_ts = run_until;
        },
        0x01 => {},
        0x02 => cbr = read_r(15) & 0xFFF0,
        0x03 => op_lsr(),
        0x04 => op_rol(),
        0x05 => {
            rel_branch(true);
            return .skip;
        },
        0x06 => {
            rel_branch(flag_s == flag_v);
            return .skip;
        },
        0x07 => {
            rel_branch(flag_s != flag_v);
            return .skip;
        },
        0x08 => {
            rel_branch(!flag_z);
            return .skip;
        },
        0x09 => {
            rel_branch(flag_z);
            return .skip;
        },
        0x0A => {
            rel_branch(!flag_s);
            return .skip;
        },
        0x0B => {
            rel_branch(flag_s);
            return .skip;
        },
        0x0C => {
            rel_branch(!flag_c);
            return .skip;
        },
        0x0D => {
            rel_branch(flag_c);
            return .skip;
        },
        0x0E => {
            rel_branch(!flag_v);
            return .skip;
        },
        0x0F => {
            rel_branch(flag_v);
            return .skip;
        },
        0x10...0x1F => {
            if (prefix_b) {
                const tmp = read_r(rs);
                write_r(n, tmp);
            } else {
                rd = @intCast(n);
                return .skip;
            }
        },
        0x20...0x2F => {
            rs = @intCast(n);
            rd = @intCast(n);
            prefix_b = true;
            return .skip;
        },
        0x30...0x3B => {
            if (p == 0) {
                write_ram16(r[n], read_r(rs));
            } else if (p == 1) {
                write_ram8(r[n], @truncate(read_r(rs)));
            }
        },
        0x3C => {
            const result = r[12] -% 1;
            calc_sz(result);
            write_r(12, result);
            if (!flag_z) {
                write_r(15, r[13]);
            }
        },
        0x3D => {
            prefix_sl8 = prefix_sl8 | (0x1 << 8);
            return .skip;
        },
        0x3E => {
            prefix_sl8 = prefix_sl8 | (0x2 << 8);
            return .skip;
        },
        0x3F => {
            prefix_sl8 = prefix_sl8 | (0x3 << 8);
            return .skip;
        },
        0x40...0x4B => {
            if (p == 0) {
                const offs = r[n];
                const tmp = read_ram16(offs);
                last_ram_offset = offs;
                write_r(rd, tmp);
            } else if (p == 1) {
                const offs = r[n];
                const tmp = read_ram8(offs);
                last_ram_offset = offs;
                write_r(rd, tmp);
            }
        },
        0x4C => {
            if (p == 0) {
                op_plot();
            } else if (p == 1) {
                op_rpix();
            }
        },
        0x4D => {
            const v = read_r(rs);
            store_sz((v >> 8) | (v << 8));
        },
        0x4E => {
            if (p == 0) {
                write_color_data(@truncate(read_r(rs)));
            } else if (p == 1) {
                por = @as(u8, @truncate(read_r(rs))) & 0x1F;
            }
        },
        0x4F => store_sz(~read_r(rs)),
        0x50...0x5F => switch (p) {
            0 => op_add(read_r(n), false),
            1 => op_add(read_r(n), flag_c),
            2 => op_add(@intCast(n), false),
            else => op_add(@intCast(n), flag_c),
        },
        0x60...0x6F => switch (p) {
            0 => op_sub(read_r(n), false, true),
            1 => op_sub(read_r(n), !flag_c, true),
            2 => op_sub(@intCast(n), false, true),
            else => op_sub(read_r(n), false, false),
        },
        0x70 => op_merge(),
        0x71...0x7F => switch (p) {
            0 => store_sz(read_r(rs) & read_r(n)),
            1 => store_sz(read_r(rs) & ~read_r(n)),
            2 => store_sz(read_r(rs) & @as(u16, @intCast(n))),
            else => store_sz(read_r(rs) & ~@as(u16, @intCast(n))),
        },
        0x80...0x8F => switch (p) {
            0 => op_mult(read_r(n)),
            1 => op_umult(read_r(n)),
            2 => op_mult(@intCast(n)),
            else => op_umult(@intCast(n)),
        },
        0x90 => write_ram16(last_ram_offset, read_r(rs)),
        0x91...0x94 => write_r(11, read_r(15) +% @as(u16, @intCast(n))),
        0x95 => {
            const low: i8 = @bitCast(@as(u8, @truncate(read_r(rs))));
            const wide: i16 = low;
            store_sz(@bitCast(wide));
        },
        0x96 => {
            if (p == 0) {
                op_asr();
            } else if (p == 1) {
                op_div2();
            }
        },
        0x97 => op_ror(),
        0x98...0x9D => {
            if (p == 0) {
                write_r(15, r[n]);
            } else if (p == 1) {
                const target = read_r(rs);
                write_r(15, target);
                set_pbr(@truncate(r[n]));
                cbr = target & 0xFFF0;
            }
        },
        0x9E => {
            const tmp: u16 = @as(u8, @truncate(read_r(rs)));
            flag_s = (tmp >> 7) != 0;
            flag_z = tmp == 0;
            write_r(rd, tmp);
        },
        0x9F => {
            if (p == 0) {
                op_fmult();
            } else if (p == 1) {
                op_lmult();
            }
        },
        0xA0...0xAF => {
            if (p == 0) {
                const imm: i8 = @bitCast(read_op());
                const wide: i16 = imm;
                write_r(n, @bitCast(wide));
            } else if (p == 1) {
                const offs: u16 = @as(u16, read_op()) << 1;
                const tmp = read_ram16(offs);
                last_ram_offset = offs;
                write_r(n, tmp);
            } else if (p == 2) {
                const offs: u16 = @as(u16, read_op()) << 1;
                write_ram16(offs, read_r(n));
            }
        },
        0xB0...0xBF => {
            if (prefix_b) {
                const tmp = read_r(n);
                flag_v = (tmp & 0x80) != 0;
                calc_sz(tmp);
                write_r(rd, tmp);
            } else {
                rs = @intCast(n);
                return .skip;
            }
        },
        0xC0 => {
            const v = read_r(rs);
            const tmp: u16 = v >> 8;
            flag_s = (v >> 15) != 0;
            flag_z = tmp == 0;
            write_r(rd, tmp);
        },
        0xC1...0xCF => switch (p) {
            0 => store_sz(read_r(rs) | read_r(n)),
            1 => store_sz(read_r(rs) ^ read_r(n)),
            2 => store_sz(read_r(rs) | @as(u16, @intCast(n))),
            else => store_sz(read_r(rs) ^ @as(u16, @intCast(n))),
        },
        0xD0...0xDE => op_inc(n),
        0xDF => {
            if (p == 0) {
                write_color_data(get_rom_buffer());
            } else if (p == 2) {
                rambr = @as(u8, @truncate(read_r(rs))) & 0x1;
            } else if (p == 3) {
                rombr = @truncate(read_r(rs));
            }
        },
        0xE0...0xEE => op_dec(n),
        0xEF => {
            const tmp = get_rom_buffer();
            switch (p) {
                0 => write_r(rd, tmp),
                1 => write_r(rd, (read_r(rs) & 0x00FF) +% (@as(u16, tmp) << 8)),
                2 => write_r(rd, (read_r(rs) & 0xFF00) +% tmp),
                else => {
                    const signed: i8 = @bitCast(tmp);
                    const wide: i16 = signed;
                    write_r(rd, @bitCast(wide));
                },
            }
        },
        0xF0...0xFF => {
            if (p == 0) {
                write_r(n, read_op16());
            } else if (p == 1) {
                const offs = read_op16();
                const tmp = read_ram16(offs);
                last_ram_offset = offs;
                write_r(n, tmp);
            } else if (p == 2) {
                const offs = read_op16();
                write_ram16(offs, read_r(n));
            }
        },
    }
    return .reset;
}

fn update(timestamp: u32) void {
    if (!running) {
        sfx_ts = timestamp;
    }
    if ((scmr & 0x18) != 0x18) {
        sfx_ts = timestamp;
    }
    run_until = timestamp;
    for (0..0x7FFFFFFF) |_| {
        if (sfx_ts >= timestamp) {
            break;
        }
        const opcode = read_op();
        if (execute(opcode) == .reset) {
            rs = 0;
            rd = 0;
            prefix_sl8 = 0;
            prefix_b = false;
        }
    }
}

fn event_handler(master_timestamp: u32) u32 {
    const total: u32 = (master_timestamp -% last_master_timestamp) *% clock_multiplier +% run_count_mod;
    const tmp: i32 = @bitCast(total);
    last_master_timestamp = master_timestamp;
    run_count_mod = total & 0xFFFF;
    run_until = run_until +% @as(u32, @bitCast(tmp >> 16));
    update(run_until);
    return master_timestamp +% 192;
}

fn sub_clamped(value: u32, delta: u32) u32 {
    const moved: i64 = @as(i64, value) - @as(i64, delta);
    return if (moved < 0) 0 else @intCast(moved);
}

fn adjust_ts(delta: i32) void {
    last_master_timestamp = last_master_timestamp +% @as(u32, @bitCast(delta));
    pixcache_write_finish_ts = sub_clamped(pixcache_write_finish_ts, run_until);
    rom_read_finish_ts = sub_clamped(rom_read_finish_ts, run_until);
    ram_write_finish_ts = sub_clamped(ram_write_finish_ts, run_until);
    sfx_ts = sfx_ts -% run_until;
    run_until = 0;
}

fn reset(powering_up: bool) void {
    _ = powering_up;
    running = false;
    r = @splat(0);
    prefetch = 0;
    prefix_sl8 = 0;
    prefix_b = false;
    rs = 0;
    rd = 0;
    set_pbr(0x00);
    cbr = 0;
    rombr = 0;
    rambr = 0;
    set_clsr(0x00);
    set_cfgr(0x00);
    scbr = 0;
    scmr = 0;
    por = 0;
    color_data = 0;
    cache_tag_x = 0;
    cache_tag_y = 0;
    cache_data = @splat(0);
    cache_opaque = 0;
    cache_ram = @splat(0);
    rom_buffer = 0;
    last_ram_offset = 0;
    flag_v = false;
    flag_s = false;
    flag_c = false;
    flag_z = false;
    running = false;
    irq_pending = false;
    main.set_irq(false, w65816.IRQ_SOURCE_CART);
    gpr_write_latch = 0;
    last_master_timestamp = main.timestamp;
    run_count_mod = 0;
    run_until = 0;
    sfx_ts = 0;
    rom_read_finish_ts = 0;
    ram_write_finish_ts = 0;
    pixcache_write_finish_ts = 0;
}

fn rom_lorom(address: u32, offset: usize) u8 {
    return cart.rom[offset + ((address & 0x7FFF) | ((address >> 1) & 0x3F8000))];
}

fn read_lorom_slow(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    return rom_lorom(address, 0);
}

fn read_lorom_var(address: u32) u8 {
    main.timestamp = main.timestamp +% main.mem_select_cycles;
    return rom_lorom(address, 0x200000);
}

fn read_hirom_slow(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    return cart.rom[address & 0x3FFFFF];
}

fn read_hirom_var(address: u32) u8 {
    main.timestamp = main.timestamp +% main.mem_select_cycles;
    return cart.rom[0x200000 + (address & 0x3FFFFF)];
}

fn read_ram8k(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    return cart.ram[(address & 0x1FFF) & cart.ram_mask];
}

fn write_ram8k(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    cart.ram[(address & 0x1FFF) & cart.ram_mask] = value;
}

fn read_ram(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    return cart.ram[(address & 0x1FFFF) & cart.ram_mask];
}

fn write_ram(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_SLOW;
    cart.ram[(address & 0x1FFFF) & cart.ram_mask] = value;
}

fn read_gpr(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    const index: usize = (address >> 1) & 0xF;
    const word = r[index];
    if ((address & 1) != 0) {
        return @truncate(word >> 8);
    }
    return @truncate(word);
}

fn write_gpr(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    if ((address & 0x1) != 0) {
        const index: usize = (address >> 1) & 0xF;
        r[index] = (@as(u16, value) << 8) +% gpr_write_latch;
        if (index == 0xF) {
            prefetch = 0x01;
            running = true;
            prefix_sl8 = 0;
            prefix_b = false;
            rs = 0;
            rd = 0;
        }
    } else {
        gpr_write_latch = value;
    }
}

fn read_io(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    switch (address & 0xF) {
        0x0 => return (@as(u8, @intFromBool(flag_z)) << 1) | (@as(u8, @intFromBool(flag_c)) << 2) | (@as(u8, @intFromBool(flag_s)) << 3) | (@as(u8, @intFromBool(flag_v)) << 4) | (@as(u8, @intFromBool(running)) << 5),
        0x1 => {
            const ret: u8 = @as(u8, @truncate((prefix_sl8 >> 8) & 0x3)) | (@as(u8, @intFromBool(prefix_b)) << 4) | (@as(u8, @intFromBool(irq_pending)) << 7);
            irq_pending = false;
            main.set_irq(false, w65816.IRQ_SOURCE_CART);
            return ret;
        },
        0x4 => return pbr,
        0x6 => return rombr,
        0xB => return vcr,
        0xC => return rambr,
        0xE => return @truncate(cbr),
        0xF => return @truncate(cbr >> 8),
        else => return 0,
    }
}

fn write_io(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    switch (address & 0xF) {
        0x0 => {
            flag_z = (value & 0x02) != 0;
            flag_c = (value & 0x04) != 0;
            flag_s = (value & 0x08) != 0;
            flag_v = (value & 0x10) != 0;
            running = (value & 0x20) != 0;
            if (!running) {
                cbr = 0;
            }
        },
        0x4 => set_pbr(value),
        0x7 => set_cfgr(value),
        0x8 => scbr = value & 0x3F,
        0x9 => set_clsr(value),
        0xA => scmr = value,
        else => {},
    }
}

fn read_cache(address: u32) u8 {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    return cache_ram[address & 0x1FF];
}

fn write_cache(address: u32, value: u8) void {
    main.timestamp = main.timestamp +% bus.MEMCYC_FAST;
    cache_ram[address & 0x1FF] = value;
}

pub fn init() void {
    clock_multiplier = 65536;
    last_master_timestamp = 0;
    run_until = 0;
    run_count_mod = 0;
    sfx_ts = 0;
    rom_read_finish_ts = 0;
    ram_write_finish_ts = 0;
    pixcache_write_finish_ts = 0;
    vcr = 0x04;
    for (0..256) |bank| {
        const base: u32 = @intCast(bank << 16);
        if ((bank & 0x40) == 0) {
            bus.set_a_handlers(base | 0x3000, base | 0x301F, &read_gpr, &write_gpr);
            for (0..16) |i| {
                bus.set_a_handler(base | (0x3030 + @as(u32, @intCast(i))), &read_io, &write_io);
            }
            bus.set_a_handlers(base | 0x3100, base | 0x32FF, &read_cache, &write_cache);
            bus.set_a_handlers(base | 0x3300, base | 0x34FF, &read_cache, &write_cache);
            bus.set_a_handlers(base | 0x6000, base | 0x7FFF, &read_ram8k, &write_ram8k);
        }
        if (bank < 0x40) {
            bus.set_a_handlers(base | 0x8000, base | 0xFFFF, &read_lorom_slow, &bus.ob_write_slow);
        } else if (bank < 0x60) {
            bus.set_a_handlers(base, base | 0xFFFF, &read_hirom_slow, &bus.ob_write_slow);
        } else if (bank < 0x70) {
        } else if (bank == 0x70 or bank == 0x71) {
            bus.set_a_handlers(base, base | 0xFFFF, &read_ram, &write_ram);
        } else if (bank >= 0x80 and bank < 0xC0) {
            bus.set_a_handlers(base | 0x8000, base | 0xFFFF, &read_lorom_var, &bus.ob_write_var);
        } else if (bank >= 0xC0) {
            bus.set_a_handlers(base, base | 0xFFFF, &read_hirom_var, &bus.ob_write_var);
        }
    }
    for (0..0x80) |bank| {
        var kind: u8 = KIND_DUMMY;
        var offset: usize = 0;
        var mask: usize = 0;
        if (bank < 0x40) {
            kind = KIND_ROM;
            offset = bank << 15;
            mask = 0x7FFF;
        } else if (bank < 0x60) {
            kind = KIND_ROM;
            offset = ((bank - 0x40) & 0x1F) << 16;
            mask = 0xFFFF;
        } else if (cart.ram_size != 0) {
            kind = KIND_RAM;
            offset = (bank << 16) & cart.ram_mask;
            mask = 0xFFFF & cart.ram_mask;
        }
        map_kind[bank] = kind;
        map_offset[bank] = offset;
        map_mask[bank] = mask;
    }
    cart.chip_reset = &reset;
    cart.chip_event = &event_handler;
    cart.chip_adjust_ts = &adjust_ts;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &r,
        &prefix_sl8,
        &prefetch,
        &prefix_b,
        &rs,
        &rd,
        &pbr_kind,
        &pbr_offset,
        &pbr_mask,
        &cbr,
        &pbr,
        &rombr,
        &rambr,
        &vcr,
        &clock_select,
        &mult_speed,
        &scbr,
        &scmr,
        &por,
        &color_data,
        &cache_tag_x,
        &cache_tag_y,
        &cache_data,
        &cache_opaque,
        &last_ram_offset,
        &rom_buffer,
        &flag_v,
        &flag_s,
        &flag_c,
        &flag_z,
        &running,
        &irq_pending,
        &irq_mask,
        &gpr_write_latch,
        &sfx_ts,
        &rom_read_finish_ts,
        &ram_write_finish_ts,
        &pixcache_write_finish_ts,
        &cycles_per_op,
        &cycles_per_rom_read,
        &cycles_per_ram,
        &cycles_per_8x8mult,
        &cycles_per_16x16mult,
        &map_kind,
        &map_offset,
        &map_mask,
        &cache_ram,
        &last_master_timestamp,
        &run_count_mod,
        &clock_multiplier,
        &run_until,
    });
}
