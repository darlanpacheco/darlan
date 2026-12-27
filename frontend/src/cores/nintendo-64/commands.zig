const renderer = @import("renderer.zig");
const types = @import("rdp_types.zig");
const rdp = @import("rdp.zig");

var texture_addr: u32 = 0;
var texture_width: u32 = 0;
var texture_size: u8 = 0;
var texture_fmt: u8 = 0;

pub fn start() void {
    rdp.execute_command = execute;
}

fn sext(value: u32, bits: u6) i32 {
    const shift: u5 = @intCast(32 - bits);
    return @as(i32, @bitCast(value << shift)) >> shift;
}

fn shift_left(value: i32, amount: u5) i32 {
    return @bitCast(@as(u32, @bitCast(value)) << amount);
}

fn as_signed(value: u32) i32 {
    return @bitCast(value);
}

fn mask_flag(flags: u32, condition: bool, bit: u32) u32 {
    if (condition) {
        return flags | bit;
    }

    return flags & ~bit;
}

fn bit_set(value: u32, bit: u5) bool {
    return (value & (@as(u32, 1) << bit)) != 0;
}

fn decode_triangle_setup(setup: *types.TriangleSetup, words: []const u32) void {
    const copy_cycle = (renderer.static_state.flags & types.R_COPY) != 0;
    const flip = (words[0] & 0x800000) != 0;
    const sign_dxhdy = (words[5] & 0x80000000) != 0;
    const do_offset = flip == sign_dxhdy;

    if (flip) {
        setup.flags = setup.flags | types.TRIANGLE_FLIP;
    }
    if (do_offset) {
        setup.flags = setup.flags | types.TRIANGLE_DO_OFFSET;
    }
    if (copy_cycle) {
        setup.flags = setup.flags | types.TRIANGLE_SKIP_XFRAC;
    }

    setup.tile = @truncate((words[0] >> 16) & 63);
    setup.yl = @intCast(sext(words[0], 14));
    setup.ym = @intCast(sext(words[1] >> 16, 14));
    setup.yh = @intCast(sext(words[1], 14));
    setup.xl = sext(words[2], 28) >> 1;
    setup.xh = sext(words[4], 28) >> 1;
    setup.xm = sext(words[6], 28) >> 1;
    setup.dxldy = sext(words[3] >> 2, 28) >> 1;
    setup.dxhdy = sext(words[5] >> 2, 28) >> 1;
    setup.dxmdy = sext(words[7] >> 2, 28) >> 1;
}

fn high(a: u32, b: u32) i32 {
    return as_signed((a & 0xffff0000) | ((b >> 16) & 0xffff));
}

fn low(a: u32, b: u32) i32 {
    return as_signed((a << 16) | (b & 0xffff));
}

fn decode_tex_setup(attr: *types.AttributeSetup, words: []const u32) void {
    attr.s = high(words[0], words[4]);
    attr.t = low(words[0], words[4]);
    attr.w = high(words[1], words[5]);
    attr.dsdx = high(words[2], words[6]);
    attr.dtdx = low(words[2], words[6]);
    attr.dwdx = high(words[3], words[7]);
    attr.dsde = high(words[8], words[12]);
    attr.dtde = low(words[8], words[12]);
    attr.dwde = high(words[9], words[13]);
    attr.dsdy = high(words[10], words[14]);
    attr.dtdy = low(words[10], words[14]);
    attr.dwdy = high(words[11], words[15]);
}

fn decode_rgba_setup(attr: *types.AttributeSetup, words: []const u32) void {
    attr.r = high(words[0], words[4]);
    attr.g = low(words[0], words[4]);
    attr.b = high(words[1], words[5]);
    attr.a = low(words[1], words[5]);
    attr.drdx = high(words[2], words[6]);
    attr.dgdx = low(words[2], words[6]);
    attr.dbdx = high(words[3], words[7]);
    attr.dadx = low(words[3], words[7]);
    attr.drde = high(words[8], words[12]);
    attr.dgde = low(words[8], words[12]);
    attr.dbde = high(words[9], words[13]);
    attr.dade = low(words[9], words[13]);
    attr.drdy = high(words[10], words[14]);
    attr.dgdy = low(words[10], words[14]);
    attr.dbdy = high(words[11], words[15]);
    attr.dady = low(words[11], words[15]);
}

fn decode_z_setup(attr: *types.AttributeSetup, words: []const u32) void {
    attr.z = as_signed(words[0]);
    attr.dzdx = as_signed(words[1]);
    attr.dzde = as_signed(words[2]);
    attr.dzdy = as_signed(words[3]);
}

fn triangle(words: []const u32, shade: bool, texture: bool, depth: bool) void {
    var setup = types.TriangleSetup{};
    var attr = types.AttributeSetup{};
    decode_triangle_setup(&setup, words);

    var offset: usize = 8;

    if (shade) {
        decode_rgba_setup(&attr, words[offset..]);
        offset = offset + 16;
    }

    if (texture) {
        decode_tex_setup(&attr, words[offset..]);
        offset = offset + 16;
    }

    if (depth) {
        decode_z_setup(&attr, words[offset..]);
    }

    renderer.draw_shaded_primitive(&setup, attr);
}

fn set_color_image(words: []const u32) void {
    const fmt = (words[0] >> 21) & 7;
    const size = (words[0] >> 19) & 3;
    const width = (words[0] & 1023) + 1;
    const addr = words[1] & 0xffffff;

    var fb_format: u32 = types.FB_I4;
    switch (size) {
        0 => fb_format = types.FB_I4,
        1 => fb_format = types.FB_I8,
        2 => {
            if (fmt != 0) {
                fb_format = types.FB_IA88;
            } else {
                fb_format = types.FB_RGBA5551;
            }
        },
        else => fb_format = types.FB_RGBA8888,
    }

    renderer.set_color_framebuffer(addr, width, fb_format);
}

fn set_scissor(words: []const u32) void {
    renderer.scissor_state.xlo = (words[0] >> 12) & 0xfff;
    renderer.scissor_state.xhi = (words[1] >> 12) & 0xfff;
    renderer.scissor_state.ylo = words[0] & 0xfff;
    renderer.scissor_state.yhi = words[1] & 0xfff;

    const state = &renderer.static_state;
    state.flags = mask_flag(state.flags, bit_set(words[1], 25), types.R_INTERLACE_FIELD);
    state.flags = mask_flag(state.flags, bit_set(words[1], 24), types.R_INTERLACE_KEEP_ODD);
}

fn set_other_modes(words: []const u32) void {
    const state = &renderer.static_state;
    const blend = &renderer.depth_blend;
    const w0 = words[0];
    const w1 = words[1];

    state.flags = mask_flag(state.flags, bit_set(w0, 19), types.R_PERSPECTIVE_CORRECT);
    state.flags = mask_flag(state.flags, bit_set(w0, 18), types.R_DETAIL_LOD_ENABLE);
    state.flags = mask_flag(state.flags, bit_set(w0, 17), types.R_SHARPEN_LOD_ENABLE);
    state.flags = mask_flag(state.flags, bit_set(w0, 16), types.R_TEX_LOD_ENABLE);
    state.flags = mask_flag(state.flags, bit_set(w0, 15), types.R_TLUT);
    state.flags = mask_flag(state.flags, bit_set(w0, 14), types.R_TLUT_TYPE);
    state.flags = mask_flag(state.flags, bit_set(w0, 13), types.R_SAMPLE_MODE);
    state.flags = mask_flag(state.flags, bit_set(w0, 12), types.R_SAMPLE_MID_TEXEL);
    state.flags = mask_flag(state.flags, bit_set(w0, 11), types.R_BILERP_0);
    state.flags = mask_flag(state.flags, bit_set(w0, 10), types.R_BILERP_1);
    state.flags = mask_flag(state.flags, bit_set(w0, 9), types.R_CONVERT_ONE);
    blend.flags = mask_flag(blend.flags, bit_set(w1, 14), types.D_FORCE_BLEND);
    state.flags = mask_flag(state.flags, bit_set(w1, 13), types.R_ALPHA_CVG_SELECT);
    state.flags = mask_flag(state.flags, bit_set(w1, 12), types.R_CVG_TIMES_ALPHA);
    blend.flags = mask_flag(blend.flags, bit_set(w1, 7), types.D_COLOR_ON_COVERAGE);
    blend.flags = mask_flag(blend.flags, bit_set(w1, 6), types.D_IMAGE_READ_ENABLE);
    blend.flags = mask_flag(blend.flags, bit_set(w1, 5), types.D_DEPTH_UPDATE);
    blend.flags = mask_flag(blend.flags, bit_set(w1, 4), types.D_DEPTH_TEST);
    state.flags = mask_flag(state.flags, bit_set(w1, 3), types.R_AA);
    blend.flags = mask_flag(blend.flags, bit_set(w1, 3), types.D_AA);
    state.flags = mask_flag(state.flags, bit_set(w1, 1), types.R_ALPHA_TEST_DITHER);
    state.flags = mask_flag(state.flags, bit_set(w1, 0), types.R_ALPHA_TEST);

    state.dither = (w0 >> 4) & 0x0f;
    blend.flags = mask_flag(blend.flags, (state.dither >> 2) != 3, types.D_DITHER_ENABLE);
    blend.coverage_mode = @truncate((w1 >> 8) & 3);
    blend.z_mode = @truncate((w1 >> 10) & 3);

    state.flags = state.flags & ~(types.R_MULTI_CYCLE | types.R_FILL | types.R_COPY);
    blend.flags = blend.flags & ~types.D_MULTI_CYCLE;

    switch ((w0 >> 20) & 3) {
        1 => {
            state.flags = state.flags | types.R_MULTI_CYCLE;
            blend.flags = blend.flags | types.D_MULTI_CYCLE;
        },
        3 => state.flags = state.flags | types.R_FILL,
        2 => state.flags = state.flags | types.R_COPY,
        else => {},
    }

    blend.blend_cycles[0].blend_1a = @truncate((w1 >> 30) & 3);
    blend.blend_cycles[1].blend_1a = @truncate((w1 >> 28) & 3);
    blend.blend_cycles[0].blend_1b = @truncate((w1 >> 26) & 3);
    blend.blend_cycles[1].blend_1b = @truncate((w1 >> 24) & 3);
    blend.blend_cycles[0].blend_2a = @truncate((w1 >> 22) & 3);
    blend.blend_cycles[1].blend_2a = @truncate((w1 >> 20) & 3);
    blend.blend_cycles[0].blend_2b = @truncate((w1 >> 18) & 3);
    blend.blend_cycles[1].blend_2b = @truncate((w1 >> 16) & 3);

    renderer.constants.use_prim_depth = bit_set(w1, 2);
}

fn set_texture_image(words: []const u32) void {
    texture_fmt = @truncate((words[0] >> 21) & 7);
    texture_size = @truncate((words[0] >> 19) & 3);
    texture_width = (words[0] & 0x3ff) + 1;
    texture_addr = words[1] & 0x00ffffff;
}

fn set_tile(words: []const u32) void {
    const tile: usize = (words[1] >> 24) & 7;
    var meta = types.TileMeta{};
    meta.offset = ((words[0] >> 0) & 511) << 3;
    meta.stride = ((words[0] >> 9) & 511) << 3;
    meta.size = @truncate((words[0] >> 19) & 3);
    meta.fmt = @truncate((words[0] >> 21) & 7);
    meta.palette = @truncate((words[1] >> 20) & 15);
    meta.shift_s = @truncate((words[1] >> 0) & 15);
    meta.mask_s = @truncate((words[1] >> 4) & 15);
    meta.shift_t = @truncate((words[1] >> 10) & 15);
    meta.mask_t = @truncate((words[1] >> 14) & 15);

    if (bit_set(words[1], 8)) {
        meta.flags = meta.flags | types.TILE_MIRROR_S;
    }
    if (bit_set(words[1], 9)) {
        meta.flags = meta.flags | types.TILE_CLAMP_S;
    }
    if (bit_set(words[1], 18)) {
        meta.flags = meta.flags | types.TILE_MIRROR_T;
    }
    if (bit_set(words[1], 19)) {
        meta.flags = meta.flags | types.TILE_CLAMP_T;
    }

    if (meta.mask_s > 10) {
        meta.mask_s = 10;
    } else if (meta.mask_s == 0) {
        meta.flags = meta.flags | types.TILE_CLAMP_S;
    }

    if (meta.mask_t > 10) {
        meta.mask_t = 10;
    } else if (meta.mask_t == 0) {
        meta.flags = meta.flags | types.TILE_CLAMP_T;
    }

    renderer.set_tile(tile, meta);
}

fn load(words: []const u32, mode: u32) void {
    const tile: usize = (words[1] >> 24) & 7;
    var info = types.LoadTileInfo{};
    info.tex_addr = texture_addr;
    info.tex_width = texture_width;
    info.fmt = texture_fmt;
    info.size = texture_size;
    info.slo = (words[0] >> 12) & 0xfff;
    info.shi = (words[1] >> 12) & 0xfff;
    info.tlo = words[0] & 0xfff;
    info.thi = words[1] & 0xfff;
    info.mode = mode;
    renderer.load_tile(tile, info);
}

fn set_tile_size(words: []const u32) void {
    const tile: usize = (words[1] >> 24) & 7;
    renderer.set_tile_size(tile, (words[0] >> 12) & 0xfff, (words[1] >> 12) & 0xfff, words[0] & 0xfff, words[1] & 0xfff);
}

fn set_combine(words: []const u32) void {
    const state = &renderer.static_state;
    state.combiner[0].rgb_muladd = @truncate((words[0] >> 20) & 0xf);
    state.combiner[0].rgb_mul = @truncate((words[0] >> 15) & 0x1f);
    state.combiner[0].rgb_mulsub = @truncate((words[1] >> 28) & 0xf);
    state.combiner[0].rgb_add = @truncate((words[1] >> 15) & 0x7);
    state.combiner[0].alpha_muladd = @truncate((words[0] >> 12) & 0x7);
    state.combiner[0].alpha_mulsub = @truncate((words[1] >> 12) & 0x7);
    state.combiner[0].alpha_mul = @truncate((words[0] >> 9) & 0x7);
    state.combiner[0].alpha_add = @truncate((words[1] >> 9) & 0x7);
    state.combiner[1].rgb_muladd = @truncate((words[0] >> 5) & 0xf);
    state.combiner[1].rgb_mul = @truncate((words[0] >> 0) & 0x1f);
    state.combiner[1].rgb_mulsub = @truncate((words[1] >> 24) & 0xf);
    state.combiner[1].rgb_add = @truncate((words[1] >> 6) & 0x7);
    state.combiner[1].alpha_muladd = @truncate((words[1] >> 21) & 0x7);
    state.combiner[1].alpha_mulsub = @truncate((words[1] >> 3) & 0x7);
    state.combiner[1].alpha_mul = @truncate((words[1] >> 18) & 0x7);
    state.combiner[1].alpha_add = @truncate((words[1] >> 0) & 0x7);
}

fn rectangle_setup(words: []const u32) types.TriangleSetup {
    const xl = (words[0] >> 12) & 0xfff;
    var yl = words[0] & 0xfff;
    const xh = (words[1] >> 12) & 0xfff;
    const yh = words[1] & 0xfff;

    if ((renderer.static_state.flags & (types.R_COPY | types.R_FILL)) != 0) {
        yl = yl | 3;
    }

    var setup = types.TriangleSetup{};
    setup.xh = @intCast(xh << 13);
    setup.xl = @intCast(xl << 13);
    setup.xm = @intCast(xl << 13);
    setup.ym = @intCast(yl);
    setup.yl = @intCast(yl);
    setup.yh = @intCast(yh);
    return setup;
}

fn fill_rectangle(words: []const u32) void {
    var setup = rectangle_setup(words);
    setup.flags = types.TRIANGLE_FLIP | types.TRIANGLE_DISABLE_UPSCALING;
    renderer.draw_shaded_primitive(&setup, .{});
}

fn texture_rectangle(words: []const u32, flipped: bool) void {
    var setup = rectangle_setup(words);
    var attr = types.AttributeSetup{};

    setup.tile = @truncate((words[1] >> 24) & 7);
    const s: i32 = @intCast((words[2] >> 16) & 0xffff);
    const t: i32 = @intCast(words[2] & 0xffff);
    const dsdx = sext((words[3] >> 16) & 0xffff, 16);
    const dtdy = sext(words[3] & 0xffff, 16);

    attr.s = shift_left(s, 16);
    attr.t = shift_left(t, 16);

    if (flipped) {
        setup.flags = types.TRIANGLE_FLIP | types.TRIANGLE_DISABLE_UPSCALING;
        attr.dtdx = shift_left(dtdy, 11);
        attr.dsde = shift_left(dsdx, 11);
        attr.dsdy = shift_left(dsdx, 11);
    } else {
        setup.flags = types.TRIANGLE_FLIP;
        attr.dsdx = shift_left(dsdx, 11);
        attr.dtde = shift_left(dtdy, 11);
        attr.dtdy = shift_left(dtdy, 11);
    }

    if ((renderer.static_state.flags & types.R_COPY) != 0) {
        setup.flags = setup.flags | types.TRIANGLE_SKIP_XFRAC;
    }

    renderer.draw_shaded_primitive(&setup, attr);
}

fn set_convert(words: []const u32) void {
    const merged: u64 = (@as(u64, words[0]) << 32) | words[1];
    var k: [6]u16 = undefined;
    k[5] = @truncate((merged >> 0) & 0x1ff);
    k[4] = @truncate((merged >> 9) & 0x1ff);
    k[3] = @truncate((merged >> 18) & 0x1ff);
    k[2] = @truncate((merged >> 27) & 0x1ff);
    k[1] = @truncate((merged >> 36) & 0x1ff);
    k[0] = @truncate((merged >> 45) & 0x1ff);
    renderer.set_convert(k);
}

fn set_key_gb(words: []const u32) void {
    renderer.constants.key_center[1] = @truncate(words[1] >> 24);
    renderer.constants.key_scale[1] = @truncate(words[1] >> 16);
    renderer.constants.key_center[2] = @truncate(words[1] >> 8);
    renderer.constants.key_scale[2] = @truncate(words[1]);
}

fn set_key_r(words: []const u32) void {
    renderer.constants.key_center[0] = @truncate(words[1] >> 8);
    renderer.constants.key_scale[0] = @truncate(words[1]);
}

pub fn execute(op: u32, words: []const u32) void {
    switch (op) {
        0x08 => triangle(words, false, false, false),
        0x09 => triangle(words, false, false, true),
        0x0a => triangle(words, false, true, false),
        0x0b => triangle(words, false, true, true),
        0x0c => triangle(words, true, false, false),
        0x0d => triangle(words, true, false, true),
        0x0e => triangle(words, true, true, false),
        0x0f => triangle(words, true, true, true),
        0x24 => texture_rectangle(words, false),
        0x25 => texture_rectangle(words, true),
        0x29 => renderer.finish_list(),
        0x2a => set_key_gb(words),
        0x2b => set_key_r(words),
        0x2c => set_convert(words),
        0x2d => set_scissor(words),
        0x2e => renderer.set_primitive_depth((words[1] >> 16) & 0xffff, words[1] & 0xffff),
        0x2f => set_other_modes(words),
        0x30 => load(words, types.UPLOAD_TLUT),
        0x32 => set_tile_size(words),
        0x33 => load(words, types.UPLOAD_BLOCK),
        0x34 => load(words, types.UPLOAD_TILE),
        0x35 => set_tile(words),
        0x36 => fill_rectangle(words),
        0x37 => renderer.constants.fill_color = words[1],
        0x38 => renderer.constants.fog_color = words[1],
        0x39 => renderer.constants.blend_color = words[1],
        0x3a => {
            renderer.constants.min_level = @truncate((words[0] >> 8) & 31);
            renderer.constants.prim_lod_frac = @truncate(words[0] & 0xff);
            renderer.constants.primitive_color = words[1];
        },
        0x3b => renderer.constants.env_color = words[1],
        0x3c => set_combine(words),
        0x3d => set_texture_image(words),
        0x3e => renderer.set_depth_framebuffer(words[1] & 0xffffff),
        0x3f => set_color_image(words),
        else => {},
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &texture_addr, &texture_width, &texture_size, &texture_fmt });
}
