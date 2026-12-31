const ppu = @import("ppu.zig");

const OFFSET_SUB: usize = 560;
const STRIDE_LO: usize = 280;
const STRIDE_HI: usize = 560;
const PITCH: usize = 512;
const ROWS: usize = 480;

const SpriteEntry = struct {
    x: i32 = 0,
    y_offset: u8 = 0,
    tilebase: u8 = 0,
    paloffs: u8 = 0,
    prio: u8 = 0,
    w: u8 = 0,
    h: u8 = 0,
    hfxor: u8 = 0,
    n: bool = false,
};

const TileEntry = struct {
    tda: u32 = 0,
    tdb: u32 = 0,
    x: i32 = 0,
    prio_or: u32 = 0,
};

const wh_tab: [8][2][2]u8 = .{
    .{ .{ 8, 8 }, .{ 16, 16 } },
    .{ .{ 8, 8 }, .{ 32, 32 } },
    .{ .{ 8, 8 }, .{ 64, 64 } },
    .{ .{ 16, 16 }, .{ 32, 32 } },
    .{ .{ 16, 16 }, .{ 64, 64 } },
    .{ .{ 32, 32 }, .{ 64, 64 } },
    .{ .{ 16, 32 }, .{ 32, 64 } },
    .{ .{ 16, 32 }, .{ 32, 32 } },
};

const tile_tab: [16]u32 = .{
    0x0000, 0x0001, 0x0010, 0x0011, 0x0100, 0x0101, 0x0110, 0x0111,
    0x1000, 0x1001, 0x1010, 0x1011, 0x1100, 0x1101, 0x1110, 0x1111,
};

var linebuf: [1120]u32 = @splat(0);
var output_lut: [384]u32 = @splat(0);
var objbuf: [272]u32 = @splat(0);
var window_pieces: [5]u32 = @splat(0);
var sprite_list: [32]SpriteEntry = @splat(.{});
var tile_list: [34]TileEntry = @splat(.{});
var sprite_tile_count: u32 = 0;

pub var frame: [PITCH * ROWS]u32 = @splat(0);
pub var line_widths: [ROWS]u16 = @splat(0);
pub var line_target: u32 = 0;
pub var interlace_on: bool = false;
pub var interlace_field: bool = false;
pub var display_y: u32 = 8;
pub var display_h: u32 = 224;
pub var video: [PITCH * ROWS]u32 = @splat(0);
pub var video_width: u32 = 256;
pub var video_height: u32 = 224;

fn shl(value: u32, amount: u32) u32 {
    return value << @as(u5, @intCast(amount));
}

fn layer_bit(n: usize) u8 {
    return @as(u8, 1) << @as(u3, @intCast(n));
}

fn sign9(value: i32) i32 {
    const shifted: u32 = @as(u32, @bitCast(value)) << 23;
    const signed: i32 = @bitCast(shifted);
    return signed >> 23;
}

fn fetch_sprite_data(line_y: u32) void {
    var sprite_index: u32 = 0;
    var sprite_count: u32 = 0;
    if ((ppu.inidisp & 0x80) != 0) {
        sprite_tile_count = 0;
        return;
    }
    if ((ppu.oam_address_high & 0x80) != 0) {
        if ((ppu.oam_address & 0x3) == 0x3) {
            sprite_index = ((ppu.oam_address >> 2) +% line_y) & 0x7F;
        } else {
            sprite_index = (ppu.oam_address >> 2) & 0x7F;
        }
    }
    const wh = wh_tab[(ppu.obsel >> 5) & 0x7];
    for (0..128) |_| {
        const oa: usize = sprite_index << 2;
        const hob: u8 = ppu.oam_high[sprite_index >> 2] >> @as(u3, @intCast((sprite_index & 0x3) << 1));
        const size_index: usize = (hob >> 1) & 1;
        const x: i32 = sign9(@as(i32, ppu.oam[oa]) | (@as(i32, hob & 1) << 8));
        var y_offset: u8 = @truncate(line_y -% ppu.oam[oa + 1]);
        const w: u8 = wh[size_index][0];
        const h: u8 = wh[size_index][1];
        sprite_index = (sprite_index + 1) & 0x7F;
        if (y_offset >= h) {
            continue;
        }
        if (@as(i32, w) <= sign9(-x)) {
            continue;
        }
        if (sprite_count == 32) {
            ppu.status[0] = ppu.status[0] | 0x40;
            break;
        }
        const attr = ppu.oam[oa + 3];
        if ((attr & 0x80) != 0) {
            y_offset = y_offset ^ ((h -% 1) & ~w);
        }
        sprite_list[sprite_count] = .{
            .x = x,
            .y_offset = y_offset,
            .tilebase = ppu.oam[oa + 2],
            .paloffs = 0x80 + ((attr & 0xE) << 3),
            .prio = (attr >> 4) & 0x3,
            .w = w,
            .h = h,
            .hfxor = if ((attr & 0x40) != 0) w - 1 else 0,
            .n = (attr & 0x01) != 0,
        };
        sprite_count = sprite_count + 1;
    }

    var chrbase: [2]usize = .{ 0, 0 };
    for (0..2) |i| {
        var offs: u32 = (@as(u32, ppu.obsel) & 0x7) << 13;
        if (i != 0) {
            offs = offs + (((@as(u32, ppu.obsel) & 0x18) + 0x8) << 9);
        }
        chrbase[i] = offs & 0x7000;
    }

    sprite_tile_count = 0;
    for (0..sprite_count) |k| {
        const l = &sprite_list[sprite_count - 1 - k];
        if (l.x == -256) {
            var ht: u32 = 0;
            for (0..8) |_| {
                if (ht >= l.w) {
                    break;
                }
                if (sprite_tile_count == 34) {
                    ppu.status[0] = ppu.status[0] | 0x80;
                    return;
                }
                tile_list[sprite_tile_count].tda = 0;
                tile_list[sprite_tile_count].tdb = 0;
                sprite_tile_count = sprite_tile_count + 1;
                ht = ht + 8;
            }
        } else {
            var ht: u32 = 0;
            for (0..8) |_| {
                if (ht >= l.w) {
                    break;
                }
                const xo: i32 = l.x + @as(i32, @intCast(ht));
                ht = ht + 8;
                if (xo <= -8 or xo >= 256) {
                    continue;
                }
                if (sprite_tile_count == 34) {
                    ppu.status[0] = ppu.status[0] | 0x80;
                    return;
                }
                const t = &tile_list[sprite_tile_count];
                sprite_tile_count = sprite_tile_count + 1;
                t.x = xo;
                t.prio_or = ((@as(u32, l.prio) + 1) * 0x3030) | ((@as(u32, l.paloffs) & 0x40) >> 6) | 2;
                const rof: u32 = ((ht - 8) ^ l.hfxor) >> 3;
                var wt: u32 = ((@as(u32, l.tilebase) & 0xF0) + (@as(u32, l.y_offset) << 1)) & 0xF0;
                wt = wt | ((@as(u32, l.tilebase) + rof) & 0x0F);
                const chr: usize = chrbase[@intFromBool(l.n)] + (wt << 4) + (l.y_offset & 0x7);
                const bpa: u32 = ppu.vram[chr];
                const bpb: u32 = ppu.vram[chr + 8];
                const hm: u32 = (tile_tab[bpa & 0xF] << 0) +% (tile_tab[(bpa >> 4) & 0xF] << 16) +% (tile_tab[(bpa >> 8) & 0xF] << 1) +% (tile_tab[(bpa >> 12) & 0xF] << 17) +%
                    (tile_tab[bpb & 0xF] << 2) +% (tile_tab[(bpb >> 4) & 0xF] << 18) +% (tile_tab[(bpb >> 8) & 0xF] << 3) +% (tile_tab[(bpb >> 12) & 0xF] << 19);
                var paloffs: u32 = l.paloffs;
                paloffs = paloffs | (paloffs << 8);
                var tda: u32 = paloffs | (paloffs << 16);
                var tdb: u32 = tda;
                if (l.hfxor == 0) {
                    tda = tda | (((hm >> 28) & 0xF) << 0);
                    tda = tda | (((hm >> 24) & 0xF) << 8);
                    tda = tda | (((hm >> 20) & 0xF) << 16);
                    tda = tda | (((hm >> 16) & 0xF) << 24);
                    tdb = tdb | (((hm >> 12) & 0xF) << 0);
                    tdb = tdb | (((hm >> 8) & 0xF) << 8);
                    tdb = tdb | (((hm >> 4) & 0xF) << 16);
                    tdb = tdb | (((hm >> 0) & 0xF) << 24);
                } else {
                    tda = tda | (((hm >> 0) & 0xF) << 0);
                    tda = tda | (((hm >> 4) & 0xF) << 8);
                    tda = tda | (((hm >> 8) & 0xF) << 16);
                    tda = tda | (((hm >> 12) & 0xF) << 24);
                    tdb = tdb | (((hm >> 16) & 0xF) << 0);
                    tdb = tdb | (((hm >> 20) & 0xF) << 8);
                    tdb = tdb | (((hm >> 24) & 0xF) << 16);
                    tdb = tdb | (((hm >> 28) & 0xF) << 24);
                }
                t.tda = tda;
                t.tdb = tdb;
            }
        }
    }
}

fn draw_sprites() void {
    var prio_or_mask: u32 = 0xFFFF;
    @memset(objbuf[8..264], 0);
    if ((ppu.cgadsub & 0x10) == 0) {
        prio_or_mask = prio_or_mask & ~@as(u32, 0x0001);
    }
    if ((ppu.ss_enable & 0x10) == 0) {
        prio_or_mask = prio_or_mask & ~@as(u32, 0xF000);
    }
    if ((ppu.ms_enable & 0x10) == 0) {
        prio_or_mask = prio_or_mask & ~@as(u32, 0x00F0);
    }
    for (0..sprite_tile_count) |i| {
        const t = &tile_list[i];
        var tda = t.tda;
        var tdb = t.tdb;
        const prio_or = t.prio_or & prio_or_mask;
        for (0..4) |x| {
            if ((tda & 0xF) != 0) {
                const index: usize = @intCast(8 + t.x + @as(i32, @intCast(x)));
                objbuf[index] = (@as(u32, ppu.cgram[tda & 0xFF]) << 16) | prio_or;
            }
            if ((tdb & 0xF) != 0) {
                const index: usize = @intCast(8 + t.x + 4 + @as(i32, @intCast(x)));
                objbuf[index] = (@as(u32, ppu.cgram[tdb & 0xFF]) << 16) | prio_or;
            }
            tda = tda >> 8;
            tdb = tdb >> 8;
        }
    }
    sprite_tile_count = 0;
}

fn get_opt_strip(n: usize, size16: bool, mode4: bool) void {
    var vofs: u32 = ppu.bg_vofs[n];
    var hofs: u32 = ppu.bg_hofs[n];
    const sc: u32 = ppu.bg_sc[n];
    const tm_w_mask: u32 = (sc & 0x1) << 10;
    var tm_h_shift: u32 = 24;
    if ((sc & 0x2) != 0) {
        tm_h_shift = if ((sc & 0x1) != 0) 3 else 2;
    }
    const tmbase: u32 = (sc & 0xFC) << 8;
    var tile_num_offs = false;
    if (size16) {
        tile_num_offs = (hofs & 0x8) != 0;
        hofs = hofs >> 1;
        vofs = vofs >> 1;
    }
    var tmoffs: u32 = (hofs >> 3) & 0x1F;
    tmoffs = tmoffs +% ((hofs << 2) & tm_w_mask);
    tmoffs = tmoffs +% (((vofs << 2) & 0x3E0) | shl(vofs & 0x100, tm_h_shift));
    var vofs_next: u32 = @as(u32, ppu.bg_vofs[n]) + 8;
    if (size16) {
        vofs_next = vofs_next >> 1;
    }
    var tmoffs_next: u32 = (hofs >> 3) & 0x1F;
    tmoffs_next = tmoffs_next +% ((hofs << 2) & tm_w_mask);
    tmoffs_next = tmoffs_next +% (((vofs_next << 2) & 0x3E0) | shl(vofs_next & 0x100, tm_h_shift));
    const tmxor = tmoffs ^ tmoffs_next;
    for (0..33) |i| {
        var tmp: u32 = ppu.vram[(tmbase +% tmoffs) & 0x7FFF];
        if (mode4) {
            tmp = shl(tmp, (tmp & 0x8000) >> 11);
        } else {
            tmp = tmp | (@as(u32, ppu.vram[(tmbase +% (tmoffs ^ tmxor)) & 0x7FFF]) << 16);
        }
        linebuf[OFFSET_SUB + i] = tmp;
        if (!size16 or tile_num_offs) {
            tmoffs = tmoffs +% 1;
            if ((tmoffs & 0x1F) == 0) {
                tmoffs = tmoffs -% 0x20;
                tmoffs = tmoffs ^ tm_w_mask;
            }
        }
        if (size16) {
            tile_num_offs = !tile_num_offs;
        }
    }
}

fn dir_col_cvt(inpix: u32, palbase: u32) u32 {
    var ret: u32 = (inpix & 0x07) << 2;
    ret = ret | ((inpix & 0x38) << 4);
    ret = ret | ((inpix & 0xC0) << 7);
    ret = ret | ((palbase & 0x8) << 9);
    ret = ret | ((palbase & 0x4) << 4);
    ret = ret | ((palbase & 0x1) << 1);
    return ret;
}

fn tile_row_offset(hofs_in: u32, vofs_in: u32, size16: bool, hires: bool, tm_w_mask: u32, tm_h_shift: u32) [4]u32 {
    var hofs = hofs_in;
    var vofs = vofs_in;
    var tile_num_offs: u32 = 0;
    if (hires or size16) {
        tile_num_offs = tile_num_offs | ((hofs & 0x8) >> 3);
        hofs = hofs >> 1;
    }
    if (size16) {
        tile_num_offs = tile_num_offs | ((vofs & 0x8) << 1);
        vofs = vofs >> 1;
    }
    var tmoffs: u32 = (hofs >> 3) & 0x1F;
    tmoffs = tmoffs +% ((hofs << 2) & tm_w_mask);
    tmoffs = tmoffs +% (((vofs << 2) & 0x3E0) | shl(vofs & 0x100, tm_h_shift));
    return .{ tmoffs, tile_num_offs, vofs, hofs };
}

fn draw_bg(n: usize, y: u32, prio_or: u32, size16: bool, bpp: u32, palbase_n: bool, opt: bool, hires: bool, dircolor: bool) void {
    const mosaic_on = (ppu.mosaic & layer_bit(n)) != 0;
    var vofs: u32 = y -% (if (mosaic_on) @as(u32, ppu.mosaic_y_offset) else 0);
    var hofs: u32 = ppu.bg_hofs[n];
    const sc: u32 = ppu.bg_sc[n];
    const tm_w_mask: u32 = (sc & 0x1) << 10;
    var tm_h_shift: u32 = 24;
    if ((sc & 0x2) != 0) {
        tm_h_shift = if ((sc & 0x1) != 0) 3 else 2;
    }
    if (hires and (ppu.screen_mode & 0x01) != 0) {
        vofs = vofs << 1;
        if (!mosaic_on) {
            vofs = vofs +% (ppu.status[1] >> 7);
        }
    }
    vofs = vofs +% ppu.bg_vofs[n];
    var tile_y_offs: u32 = vofs & 0x7;
    if (hires) {
        hofs = hofs << 1;
    }
    const stride: usize = if (hires) STRIDE_HI else STRIDE_LO;
    var target: usize = n * stride + 8 - (hofs & 0x7);
    const chrbase: u32 = ((@as(u32, ppu.bg_nba[n >> 1]) >> @as(u5, @intCast((n & 1) * 4))) & 0xF) << 12;
    const tmbase: u32 = (sc & 0xFC) << 8;
    var first = tile_row_offset(hofs, vofs, size16, hires, tm_w_mask, tm_h_shift);
    var tmoffs = first[0];
    var tile_num_offs = first[1];
    const count: usize = if (hires) 65 else 33;
    for (0..count) |i| {
        const nte: u32 = ppu.vram[(tmbase +% tmoffs) & 0x7FFF];
        const v_flip_xor: u32 = if ((nte & 0x8000) != 0) 7 else 0;
        const h_flip = (nte & 0x4000) != 0;
        const eff_prio_or: u32 = (if ((nte & 0x2000) != 0) (prio_or >> 16) else prio_or) & 0xFFFF;
        const pal_base: u32 = (nte & 0x1C00) >> 10;
        var tno_flipped: u32 = 0;
        if (size16 or hires) {
            tno_flipped = tile_num_offs ^ @intFromBool(h_flip);
        }
        if (size16) {
            tno_flipped = tno_flipped ^ ((v_flip_xor << 2) & 0x10);
        }
        const tile_num: u32 = (nte +% tno_flipped) & 0x3FF;
        const vchr: usize = (chrbase +% (tile_y_offs ^ v_flip_xor) +% (tile_num *% (bpp / 2) *% 8)) & 0x7FFF;
        var cgr: usize = 0;
        if (bpp != 8) {
            cgr = (pal_base << @as(u5, @intCast(bpp))) + (if (palbase_n) (n << 5) else 0);
        }
        if (bpp == 2) {
            var tmp: [4]u32 = undefined;
            tmp[0] = @as(u32, ppu.cgram[cgr]) << 16;
            tmp[1] = (@as(u32, ppu.cgram[cgr + 1]) << 16) | eff_prio_or;
            tmp[2] = (@as(u32, ppu.cgram[cgr + 2]) << 16) | eff_prio_or;
            tmp[3] = (@as(u32, ppu.cgram[cgr + 3]) << 16) | eff_prio_or;
            const bp: u32 = ppu.vram[vchr];
            const hm: u32 = (tile_tab[bp & 0xF] << 0) +% (tile_tab[(bp >> 4) & 0xF] << 16) +% (tile_tab[(bp >> 8) & 0xF] << 1) +% (tile_tab[(bp >> 12) & 0xF] << 17);
            for (0..8) |j| {
                const shift: u5 = @intCast(if (h_flip) j * 4 else (7 - j) * 4);
                linebuf[target + j] = tmp[(hm >> shift) & 0x3];
            }
        } else if (bpp == 4) {
            const bpa: u32 = ppu.vram[vchr];
            const bpb: u32 = ppu.vram[vchr + 8];
            const hm: u32 = (tile_tab[bpa & 0xF] << 0) +% (tile_tab[(bpa >> 4) & 0xF] << 16) +% (tile_tab[(bpa >> 8) & 0xF] << 1) +% (tile_tab[(bpa >> 12) & 0xF] << 17) +%
                (tile_tab[bpb & 0xF] << 2) +% (tile_tab[(bpb >> 4) & 0xF] << 18) +% (tile_tab[(bpb >> 8) & 0xF] << 3) +% (tile_tab[(bpb >> 12) & 0xF] << 19);
            for (0..8) |j| {
                const pix: usize = (hm >> @as(u5, @intCast(j * 4))) & 0xF;
                const position: usize = if (h_flip) target + j else target + 7 - j;
                linebuf[position] = (@as(u32, ppu.cgram[cgr + pix]) << 16) | (if (pix != 0) eff_prio_or else 0);
            }
        } else {
            var bp: u64 = @as(u64, ppu.vram[vchr]) | (@as(u64, ppu.vram[vchr + 8]) << 16) | (@as(u64, ppu.vram[vchr + 16]) << 32) | (@as(u64, ppu.vram[vchr + 24]) << 48);
            for (0..8) |j| {
                const bp2: u64 = bp & 0x0101010101010101;
                const pix: u32 = @as(u8, @truncate(bp2 | (bp2 >> 7) | (bp2 >> 14) | (bp2 >> 21) | (bp2 >> 28) | (bp2 >> 35) | (bp2 >> 42) | (bp2 >> 49)));
                const position: usize = if (h_flip) target + j else target + 7 - j;
                const color: u32 = if (dircolor) dir_col_cvt(pix, pal_base) else ppu.cgram[pix];
                linebuf[position] = (color << 16) | (if (pix != 0) eff_prio_or else 0);
                bp = bp >> 1;
            }
        }
        if (!(size16 or hires) or (tile_num_offs & 1) != 0) {
            tmoffs = tmoffs +% 1;
            if ((tmoffs & 0x1F) == 0) {
                tmoffs = tmoffs -% 0x20;
                tmoffs = tmoffs ^ tm_w_mask;
            }
        }
        if (size16 or hires) {
            tile_num_offs = tile_num_offs ^ 1;
        }
        if (opt) {
            const hvo: u32 = linebuf[OFFSET_SUB + i];
            var h2: u32 = ppu.bg_hofs[n];
            if ((hvo & shl(0x2000, @intCast(n))) != 0) {
                h2 = hvo & 0xFFFF;
            }
            if (hires) {
                h2 = h2 << 1;
            }
            h2 = h2 +% @as(u32, @intCast((i + 1) << 3));
            var v2: u32 = ppu.bg_vofs[n];
            if ((hvo & shl(0x20000000, @intCast(n))) != 0) {
                v2 = (hvo >> 16) & 0xFFFF;
            }
            v2 = v2 +% (y -% (if ((ppu.mosaic & layer_bit(n)) != 0) @as(u32, ppu.mosaic_y_offset) else 0));
            tile_y_offs = v2 & 0x7;
            first = tile_row_offset(h2, v2, size16, hires, tm_w_mask, tm_h_shift);
            tmoffs = first[0];
            tile_num_offs = first[1];
        }
        target = target + 8;
    }
}

fn funny(value: i32) i32 {
    var ret: u32 = @as(u32, @bitCast(value)) & 0x3FF;
    if ((@as(u32, @bitCast(value)) & 0x2000) != 0) {
        ret = ret | 0xFC00;
    }
    const narrowed: u16 = @truncate(ret);
    const signed: i16 = @bitCast(narrowed);
    return signed;
}

fn m7_mul(matval: i32, ov: i32) i32 {
    const narrowed: u16 = @truncate(@as(u32, @bitCast(ov)));
    const signed: i16 = @bitCast(narrowed);
    return (matval *% @as(i32, signed)) & ~@as(i32, 0x3F);
}

fn draw_mode7(line_y_in: u32, prio_or: u32, prio_or_bg1: u32, extbg: bool, dircolor: bool) void {
    const h_flip = (ppu.m7_sel & 0x01) != 0;
    const v_flip = (ppu.m7_sel & 0x02) != 0;
    const size = (ppu.m7_sel & 0x80) != 0;
    const empty_fill = (ppu.m7_sel & 0x40) != 0;
    var line_y: u32 = line_y_in -% (if ((ppu.mosaic & 0x1) != 0) @as(u32, ppu.mosaic_y_offset) else 0);
    if (v_flip) {
        line_y = line_y ^ 0xFF;
    }
    const hoca: i32 = funny(@as(i32, ppu.m7_hofs) - @as(i32, ppu.m7_center[0]));
    const voca: i32 = funny(@as(i32, ppu.m7_vofs) - @as(i32, ppu.m7_center[1]));
    const ly: i32 = @bitCast(line_y);
    const m0: i32 = ppu.m7_matrix[0];
    const m1: i32 = ppu.m7_matrix[1];
    const m2: i32 = ppu.m7_matrix[2];
    const m3: i32 = ppu.m7_matrix[3];
    const c0: i32 = ppu.m7_center[0];
    const c1: i32 = ppu.m7_center[1];
    const xs: i32 = m7_mul(m0, hoca) +% m7_mul(m1, ly) +% m7_mul(m1, voca) +% (c0 *% 256);
    const ys: i32 = m7_mul(m2, hoca) +% m7_mul(m3, ly) +% m7_mul(m3, voca) +% (c1 *% 256);
    var x: u32 = @bitCast(xs);
    var y: u32 = @bitCast(ys);
    var xinc: u32 = @bitCast(m0);
    var yinc: u32 = @bitCast(m2);
    if (h_flip) {
        x = x +% (255 *% xinc);
        y = y +% (255 *% yinc);
        xinc = 0 -% xinc;
        yinc = 0 -% yinc;
    }
    for (0..256) |i| {
        const xi: u32 = x >> 8;
        const yi: u32 = y >> 8;
        const tilenum: u32 = ppu.vram[(((yi & 0x3FF) >> 3) << 7) | ((xi & 0x3FF) >> 3)] & 0xFF;
        var tiledata: u32 = ppu.vram[(tilenum << 6) + ((yi & 0x7) << 3) + (xi & 0x7)] >> 8;
        if (size and ((xi | yi) & ~@as(u32, 0x3FF)) != 0) {
            tiledata = 0;
            if (empty_fill) {
                tiledata = ppu.vram[((yi & 0x7) << 3) + (xi & 0x7)] >> 8;
            }
        }
        const pix = tiledata;
        const color0: u32 = if (dircolor) dir_col_cvt(pix, 0) else ppu.cgram[pix];
        linebuf[8 + i] = (color0 << 16) | (if (pix != 0) prio_or & 0xFFFF else 0);
        if (extbg) {
            const low = pix & 0x7F;
            const color1: u32 = if (dircolor) dir_col_cvt(low, 0) else ppu.cgram[low];
            const sh: u5 = @intCast((pix & 0x80) >> 3);
            linebuf[STRIDE_LO + 8 + i] = (color1 << 16) | (if (low != 0) (prio_or_bg1 >> sh) & 0xFFFF else 0);
        }
        x = x +% xinc;
        y = y +% yinc;
    }
}

fn do_x_mosaic(layernum: usize, buf: []u32, hires: bool) void {
    if ((ppu.mosaic & layer_bit(layernum)) == 0) {
        return;
    }
    if (!hires and (ppu.mosaic & 0xF0) == 0) {
        return;
    }
    if (hires) {
        const sub_max: usize = ppu.mosaic >> 4;
        var x: usize = 0;
        for (0..512) |_| {
            if (x >= 512) {
                break;
            }
            const b = buf[x];
            for (0..sub_max + 1) |_| {
                buf[x] = b;
                buf[x + 1] = b;
                x = x + 2;
            }
        }
    } else {
        const step: usize = (ppu.mosaic >> 4) + 1;
        var x: usize = 0;
        for (0..256) |_| {
            if (x >= 256) {
                break;
            }
            const b = buf[x];
            for (1..step) |k| {
                buf[x + k] = b;
            }
            x = x + step;
        }
    }
}

fn calc_window_pieces() void {
    window_pieces[0] = ppu.window_pos[0][0];
    window_pieces[1] = @as(u32, ppu.window_pos[0][1]) + 1;
    if (window_pieces[0] > window_pieces[1]) {
        window_pieces[0] = 0;
        window_pieces[1] = 0;
    }
    window_pieces[2] = ppu.window_pos[1][0];
    window_pieces[3] = @as(u32, ppu.window_pos[1][1]) + 1;
    if (window_pieces[2] > window_pieces[3]) {
        window_pieces[2] = 0;
        window_pieces[3] = 0;
    }
    if (window_pieces[0] > window_pieces[2]) {
        const t = window_pieces[0];
        window_pieces[0] = window_pieces[2];
        window_pieces[2] = t;
    }
    if (window_pieces[1] > window_pieces[3]) {
        const t = window_pieces[1];
        window_pieces[1] = window_pieces[3];
        window_pieces[3] = t;
    }
    if (window_pieces[1] > window_pieces[2]) {
        const t = window_pieces[1];
        window_pieces[1] = window_pieces[2];
        window_pieces[2] = t;
    }
    window_pieces[4] = 0x100;
}

fn do_window(layernum: usize, buf: []u32, cwin: bool, hires: bool) void {
    const mask_settings: u32 = (@as(u32, ppu.wm_settings[layernum >> 1]) >> @as(u5, @intCast((layernum & 1) << 2))) & 0xF;
    const mask_logic: u32 = (@as(u32, ppu.wm_logic) >> @as(u5, @intCast(layernum * 2))) & 0x3;
    var masker: [2]u32 = .{ 0xFFFFFFFF, 0xFFFFFFFF };
    const w0_invert = (mask_settings & 0x01) != 0;
    const w0_enabled = (mask_settings & 0x02) != 0;
    const w1_invert = (mask_settings & 0x04) != 0;
    const w1_enabled = (mask_settings & 0x08) != 0;
    if (!w0_enabled and !w1_enabled and !cwin) {
        return;
    }
    if (cwin) {
        switch ((ppu.cgwsel >> 4) & 0x3) {
            0 => {},
            1 => masker[0] = masker[0] & ~@as(u32, 1),
            2 => masker[1] = masker[1] & ~@as(u32, 1),
            else => {
                masker[0] = masker[0] & ~@as(u32, 1);
                masker[1] = masker[1] & ~@as(u32, 1);
            },
        }
        switch ((ppu.cgwsel >> 6) & 0x3) {
            0 => {},
            1 => masker[0] = masker[0] & 9,
            2 => masker[1] = masker[1] & 9,
            else => {
                masker[0] = masker[0] & 9;
                masker[1] = masker[1] & 9;
            },
        }
    } else {
        if ((ppu.wm_main_enable & layer_bit(layernum)) != 0) {
            masker[1] = masker[1] & ~@as(u32, 0x00FF);
        }
        if ((ppu.wm_sub_enable & layer_bit(layernum)) != 0) {
            masker[1] = masker[1] & ~@as(u32, 0xFF00);
        }
        if (((ppu.wm_main_enable | ppu.wm_sub_enable) & layer_bit(layernum)) == 0) {
            return;
        }
    }
    var i: u32 = 0;
    for (0..5) |piece| {
        var w = false;
        const in0 = (i >= ppu.window_pos[0][0] and i <= ppu.window_pos[0][1]) != w0_invert;
        const in1 = (i >= ppu.window_pos[1][0] and i <= ppu.window_pos[1][1]) != w1_invert;
        if (w0_enabled and w1_enabled) {
            switch (mask_logic) {
                0 => w = in0 or in1,
                1 => w = in0 and in1,
                2 => w = in0 != in1,
                else => w = in0 == in1,
            }
        } else if (w0_enabled) {
            w = in0;
        } else if (w1_enabled) {
            w = in1;
        }
        const eff_mask = masker[@intFromBool(w)];
        for (0..256) |_| {
            if (i >= window_pieces[piece]) {
                break;
            }
            if (hires) {
                buf[i << 1] = buf[i << 1] & eff_mask;
                buf[(i << 1) + 1] = buf[(i << 1) + 1] & eff_mask;
            } else {
                buf[i] = buf[i] & eff_mask;
            }
            i = i + 1;
        }
    }
}

fn do_bg_layer(n: usize, bgprio: u32, bpp: u32, palbase_n: bool, opt: bool, hires: bool) void {
    const dircolor = bpp == 8 and (ppu.cgwsel & 0x01) != 0;
    const size16 = (ppu.bg_mode & (@as(u8, 0x10) << @as(u3, @intCast(n)))) != 0;
    draw_bg(n, ppu.scanline, bgprio, size16, bpp, palbase_n, opt, hires, dircolor);
    if (hires) {
        do_x_mosaic(n, linebuf[n * STRIDE_HI + 8 ..], true);
        do_window(n, linebuf[n * STRIDE_HI + 8 ..], false, true);
    } else {
        do_x_mosaic(n, linebuf[n * STRIDE_LO + 8 ..], false);
        do_window(n, linebuf[n * STRIDE_LO + 8 ..], false, false);
    }
}

fn cmath(half: bool, subtract: bool, tmp_in: u32, other: u32) u32 {
    var tmp = tmp_in;
    if (half) {
        if (subtract) {
            const diff = tmp -% other +% 0x8420;
            const borrow = (diff -% ((tmp ^ other) & 0x8420)) & 0x8420;
            tmp = (((diff -% borrow) & (borrow -% (borrow >> 5))) & 0x7BDE) >> 1;
        } else {
            tmp = ((tmp +% other) -% ((tmp ^ other) & 0x0421)) >> 1;
        }
    } else {
        if (subtract) {
            const diff = tmp -% other +% 0x8420;
            const borrow = (diff -% ((tmp ^ other) & 0x8420)) & 0x8420;
            tmp = (diff -% borrow) & (borrow -% (borrow >> 5));
        } else {
            const sum = tmp +% other;
            const carry = (sum -% ((tmp ^ other) & 0x421)) & 0x8420;
            tmp = (sum -% carry) | (carry -% (carry >> 5));
        }
    }
    return tmp;
}

fn convert_rgb555(tmp: u32) u32 {
    return output_lut[tmp & 0xFF] | output_lut[256 + ((tmp >> 8) & 0x7F)];
}

fn mix_pass(any_hires: bool, cmath_mode: u32, add_subscreen: bool, out: []u32) void {
    const subtract = (cmath_mode & 2) != 0;
    const half_mode = (cmath_mode & 1) != 0;
    const fixed: u32 = ppu.fixed_color;
    if (any_hires) {
        for (0..256) |i| {
            const main = linebuf[i];
            const sub = linebuf[OFFSET_SUB + i];
            var main_color: u32 = main >> 16;
            var sub_color: u32 = sub >> 16;
            if ((main & 1) != 0) {
                if (add_subscreen) {
                    if ((sub & 0x8) != 0) {
                        main_color = cmath(false, subtract, main_color, fixed);
                        sub_color = cmath(false, subtract, sub_color, fixed);
                    } else if (half_mode and (main & 2) != 0) {
                        main_color = cmath(true, subtract, main_color, sub_color);
                        sub_color = cmath(true, subtract, sub_color, main_color);
                    } else {
                        main_color = cmath(false, subtract, main_color, sub_color);
                        sub_color = cmath(false, subtract, sub_color, main_color);
                    }
                } else {
                    main_color = cmath(half_mode, subtract, main_color, fixed);
                    sub_color = cmath(half_mode, subtract, sub_color, fixed);
                }
            } else if ((main & 0x2) == 0) {
                sub_color = 0;
            }
            out[i << 1] = convert_rgb555(sub_color);
            out[(i << 1) + 1] = convert_rgb555(main_color);
        }
    } else {
        for (0..256) |i| {
            const main = linebuf[i];
            const sub = linebuf[OFFSET_SUB + i];
            var tmp: u32 = main >> 16;
            if ((main & 1) != 0) {
                const other: u32 = sub >> 16;
                if (half_mode and (main & sub & 2) != 0) {
                    tmp = cmath(true, subtract, tmp, other);
                } else {
                    tmp = cmath(false, subtract, tmp, other);
                }
            }
            out[i] = convert_rgb555(tmp);
        }
    }
}

fn apply_brightness(out: []u32, any_hires: bool, bright: u32) void {
    const brightmul: u32 = bright * 17;
    const count: usize = if (any_hires) 512 else 256;
    for (0..count) |i| {
        const pix = out[i];
        out[i] = ((((pix & 0xFF00FF) *% brightmul) >> 8) & 0xFF00FF) | ((((pix >> 8) & 0xFF00FF) *% brightmul) & 0xFF00FF00);
    }
}

fn mix_main_sub(any_hires: bool, out: []u32) void {
    const mode: u32 = (ppu.cgadsub >> 6) & 0x3;
    const add_subscreen = any_hires and (ppu.cgwsel & 0x2) != 0;
    mix_pass(any_hires, mode, add_subscreen, out);
    if ((ppu.inidisp & 0xF) != 0xF) {
        apply_brightness(out, any_hires, ppu.inidisp & 0xF);
    }
}

fn prio_helper(main: *u32, sub: *u32, np: u32, nps: u32, unique: bool) void {
    if ((main.* & 0xFF) < (np & 0xFF)) {
        main.* = np;
    }
    if (unique) {
        if (((sub.* >> 8) & 0xFF) < ((nps >> 8) & 0xFF)) {
            sub.* = nps;
        }
    } else {
        if (((sub.* >> 8) & 0xFF) < ((np >> 8) & 0xFF)) {
            sub.* = np;
        }
    }
}

fn mix_layers_sub(mix0: bool, mix1: bool, mix2: bool, mix3: bool, hrop: i32) void {
    const back0: u32 = ppu.cgram[0];
    const main_back: u32 = (back0 << 16) | ((@as(u32, ppu.cgadsub) >> 5) & 1) | 2 | 0x808;
    var sub_back: u32 = 0;
    if (hrop != 0) {
        sub_back = back0 << 16;
    } else {
        sub_back = @as(u32, ppu.fixed_color) << 16;
        if ((ppu.cgwsel & 0x2) == 0) {
            sub_back = sub_back | 0xF002;
        }
    }
    sub_back = sub_back | 0x808;
    for (0..256) |i| {
        var main: u32 = main_back;
        var sub: u32 = sub_back;
        prio_helper(&main, &sub, objbuf[8 + i], 0, false);
        if (mix0) {
            if (hrop == 1) {
                prio_helper(&main, &sub, linebuf[8 + 1 + i * 2], linebuf[8 + i * 2], true);
            } else {
                prio_helper(&main, &sub, linebuf[8 + i], 0, false);
            }
        }
        if (mix1) {
            if (hrop == 1) {
                prio_helper(&main, &sub, linebuf[STRIDE_HI + 8 + 1 + i * 2], linebuf[STRIDE_HI + 8 + i * 2], true);
            } else {
                prio_helper(&main, &sub, linebuf[STRIDE_LO + 8 + i], 0, false);
            }
        }
        if (mix2) {
            prio_helper(&main, &sub, linebuf[2 * STRIDE_LO + 8 + i], 0, false);
        }
        if (mix3) {
            prio_helper(&main, &sub, linebuf[3 * STRIDE_LO + 8 + i], 0, false);
        }
        linebuf[i] = main;
        linebuf[OFFSET_SUB + i] = sub;
    }
}

fn mix_layers(mix0: bool, mix1: bool, mix2: bool, mix3: bool, hires: bool) void {
    var hrop: i32 = 0;
    if (hires) {
        hrop = 1;
    } else if ((ppu.screen_mode & 0x08) != 0) {
        hrop = -1;
    }
    mix_layers_sub(mix0, mix1, mix2, mix3, hrop);
}

fn get_bg_prio_wcm_bits(bgprio: []u32) void {
    for (0..bgprio.len) |i| {
        bgprio[i] = bgprio[i] | (((@as(u32, ppu.cgadsub) >> @as(u5, @intCast(i))) & 1) * 0x00010001) | 0x00020002;
        if ((ppu.ss_enable & layer_bit(i)) != 0) {
            bgprio[i] = bgprio[i] | ((bgprio[i] & 0x00F000F0) << 8);
        }
        if ((ppu.ms_enable & layer_bit(i)) == 0) {
            bgprio[i] = bgprio[i] & ~@as(u32, 0x00F000F0);
        }
    }
}

fn draw_bg_and_mix() void {
    const mode: u8 = ppu.bg_mode & 0x7;
    if (mode == 1) {
        var bgprio: [3]u32 = .{ 0x00B00080, 0x00A00070, 0x00500020 + (@as(u32, ppu.bg_mode & 0x8) << 20) };
        get_bg_prio_wcm_bits(&bgprio);
        do_bg_layer(0, bgprio[0], 4, false, false, false);
        do_bg_layer(1, bgprio[1], 4, false, false, false);
        do_bg_layer(2, bgprio[2], 2, false, false, false);
        mix_layers(true, true, true, false, false);
    } else if (mode == 0) {
        var bgprio: [4]u32 = .{ 0x00B00080, 0x00A00070, 0x00500020, 0x00400010 };
        get_bg_prio_wcm_bits(&bgprio);
        for (0..4) |i| {
            do_bg_layer(i, bgprio[i], 2, true, false, false);
        }
        mix_layers(true, true, true, true, false);
    } else if ((ppu.bg_mode & 0x3) == 2) {
        var bgprio: [2]u32 = .{ 0x00A00040, 0x00800020 };
        get_bg_prio_wcm_bits(&bgprio);
        get_opt_strip(2, (ppu.bg_mode & 0x40) != 0, false);
        do_bg_layer(0, bgprio[0], 4, false, true, false);
        do_bg_layer(1, bgprio[1], 4, false, true, false);
        mix_layers(true, true, false, false, false);
    } else if (mode == 3) {
        var bgprio: [2]u32 = .{ 0x00A00040, 0x00800020 };
        get_bg_prio_wcm_bits(&bgprio);
        do_bg_layer(0, bgprio[0], 8, false, false, false);
        do_bg_layer(1, bgprio[1], 4, false, false, false);
        mix_layers(true, true, false, false, false);
    } else if (mode == 4) {
        var bgprio: [2]u32 = .{ 0x00A00040, 0x00800020 };
        get_bg_prio_wcm_bits(&bgprio);
        get_opt_strip(2, (ppu.bg_mode & 0x40) != 0, true);
        do_bg_layer(0, bgprio[0], 8, false, true, false);
        do_bg_layer(1, bgprio[1], 2, false, true, false);
        mix_layers(true, true, false, false, false);
    } else if (mode == 5) {
        var bgprio: [2]u32 = .{ 0x00A00040, 0x00800020 };
        get_bg_prio_wcm_bits(&bgprio);
        do_bg_layer(0, bgprio[0], 4, false, false, true);
        do_bg_layer(1, bgprio[1], 2, false, false, true);
        mix_layers(true, true, false, false, true);
    } else if (mode == 7) {
        const dircolor = (ppu.cgwsel & 1) != 0;
        if ((ppu.screen_mode & 0x40) != 0) {
            var bgprio: [2]u32 = .{ 0x0040, 0x00800020 };
            get_bg_prio_wcm_bits(&bgprio);
            draw_mode7(ppu.scanline, bgprio[0], bgprio[1], true, dircolor);
            do_x_mosaic(0, linebuf[8..], false);
            do_window(0, linebuf[8..], false, false);
            do_x_mosaic(1, linebuf[STRIDE_LO + 8 ..], false);
            do_window(1, linebuf[STRIDE_LO + 8 ..], false, false);
            mix_layers(true, true, false, false, false);
        } else {
            var bgprio: [1]u32 = .{0x0040};
            get_bg_prio_wcm_bits(&bgprio);
            draw_mode7(ppu.scanline, bgprio[0], 0, false, dircolor);
            do_x_mosaic(0, linebuf[8..], false);
            do_window(0, linebuf[8..], false, false);
            mix_layers(true, false, false, false, false);
        }
    }
}

fn render_line(line: u32) void {
    _ = line;
    if (line_target > 239) {
        line_target = 239;
    }
    const il: u32 = @intFromBool(interlace_on);
    const field: u32 = @intFromBool(interlace_field);
    const out_line: usize = (line_target << @as(u5, @intCast(il))) + (il & field);
    const mode = ppu.bg_mode & 0x7;
    const wide = mode == 5 or mode == 6 or (ppu.screen_mode & 0x08) != 0;
    const w: usize = if (wide) 512 else 256;
    line_widths[out_line] = @intCast(w);
    line_target = line_target + 1;
    const out = frame[out_line * PITCH ..][0..PITCH];
    if ((ppu.inidisp & 0x80) != 0) {
        for (0..w) |i| {
            out[i] = 0;
        }
        return;
    }
    if (ppu.scanline == 1) {
        ppu.mosaic_y_offset = 0;
    } else {
        ppu.mosaic_y_offset = ppu.mosaic_y_offset +% 1;
        if (ppu.mosaic_y_offset > (ppu.mosaic >> 4)) {
            ppu.mosaic_y_offset = 0;
        }
    }
    calc_window_pieces();
    draw_sprites();
    do_window(4, objbuf[8..], false, false);
    draw_bg_and_mix();
    do_window(5, linebuf[0..], true, false);
    mix_main_sub(wide, out);
}

fn render_zero(bound: u32) void {
    const il: u32 = @intFromBool(interlace_on);
    const field: u32 = @intFromBool(interlace_field);
    for (0..ROWS) |_| {
        if (line_target >= bound) {
            break;
        }
        const out_line: u32 = (line_target << @as(u5, @intCast(il))) + (il & field);
        if (out_line >= display_y and out_line < display_y + display_h) {
            line_widths[out_line] = 2;
            frame[out_line * PITCH] = 0;
            frame[out_line * PITCH + 1] = 0;
        }
        line_target = line_target + 1;
    }
}

fn hook_start_frame() void {
    interlace_on = false;
    display_y = if (ppu.pal) 0 else 8;
    display_h = if (ppu.pal) 239 else 224;
}

fn hook_reset_line_target(pal: bool, ilaceon: bool, field: bool) void {
    if (ilaceon) {
        if (!interlace_on) {
            display_y = display_y << 1;
            display_h = display_h << 1;
        }
        interlace_on = true;
        interlace_field = field;
    }
    line_target = 0;
    const overscan = (ppu.screen_mode & 0x04) != 0;
    if (pal) {
        render_zero(if (overscan) 0 else 8);
    } else {
        line_target = if (overscan) 0 else 8;
    }
}

fn hook_enter_vblank() void {
    render_zero(if (ppu.pal) 239 else 232);
}

pub fn compose() void {
    var wide = false;
    for (0..ROWS) |k| {
        if (k >= display_h) {
            break;
        }
        if (line_widths[display_y + k] == 512) {
            wide = true;
        }
    }
    const width: usize = if (wide) 512 else 256;
    video_width = @intCast(width);
    video_height = display_h;
    for (0..ROWS) |k| {
        if (k >= display_h) {
            break;
        }
        const src = frame[(display_y + k) * PITCH ..][0..PITCH];
        const dst = video[k * PITCH ..][0..PITCH];
        const w = line_widths[display_y + k];
        if (w == 512) {
            @memcpy(dst[0..512], src[0..512]);
        } else if (w == 256) {
            if (wide) {
                for (0..256) |i| {
                    dst[i * 2] = src[i];
                    dst[i * 2 + 1] = src[i];
                }
            } else {
                @memcpy(dst[0..256], src[0..256]);
            }
        } else {
            for (0..width) |i| {
                dst[i] = 0;
            }
        }
    }
}

pub fn reset() void {
    sprite_tile_count = 0;
}

pub fn init() void {
    for (0..256) |a| {
        const v: u32 = @intCast(a);
        output_lut[a] = ((v & 0x1F) << 19) | (((v & 0x1F) >> 2) << 16) | ((v >> 5) << 11) | ((v >> 7) << 8);
    }
    for (0..128) |b| {
        const v: u32 = @intCast(b);
        output_lut[256 + b] = ((v & 0x3) << 14) | ((v & 0x3) << 9) | (((v >> 2) & 0x1F) << 3) | ((v >> 4) & 0x7);
    }
    ppu.hooks = .{
        .start_frame = &hook_start_frame,
        .reset_line_target = &hook_reset_line_target,
        .render_line = &render_line,
        .enter_vblank = &hook_enter_vblank,
        .fetch_sprite_data = &fetch_sprite_data,
    };
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &linebuf,
        &objbuf,
        &window_pieces,
        &sprite_list,
        &tile_list,
        &sprite_tile_count,
        &frame,
        &line_widths,
        &line_target,
        &interlace_on,
        &interlace_field,
        &display_y,
        &display_h,
        &video,
        &video_width,
        &video_height,
    });
}
