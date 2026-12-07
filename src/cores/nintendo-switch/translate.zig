const ir = @import("ir.zig");
const shader = @import("shader.zig");
const maxwell = @import("maxwell.zig");
const emitter = @import("ir_emitter.zig");

const Value = ir.Value;
const Emitter = emitter.Emitter;

pub const STAGE_VERTEX: u32 = 1;
pub const STAGE_FRAGMENT: u32 = 5;

pub var program: []const u64 = &.{};
pub var stage: u32 = STAGE_VERTEX;
pub var frag_output_target: u32 = 0;
pub var frag_sample_mask: bool = false;
pub var frag_depth: bool = false;
pub var missing_count: u32 = 0;
pub var missing: [16]u64 = undefined;
pub var unsupported: u32 = 0;

fn bit(insn: u64, position: u6) bool {
    return ((insn >> position) & 1) != 0;
}

fn field(insn: u64, position: u6, width: u6) u32 {
    return @intCast((insn >> position) & ((@as(u64, 1) << width) - 1));
}

fn f32_of(em: Emitter, value: Value) Value {
    return em.inst(.bit_cast_f32_u32, &.{value});
}

fn u32_of(em: Emitter, value: Value) Value {
    return em.inst(.bit_cast_u32_f32, &.{value});
}

fn x(em: Emitter, index: u32) Value {
    return em.get_reg(index);
}

fn fr(em: Emitter, index: u32) Value {
    if (index == ir.REG_ZERO) {
        return ir.imm_f32(0.0);
    }
    return f32_of(em, x(em, index));
}

fn set_f(em: Emitter, index: u32, value: Value) void {
    em.set_reg(index, u32_of(em, value));
}

fn bin(em: Emitter, opcode: ir.Opcode, a: Value, b: Value) Value {
    return em.inst(opcode, &.{ a, b });
}

fn un(em: Emitter, opcode: ir.Opcode, a: Value) Value {
    return em.inst(opcode, &.{a});
}

fn unsupported_form(insn: u64) void {
    if (missing_count < missing.len) {
        missing[missing_count] = insn;
    }
    missing_count = missing_count + 1;
    unsupported = unsupported + 1;
}

fn cbuf_value(em: Emitter, insn: u64, float: bool) Value {
    const binding = field(insn, 34, 5);
    if (binding >= 18) {
        unsupported = unsupported + 1;
        return if (float) ir.imm_f32(0.0) else ir.imm_u32(0);
    }
    return em.inst(if (float) .get_cbuf_f32 else .get_cbuf_u32, &.{ ir.imm_u32(binding), ir.imm_u32(field(insn, 20, 14) * 4) });
}

fn float_imm20(insn: u64) Value {
    const sign: u32 = if (bit(insn, 56)) 0x80000000 else 0;
    return ir.imm_f32(@bitCast((field(insn, 20, 19) << 12) | sign));
}

fn float_imm32(insn: u64) Value {
    return ir.imm_f32(@bitCast(field(insn, 20, 32)));
}

fn int_imm20(insn: u64) Value {
    const raw = field(insn, 20, 19);
    return ir.imm_u32(if (bit(insn, 56)) raw | 0xFFF80000 else raw);
}

fn float_b(em: Emitter, kind: u32, insn: u64) Value {
    return switch (kind) {
        0 => fr(em, field(insn, 20, 8)),
        1 => cbuf_value(em, insn, true),
        else => float_imm20(insn),
    };
}

fn int_b(em: Emitter, kind: u32, insn: u64) Value {
    return switch (kind) {
        0 => x(em, field(insn, 20, 8)),
        1 => cbuf_value(em, insn, false),
        else => int_imm20(insn),
    };
}

fn abs_neg(em: Emitter, value: Value, absolute: bool, negate: bool) Value {
    var result = value;
    if (absolute) {
        result = un(em, .fp_abs32, result);
    }
    if (negate) {
        result = un(em, .fp_neg32, result);
    }
    return result;
}

fn saturate(em: Emitter, value: Value, enabled: bool) Value {
    return if (enabled) un(em, .fp_saturate32, value) else value;
}

fn scale_factor(scale: u32) f32 {
    const table = [_]f32{ 1.0, 0.5, 0.25, 0.125, 8.0, 4.0, 2.0, 1.0 };
    return table[scale];
}

fn compare_float(em: Emitter, compare_op: u32, a: Value, b: Value) Value {
    const ordered = [_]ir.Opcode{ .void, .fp_ord_less_than32, .fp_ord_equal32, .fp_ord_less_than_equal32, .fp_ord_greater_than32, .fp_ord_not_equal32, .fp_ord_greater_than_equal32 };
    const unordered = [_]ir.Opcode{ .fp_unord_less_than32, .fp_unord_equal32, .fp_unord_less_than_equal32, .fp_unord_greater_than32, .fp_unord_not_equal32, .fp_unord_greater_than_equal32 };
    if (compare_op == 0) {
        return ir.imm_u1(false);
    }
    if (compare_op < 7) {
        return bin(em, ordered[compare_op], a, b);
    }
    if (compare_op == 7) {
        return em.logical_and(em.logical_not(un(em, .fp_is_nan32, a)), em.logical_not(un(em, .fp_is_nan32, b)));
    }
    if (compare_op == 8) {
        return em.logical_or(un(em, .fp_is_nan32, a), un(em, .fp_is_nan32, b));
    }
    if (compare_op < 15) {
        return bin(em, unordered[compare_op - 9], a, b);
    }
    return ir.imm_u1(true);
}

fn compare_int(em: Emitter, compare_op: u32, a: Value, b: Value, signed: bool) Value {
    if (compare_op == 0) {
        return ir.imm_u1(false);
    }
    if (compare_op == 7) {
        return ir.imm_u1(true);
    }
    const unsigned_ops = [_]ir.Opcode{ .void, .u_less_than, .i_equal, .u_less_than_equal, .u_greater_than, .i_not_equal, .u_greater_than_equal, .void };
    const signed_ops = [_]ir.Opcode{ .void, .s_less_than, .i_equal, .s_less_than_equal, .s_greater_than, .i_not_equal, .s_greater_than_equal, .void };
    return bin(em, if (signed) signed_ops[compare_op] else unsigned_ops[compare_op], a, b);
}

fn combine(em: Emitter, boolean_op: u32, a: Value, b: Value) Value {
    if (boolean_op == 0) {
        return em.logical_and(a, b);
    }
    if (boolean_op == 1) {
        return em.logical_or(a, b);
    }
    return bin(em, .logical_xor, a, b);
}

fn half_pair(em: Emitter, value: Value, swizzle: u32) [2]Value {
    if (swizzle == 1) {
        const scalar = f32_of(em, value);
        return .{ scalar, scalar };
    }
    const vector = un(em, .unpack_half2x16, value);
    const low = bin(em, .composite_extract_f32x2, vector, ir.imm_u32(0));
    const high = bin(em, .composite_extract_f32x2, vector, ir.imm_u32(1));
    return switch (swizzle) {
        0 => .{ low, high },
        2 => .{ low, low },
        else => .{ high, high },
    };
}

fn pack_half(em: Emitter, low: Value, high: Value) Value {
    return un(em, .pack_half2x16, bin(em, .composite_construct_f32x2, low, high));
}

fn half_merge(em: Emitter, dest: u32, low: Value, high: Value, merge: u32) Value {
    if (merge == 1) {
        return u32_of(em, low);
    }
    var first = low;
    var second = high;
    if (merge >= 2) {
        const old = un(em, .unpack_half2x16, x(em, dest));
        if (merge == 2) {
            second = bin(em, .composite_extract_f32x2, old, ir.imm_u32(1));
        } else {
            first = bin(em, .composite_extract_f32x2, old, ir.imm_u32(0));
        }
    }
    return pack_half(em, first, second);
}

fn half_imm(insn: u64) Value {
    const value = (field(insn, 20, 9) << 6) | (@as(u32, @intFromBool(bit(insn, 29))) << 15) | (field(insn, 30, 9) << 22) | (@as(u32, @intFromBool(bit(insn, 56))) << 31);
    return ir.imm_u32(value);
}

fn half_arith(em: Emitter, opcode: maxwell.Opcode, insn: u64) bool {
    const dest = field(insn, 0, 8);
    const reg20 = x(em, field(insn, 20, 8));
    const reg39 = field(insn, 39, 8);
    if (opcode == .hsetp2_reg or opcode == .hsetp2_cbuf or opcode == .hsetp2_imm) {
        var source_b = reg20;
        var swizzle_b: u32 = field(insn, 28, 2);
        var abs_b = bit(insn, 30);
        var neg_b = bit(insn, 31);
        var compare_op = field(insn, 35, 4);
        var h_and = bit(insn, 49);
        if (opcode == .hsetp2_cbuf) {
            source_b = cbuf_value(em, insn, false);
            swizzle_b = 1;
            abs_b = bit(insn, 54);
            neg_b = bit(insn, 56);
            compare_op = field(insn, 49, 4);
            h_and = bit(insn, 53);
        } else if (opcode == .hsetp2_imm) {
            source_b = half_imm(insn);
            swizzle_b = 0;
            abs_b = false;
            neg_b = false;
            compare_op = field(insn, 49, 4);
            h_and = bit(insn, 53);
        }
        const a = half_pair(em, x(em, field(insn, 8, 8)), field(insn, 47, 2));
        const b = half_pair(em, source_b, swizzle_b);
        const other = em.get_pred(field(insn, 39, 3), bit(insn, 42));
        const boolean_op = field(insn, 45, 2);
        const first = combine(em, boolean_op, compare_float(em, compare_op, abs_neg(em, a[0], bit(insn, 44), bit(insn, 43)), abs_neg(em, b[0], abs_b, neg_b)), other);
        const second = combine(em, boolean_op, compare_float(em, compare_op, abs_neg(em, a[1], bit(insn, 44), bit(insn, 43)), abs_neg(em, b[1], abs_b, neg_b)), other);
        if (h_and) {
            const both = em.logical_and(first, second);
            em.set_pred(field(insn, 3, 3), both);
            em.set_pred(field(insn, 0, 3), em.logical_not(both));
        } else {
            em.set_pred(field(insn, 3, 3), first);
            em.set_pred(field(insn, 0, 3), second);
        }
        return true;
    }
    const kind: u32 = switch (opcode) {
        .hadd2_reg, .hadd2_cbuf, .hadd2_imm, .hadd2_32i => 0,
        .hmul2_reg, .hmul2_cbuf, .hmul2_imm, .hmul2_32i => 1,
        .hfma2_reg, .hfma2_rc, .hfma2_cr, .hfma2_imm, .hfma2_32i => 2,
        else => return false,
    };
    var merge = field(insn, 49, 2);
    var swizzle_a = field(insn, 47, 2);
    var abs_a = false;
    var neg_a = false;
    var source_b = reg20;
    var swizzle_b: u32 = 0;
    var abs_b = false;
    var neg_b = false;
    var source_c = x(em, reg39);
    var swizzle_c: u32 = 0;
    var neg_c = false;
    var sat = false;
    switch (opcode) {
        .hadd2_reg, .hmul2_reg => {
            abs_a = bit(insn, 44);
            neg_a = kind == 0 and bit(insn, 43);
            sat = bit(insn, 32);
            abs_b = bit(insn, 30);
            neg_b = bit(insn, 31);
            swizzle_b = field(insn, 28, 2);
        },
        .hadd2_cbuf, .hmul2_cbuf => {
            abs_a = bit(insn, 44);
            neg_a = bit(insn, 43);
            sat = bit(insn, 52);
            abs_b = bit(insn, 54);
            neg_b = kind == 0 and bit(insn, 56);
            swizzle_b = 1;
            source_b = cbuf_value(em, insn, false);
        },
        .hadd2_imm, .hmul2_imm => {
            abs_a = bit(insn, 44);
            neg_a = bit(insn, 43);
            sat = bit(insn, 52);
            source_b = half_imm(insn);
        },
        .hadd2_32i, .hmul2_32i => {
            merge = 0;
            swizzle_a = field(insn, 53, 2);
            neg_a = kind == 0 and bit(insn, 56);
            sat = bit(insn, 52);
            source_b = ir.imm_u32(field(insn, 20, 32));
        },
        .hfma2_reg => {
            swizzle_b = field(insn, 28, 2);
            sat = bit(insn, 32);
            neg_b = bit(insn, 31);
            neg_c = bit(insn, 30);
            swizzle_c = field(insn, 35, 2);
        },
        .hfma2_rc => {
            neg_c = bit(insn, 51);
            sat = bit(insn, 52);
            swizzle_b = field(insn, 53, 2);
            neg_b = bit(insn, 56);
            source_b = x(em, reg39);
            source_c = cbuf_value(em, insn, false);
            swizzle_c = 1;
        },
        .hfma2_cr => {
            neg_c = bit(insn, 51);
            sat = bit(insn, 52);
            swizzle_c = field(insn, 53, 2);
            neg_b = bit(insn, 56);
            source_b = cbuf_value(em, insn, false);
            swizzle_b = 1;
        },
        .hfma2_imm => {
            neg_c = bit(insn, 51);
            sat = bit(insn, 52);
            swizzle_c = field(insn, 53, 2);
            source_b = half_imm(insn);
        },
        else => {
            merge = 0;
            swizzle_a = field(insn, 53, 2);
            neg_c = bit(insn, 52);
            source_b = ir.imm_u32(field(insn, 20, 32));
            source_c = x(em, dest);
        },
    }
    const a = half_pair(em, x(em, field(insn, 8, 8)), swizzle_a);
    const b = half_pair(em, source_b, swizzle_b);
    const c = half_pair(em, source_c, swizzle_c);
    var lanes: [2]Value = undefined;
    for (0..2) |i| {
        const left = abs_neg(em, a[i], abs_a, neg_a);
        const right = abs_neg(em, b[i], abs_b, neg_b);
        var result: Value = undefined;
        if (kind == 0) {
            result = bin(em, .fp_add32, left, right);
        } else if (kind == 1) {
            result = bin(em, .fp_mul32, left, right);
        } else {
            result = em.inst(.fp_fma32, &.{ left, right, abs_neg(em, c[i], false, neg_c) });
        }
        lanes[i] = saturate(em, result, sat);
    }
    em.set_reg(dest, half_merge(em, dest, lanes[0], lanes[1], merge));
    return true;
}

fn exit_fragment(em: Emitter) void {
    var source: u32 = 0;
    for (0..8) |target| {
        const mask = (frag_output_target >> @intCast(target * 4)) & 0xF;
        if (mask == 0) {
            continue;
        }
        for (0..4) |component| {
            if ((mask >> @intCast(component)) & 1 != 0) {
                _ = em.inst(.set_frag_color, &.{ ir.imm_u32(@intCast(target)), ir.imm_u32(@intCast(component)), fr(em, source) });
            }
            source = source + 1;
        }
    }
    if (frag_sample_mask) {
        _ = em.inst(.set_sample_mask, &.{x(em, source)});
    }
    if (frag_depth) {
        _ = em.inst(.set_frag_depth, &.{fr(em, source + 1)});
    }
}

// Shader TextureType (texture_fetch.cpp) to the view slot of vc_vk_texture: 1D, A1D, 2D, A2D, 3D, -, CUBE, ACUBE.
const TYPE_SLOT = [8]u32{ 0, 1, 2, 3, 4, 0xFF, 5, 6 };

fn array_index(em: Emitter, reg: u32) Value {
    return un(em, .convert_f32_u32, em.inst(.bit_field_u_extract, &.{ x(em, reg), ir.imm_u32(0), ir.imm_u32(16) }));
}

fn make_coords(em: Emitter, reg: u32, texture_type: u32) Value {
    return switch (texture_type) {
        0 => fr(em, reg),
        1 => bin(em, .composite_construct_f32x2, fr(em, reg + 1), array_index(em, reg)),
        2 => bin(em, .composite_construct_f32x2, fr(em, reg), fr(em, reg + 1)),
        3 => em.inst(.composite_construct_f32x3, &.{ fr(em, reg + 1), fr(em, reg + 2), array_index(em, reg) }),
        4, 6 => em.inst(.composite_construct_f32x3, &.{ fr(em, reg), fr(em, reg + 1), fr(em, reg + 2) }),
        else => em.inst(.composite_construct_f32x4, &.{ fr(em, reg + 1), fr(em, reg + 2), fr(em, reg + 3), array_index(em, reg) }),
    };
}

// blod: 0 none, 1 LZ, 2 LB, 3 LL. flags = slot | depth << 8 | bias << 9.
fn sample(em: Emitter, handle: Value, coordinate: Value, blod: u32, lod: Value, slot: u32, dref: ?Value) Value {
    const depth: u32 = if (dref != null) 1 else 0;
    const flags = slot | (depth << 8) | (@as(u32, if (blod == 2) 1 else 0) << 9);
    const explicit = blod == 1 or blod == 3;
    const lod_value = if (blod == 1) ir.imm_f32(0.0) else lod;
    if (dref) |reference| {
        return em.inst_flags(if (explicit) .image_sample_dref_explicit_lod else .image_sample_dref_implicit_lod, flags, &.{ handle, coordinate, reference, lod_value });
    }
    return em.inst_flags(if (explicit) .image_sample_explicit_lod else .image_sample_implicit_lod, flags, &.{ handle, coordinate, lod_value });
}

fn make_int_coords(em: Emitter, reg: u32, texture_type: u32) Value {
    const array = em.inst(.bit_field_u_extract, &.{ x(em, reg), ir.imm_u32(0), ir.imm_u32(16) });
    return switch (texture_type) {
        0 => x(em, reg),
        1 => bin(em, .composite_construct_u32x2, x(em, reg + 1), array),
        2 => bin(em, .composite_construct_u32x2, x(em, reg), x(em, reg + 1)),
        3 => em.inst(.composite_construct_u32x3, &.{ x(em, reg + 1), x(em, reg + 2), array }),
        4, 6 => em.inst(.composite_construct_u32x3, &.{ x(em, reg), x(em, reg + 1), x(em, reg + 2) }),
        else => em.inst(.composite_construct_u32x4, &.{ x(em, reg + 1), x(em, reg + 2), x(em, reg + 3), array }),
    };
}

// TLD / TLD_b (texture_load.cpp): texel fetch with an explicit lod. AOFI, multisample and clamp are not translated yet.
fn tld(em: Emitter, insn: u64, bindless: bool) void {
    const dest = field(insn, 0, 8);
    const texture_type = field(insn, 28, 3);
    const mask = field(insn, 31, 4);
    if (TYPE_SLOT[texture_type] == 0xFF or bit(insn, 35) or bit(insn, 50) or bit(insn, 54)) {
        unsupported_form(insn);
        return;
    }
    var meta = field(insn, 20, 8);
    var handle: Value = undefined;
    if (bindless) {
        handle = x(em, meta);
        meta += 1;
    } else {
        handle = ir.imm_u32(field(insn, 36, 13) * 4);
    }
    const lod = if (bit(insn, 55)) x(em, meta) else ir.imm_u32(0);
    const coordinate = make_int_coords(em, field(insn, 8, 8), texture_type);
    const result = em.inst_flags(.image_fetch, TYPE_SLOT[texture_type], &.{ handle, coordinate, lod });
    var stored: u32 = 0;
    for (0..4) |component| {
        if (((mask >> @intCast(component)) & 1) != 0) {
            set_f(em, dest + stored, bin(em, .composite_extract_f32x4, result, ir.imm_u32(@intCast(component))));
            stored += 1;
        }
    }
}

// TXQ / TXQ_b (texture_query.cpp), dimension mode only. The texture type is not in the instruction (Eden takes it from the TIC in texture_pass), 2D is assumed.
fn txq(em: Emitter, insn: u64, bindless: bool) void {
    const mask = field(insn, 31, 4);
    var source = field(insn, 8, 8);
    var handle: Value = undefined;
    if (bindless) {
        handle = x(em, source);
        source += 1;
    } else {
        handle = ir.imm_u32(field(insn, 36, 13) * 4);
    }
    if (field(insn, 22, 3) != 1) {
        unsupported_form(insn);
        return;
    }
    const result = em.inst_flags(.image_query_dimensions, shader.SLOT_2D, &.{ handle, x(em, source), ir.imm_u1((mask >> 3) & 1 == 0) });
    var stored: u32 = 0;
    for (0..4) |component| {
        if (((mask >> @intCast(component)) & 1) != 0) {
            em.set_reg(field(insn, 0, 8) + stored, bin(em, .composite_extract_u32x4, result, ir.imm_u32(@intCast(component))));
            stored += 1;
        }
    }
}

// TMML / TMML_b (texture_mipmap_level.cpp).
fn tmml(em: Emitter, insn: u64, bindless: bool) void {
    const texture_type = field(insn, 28, 3);
    const mask = field(insn, 31, 4);
    if ((mask & 0xC) != 0 or TYPE_SLOT[texture_type] == 0xFF) {
        unsupported_form(insn);
        return;
    }
    const reg = field(insn, 8, 8);
    const meta = field(insn, 20, 8);
    const handle = if (bindless) x(em, meta) else ir.imm_u32(field(insn, 36, 13) * 4);
    const coordinate = switch (texture_type) {
        0 => fr(em, reg),
        1 => fr(em, reg + 1),
        2 => bin(em, .composite_construct_f32x2, fr(em, reg), fr(em, reg + 1)),
        3 => bin(em, .composite_construct_f32x2, fr(em, reg + 1), fr(em, reg + 2)),
        4, 6 => em.inst(.composite_construct_f32x3, &.{ fr(em, reg), fr(em, reg + 1), fr(em, reg + 2) }),
        else => em.inst(.composite_construct_f32x3, &.{ fr(em, reg + 1), fr(em, reg + 2), fr(em, reg + 3) }),
    };
    const result = em.inst_flags(.image_query_lod, TYPE_SLOT[texture_type], &.{ handle, coordinate });
    var stored: u32 = 0;
    for (0..2) |component| {
        if (((mask >> @intCast(component)) & 1) != 0) {
            const value = bin(em, .composite_extract_f32x4, result, ir.imm_u32(@intCast(component)));
            em.set_reg(field(insn, 0, 8) + stored, bin(em, .shift_left_logical32, un(em, .convert_u32_f32, value), ir.imm_u32(8)));
            stored += 1;
        }
    }
}

// TLD4 / TLD4_b (texture_gather.cpp) without AOFI/PTP offsets.
fn tld4(em: Emitter, insn: u64, bindless: bool) void {
    const texture_type = field(insn, 28, 3);
    const mask = field(insn, 31, 4);
    const component = if (bindless) field(insn, 38, 2) else field(insn, 56, 2);
    const offset_type = if (bindless) field(insn, 36, 2) else field(insn, 54, 2);
    if (TYPE_SLOT[texture_type] == 0xFF or offset_type != 0) {
        unsupported_form(insn);
        return;
    }
    var meta = field(insn, 20, 8);
    var handle: Value = undefined;
    if (bindless) {
        handle = x(em, meta);
        meta += 1;
    } else {
        handle = ir.imm_u32(field(insn, 36, 13) * 4);
    }
    const depth = bit(insn, 50);
    const coordinate = make_coords(em, field(insn, 8, 8), texture_type);
    const flags = TYPE_SLOT[texture_type] | (@as(u32, @intFromBool(depth)) << 8) | (component << 10);
    const result = if (depth)
        em.inst_flags(.image_gather_dref, flags, &.{ handle, coordinate, fr(em, meta) })
    else
        em.inst_flags(.image_gather, flags, &.{ handle, coordinate });
    var stored: u32 = 0;
    for (0..4) |element| {
        if (((mask >> @intCast(element)) & 1) != 0) {
            set_f(em, field(insn, 0, 8) + stored, bin(em, .composite_extract_f32x4, result, ir.imm_u32(@intCast(element))));
            stored += 1;
        }
    }
}

// Address of LDG/STG (load_store_memory.cpp): a 32-bit pointer zero-extended, or a register pair with .E, plus the 24-bit offset.
fn global_address(em: Emitter, insn: u64) ?Value {
    const address_register = field(insn, 8, 8);
    var address: Value = undefined;
    if (!bit(insn, 45)) {
        address = un(em, .convert_u64_u32, x(em, address_register));
    } else {
        if (address_register % 2 != 0 and address_register != ir.REG_ZERO) {
            return null;
        }
        address = un(em, .pack_uint2x32, bin(em, .composite_construct_u32x2, x(em, address_register), x(em, address_register + 1)));
    }
    const raw = field(insn, 20, 24);
    const offset: u64 = if (address_register == ir.REG_ZERO) raw else @bitCast(@as(i64, @as(i24, @bitCast(@as(u24, @intCast(raw))))));
    return bin(em, .i_add64, address, ir.imm_u64(offset));
}

// ATOM / RED (atomic_operations_global_memory.cpp), 32-bit integer sizes. INC and DEC on U32/S32 do nothing in Eden (they load).
fn atomic_global(em: Emitter, insn: u64, is_atom: bool) void {
    const size = if (is_atom) field(insn, 49, 3) else field(insn, 20, 3);
    const atom_op = if (is_atom) field(insn, 52, 4) else field(insn, 23, 3);
    const address_register = field(insn, 8, 8);
    const operand = if (is_atom) field(insn, 20, 8) else field(insn, 0, 8);
    const dest = if (is_atom) field(insn, 0, 8) else ir.REG_ZERO;
    if (size > 1 or atom_op == 9) {
        unsupported_form(insn);
        return;
    }
    var address: Value = undefined;
    if (!bit(insn, 48)) {
        address = un(em, .convert_u64_u32, x(em, address_register));
    } else if (address_register % 2 != 0 and address_register != ir.REG_ZERO) {
        unsupported_form(insn);
        return;
    } else {
        address = un(em, .pack_uint2x32, bin(em, .composite_construct_u32x2, x(em, address_register), x(em, address_register + 1)));
    }
    const raw = field(insn, 28, 20);
    const offset: u64 = if (address_register == ir.REG_ZERO) raw else @bitCast(@as(i64, @as(i20, @bitCast(@as(u20, @intCast(raw))))));
    address = bin(em, .i_add64, address, ir.imm_u64(offset));
    const value = x(em, operand);
    const signed = size == 1;
    const result = switch (atom_op) {
        0 => bin(em, .global_atomic_i_add32, address, value),
        1 => bin(em, if (signed) .global_atomic_s_min32 else .global_atomic_u_min32, address, value),
        2 => bin(em, if (signed) .global_atomic_s_max32 else .global_atomic_u_max32, address, value),
        3, 4 => un(em, .load_global32, address),
        5 => bin(em, .global_atomic_and32, address, value),
        6 => bin(em, .global_atomic_or32, address, value),
        7 => bin(em, .global_atomic_xor32, address, value),
        else => bin(em, .global_atomic_exchange32, address, value),
    };
    em.set_reg(dest, result);
}

fn ldg(em: Emitter, insn: u64) void {
    const address = global_address(em, insn) orelse {
        unsupported_form(insn);
        return;
    };
    const dest = field(insn, 0, 8);
    switch (field(insn, 48, 3)) {
        0 => em.set_reg(dest, un(em, .load_global_u8, address)),
        1 => em.set_reg(dest, un(em, .load_global_s8, address)),
        2 => em.set_reg(dest, un(em, .load_global_u16, address)),
        3 => em.set_reg(dest, un(em, .load_global_s16, address)),
        4 => em.set_reg(dest, un(em, .load_global32, address)),
        5 => {
            if (dest % 2 != 0) {
                unsupported_form(insn);
                return;
            }
            const vector = un(em, .load_global64, address);
            for (0..2) |i| {
                em.set_reg(dest + @as(u32, @intCast(i)), bin(em, .composite_extract_u32x2, vector, ir.imm_u32(@intCast(i))));
            }
        },
        6, 7 => {
            if (dest % 4 != 0) {
                unsupported_form(insn);
                return;
            }
            const vector = un(em, .load_global128, address);
            for (0..4) |i| {
                em.set_reg(dest + @as(u32, @intCast(i)), bin(em, .composite_extract_u32x4, vector, ir.imm_u32(@intCast(i))));
            }
        },
        else => unsupported_form(insn),
    }
}

fn stg(em: Emitter, insn: u64) void {
    const address = global_address(em, insn) orelse {
        unsupported_form(insn);
        return;
    };
    const data = field(insn, 0, 8);
    switch (field(insn, 48, 3)) {
        0 => _ = bin(em, .write_global_u8, address, x(em, data)),
        1 => _ = bin(em, .write_global_s8, address, x(em, data)),
        2 => _ = bin(em, .write_global_u16, address, x(em, data)),
        3 => _ = bin(em, .write_global_s16, address, x(em, data)),
        4 => _ = bin(em, .write_global32, address, x(em, data)),
        5 => {
            if (data % 2 != 0) {
                unsupported_form(insn);
                return;
            }
            _ = bin(em, .write_global64, address, bin(em, .composite_construct_u32x2, x(em, data), x(em, data + 1)));
        },
        6 => {
            if (data % 4 != 0) {
                unsupported_form(insn);
                return;
            }
            _ = bin(em, .write_global128, address, em.inst(.composite_construct_u32x4, &.{ x(em, data), x(em, data + 1), x(em, data + 2), x(em, data + 3) }));
        },
        else => unsupported_form(insn),
    }
}

fn tex(em: Emitter, insn: u64, bindless: bool) void {
    const dest = field(insn, 0, 8);
    const coordinate_register = field(insn, 8, 8);
    const meta = field(insn, 20, 8);
    const texture_type = field(insn, 28, 3);
    const mask = field(insn, 31, 4);
    var handle: Value = undefined;
    var blod: u32 = 0;
    var aoffi = false;
    if (bindless) {
        aoffi = bit(insn, 36);
        blod = field(insn, 37, 3);
        if (meta >= 255) {
            unsupported_form(insn);
            return;
        }
        handle = x(em, meta);
    } else {
        aoffi = bit(insn, 54);
        blod = field(insn, 55, 3);
        handle = ir.imm_u32(field(insn, 36, 13) * 4);
    }
    const lc = bit(insn, if (bindless) 40 else 58);
    const depth = bit(insn, 50);
    if (TYPE_SLOT[texture_type] == 0xFF or aoffi or lc or (blod > 3)) {
        unsupported_form(insn);
        return;
    }
    var next = if (bindless) meta + 1 else meta;
    const lod = if (blod >= 2) fr(em, next) else ir.imm_f32(0.0);
    if (blod >= 2) next += 1;
    const coordinate = make_coords(em, coordinate_register, texture_type);
    const dref: ?Value = if (depth) fr(em, next) else null;
    const result = sample(em, handle, coordinate, blod, lod, TYPE_SLOT[texture_type], dref);
    var stored: u32 = 0;
    for (0..4) |component| {
        if (((mask >> @intCast(component)) & 1) != 0) {
            const value = if (!depth) bin(em, .composite_extract_f32x4, result, ir.imm_u32(@intCast(component))) else if (component < 3) result else ir.imm_f32(1.0);
            set_f(em, dest + stored, value);
            stored = stored + 1;
        }
    }
}

fn texs_sample(em: Emitter, insn: u64) ?Value {
    const handle = ir.imm_u32(field(insn, 36, 13) * 4);
    const a = field(insn, 8, 8);
    const b = field(insn, 20, 8);
    const array = em.inst(.bit_field_u_extract, &.{ x(em, a), ir.imm_u32(0), ir.imm_u32(16) });
    const array_f = un(em, .convert_f32_u32, array);
    const zero = ir.imm_f32(0.0);
    return switch (field(insn, 53, 4)) {
        0 => sample(em, handle, fr(em, a), 1, zero, 0, null),
        1 => sample(em, handle, bin(em, .composite_construct_f32x2, fr(em, a), fr(em, b)), 0, zero, 2, null),
        2 => sample(em, handle, bin(em, .composite_construct_f32x2, fr(em, a), fr(em, b)), 1, zero, 2, null),
        3 => sample(em, handle, bin(em, .composite_construct_f32x2, fr(em, a), fr(em, a + 1)), 3, fr(em, b), 2, null),
        4 => sample(em, handle, bin(em, .composite_construct_f32x2, fr(em, a), fr(em, a + 1)), 0, zero, 2, fr(em, b)),
        5 => sample(em, handle, bin(em, .composite_construct_f32x2, fr(em, a), fr(em, a + 1)), 3, fr(em, b), 2, fr(em, b + 1)),
        6 => sample(em, handle, bin(em, .composite_construct_f32x2, fr(em, a), fr(em, a + 1)), 1, zero, 2, fr(em, b)),
        7 => sample(em, handle, em.inst(.composite_construct_f32x3, &.{ fr(em, a + 1), fr(em, b), array_f }), 0, zero, 3, null),
        8 => sample(em, handle, em.inst(.composite_construct_f32x3, &.{ fr(em, a + 1), fr(em, b), array_f }), 1, zero, 3, null),
        9 => sample(em, handle, em.inst(.composite_construct_f32x3, &.{ fr(em, a + 1), fr(em, b), array_f }), 1, zero, 3, fr(em, b + 1)),
        10 => sample(em, handle, em.inst(.composite_construct_f32x3, &.{ fr(em, a), fr(em, a + 1), fr(em, b) }), 0, zero, 4, null),
        11 => sample(em, handle, em.inst(.composite_construct_f32x3, &.{ fr(em, a), fr(em, a + 1), fr(em, b) }), 1, zero, 4, null),
        12 => sample(em, handle, em.inst(.composite_construct_f32x3, &.{ fr(em, a), fr(em, a + 1), fr(em, b) }), 0, zero, 5, null),
        13 => sample(em, handle, em.inst(.composite_construct_f32x3, &.{ fr(em, a), fr(em, a + 1), fr(em, b) }), 3, fr(em, b + 1), 5, null),
        else => null,
    };
}

// TEXS (texture_fetch_swizzled.cpp): every encoding, F16 and F32 stores. A depth sample is a scalar whose alpha reads as 1.
fn texs(em: Emitter, insn: u64) void {
    const encoding = field(insn, 53, 4);
    const result = texs_sample(em, insn) orelse {
        unsupported_form(insn);
        return;
    };
    swizzled_store(em, insn, result, encoding == 4 or encoding == 5 or encoding == 6 or encoding == 9);
}

fn swizzled_store(em: Emitter, insn: u64, result: Value, depth: bool) void {
    const dest_a = field(insn, 0, 8);
    const dest_b = field(insn, 28, 8);
    const swizzle = field(insn, 50, 3);
    const rg_table = [8]u32{ 1, 2, 4, 8, 3, 9, 10, 12 };
    const rgba_table = [5]u32{ 7, 11, 13, 14, 15 };
    var mask: u32 = 0;
    if (dest_b == 255) {
        mask = rg_table[swizzle];
    } else if (swizzle < 5) {
        mask = rgba_table[swizzle];
    } else {
        unsupported_form(insn);
        return;
    }
    var stored: usize = 0;
    var values: [4]Value = undefined;
    for (0..4) |component| {
        if (((mask >> @intCast(component)) & 1) != 0) {
            values[stored] = if (!depth) bin(em, .composite_extract_f32x4, result, ir.imm_u32(@intCast(component))) else if (component == 3) ir.imm_f32(1.0) else result;
            stored = stored + 1;
        }
    }
    if (bit(insn, 59)) {
        const dests = [4]u32{ dest_a, dest_a + 1, dest_b, dest_b + 1 };
        for (0..stored) |i| {
            set_f(em, dests[i], values[i]);
        }
        return;
    }
    if (stored == 0) {
        return;
    }
    const zero = ir.imm_f32(0.0);
    em.set_reg(dest_a, pack_half(em, values[0], if (stored > 1) values[1] else zero));
    if (stored > 2) {
        em.set_reg(dest_b, pack_half(em, values[2], if (stored > 3) values[3] else zero));
    }
}

// TLDS (texture_load_swizzled.cpp) without AOFI offsets (encodings 4 and 12) and multisample (6).
fn tlds(em: Emitter, insn: u64) void {
    const handle = ir.imm_u32(field(insn, 36, 13) * 4);
    const a = field(insn, 8, 8);
    const b = field(insn, 20, 8);
    var lod = ir.imm_u32(0);
    var slot: u32 = 2;
    var coordinate: Value = undefined;
    switch (field(insn, 53, 4)) {
        0 => {
            slot = 0;
            coordinate = x(em, a);
        },
        1 => {
            slot = 0;
            coordinate = x(em, a);
            lod = x(em, b);
        },
        2 => coordinate = bin(em, .composite_construct_u32x2, x(em, a), x(em, b)),
        5 => {
            coordinate = bin(em, .composite_construct_u32x2, x(em, a), x(em, a + 1));
            lod = x(em, b);
        },
        7 => {
            slot = 4;
            coordinate = em.inst(.composite_construct_u32x3, &.{ x(em, a), x(em, a + 1), x(em, b) });
        },
        8 => {
            slot = 3;
            const array = em.inst(.bit_field_u_extract, &.{ x(em, a), ir.imm_u32(0), ir.imm_u32(16) });
            coordinate = em.inst(.composite_construct_u32x3, &.{ x(em, b), x(em, b + 1), array });
        },
        else => {
            unsupported_form(insn);
            return;
        },
    }
    swizzled_store(em, insn, em.inst_flags(.image_fetch, slot, &.{ handle, coordinate, lod }), false);
}

fn set_predicates(em: Emitter, insn: u64, result: Value) void {
    const other = em.get_pred(field(insn, 39, 3), bit(insn, 42));
    const boolean_op = field(insn, 45, 2);
    em.set_pred(field(insn, 3, 3), combine(em, boolean_op, result, other));
    em.set_pred(field(insn, 0, 3), combine(em, boolean_op, em.logical_not(result), other));
}

fn float_arith(em: Emitter, opcode: maxwell.Opcode, insn: u64) bool {
    const dest = field(insn, 0, 8);
    const a_reg = field(insn, 8, 8);
    const reg39 = field(insn, 39, 8);
    switch (opcode) {
        .fmul_reg, .fmul_cbuf, .fmul_imm => {
            const kind: u32 = if (opcode == .fmul_reg) 0 else if (opcode == .fmul_cbuf) 1 else 2;
            var a = fr(em, a_reg);
            const scale = field(insn, 41, 3);
            if (scale != 0) {
                a = bin(em, .fp_mul32, a, ir.imm_f32(scale_factor(scale)));
            }
            const b = abs_neg(em, float_b(em, kind, insn), false, bit(insn, 48));
            const sat = bit(insn, 50);
            var value = bin(em, .fp_mul32, a, b);
            if (field(insn, 44, 2) == 2 and !sat) {
                const zero = ir.imm_f32(0.0);
                const any_zero = em.logical_or(bin(em, .fp_ord_equal32, a, zero), bin(em, .fp_ord_equal32, b, zero));
                value = em.inst(.select_f32, &.{ any_zero, zero, value });
            }
            set_f(em, dest, saturate(em, value, sat));
        },
        .fadd_reg, .fadd_cbuf, .fadd_imm => {
            const kind: u32 = if (opcode == .fadd_reg) 0 else if (opcode == .fadd_cbuf) 1 else 2;
            const a = abs_neg(em, fr(em, a_reg), bit(insn, 46), bit(insn, 48));
            const b = abs_neg(em, float_b(em, kind, insn), bit(insn, 49), bit(insn, 45));
            set_f(em, dest, saturate(em, bin(em, .fp_add32, a, b), bit(insn, 50)));
        },
        .ffma_cr, .ffma_rc, .ffma_reg, .ffma_imm => {
            var b: Value = undefined;
            var c: Value = undefined;
            if (opcode == .ffma_cr) {
                b = cbuf_value(em, insn, true);
                c = fr(em, reg39);
            } else if (opcode == .ffma_rc) {
                b = fr(em, reg39);
                c = cbuf_value(em, insn, true);
            } else if (opcode == .ffma_reg) {
                b = fr(em, field(insn, 20, 8));
                c = fr(em, reg39);
            } else {
                b = float_imm20(insn);
                c = fr(em, reg39);
            }
            const result = em.inst(.fp_fma32, &.{ fr(em, a_reg), abs_neg(em, b, false, bit(insn, 48)), abs_neg(em, c, false, bit(insn, 49)) });
            set_f(em, dest, saturate(em, result, bit(insn, 50)));
        },
        .fmnmx_reg, .fmnmx_cbuf, .fmnmx_imm => {
            const kind: u32 = if (opcode == .fmnmx_reg) 0 else if (opcode == .fmnmx_cbuf) 1 else 2;
            const a = abs_neg(em, fr(em, a_reg), bit(insn, 46), bit(insn, 48));
            const b = abs_neg(em, float_b(em, kind, insn), bit(insn, 49), bit(insn, 45));
            const smaller = em.get_pred(field(insn, 39, 3), bit(insn, 42));
            set_f(em, dest, em.inst(.select_f32, &.{ smaller, bin(em, .fp_min32, a, b), bin(em, .fp_max32, a, b) }));
        },
        .f2f_reg, .f2f_cbuf, .f2f_imm => {
            const src_size = field(insn, 10, 2);
            const dst_size = field(insn, 8, 2);
            if (src_size == 0 or dst_size == 0 or src_size == 3 or dst_size == 3 or bit(insn, 47)) {
                unsupported_form(insn);
                return true;
            }
            var value: Value = undefined;
            if (opcode == .f2f_imm) {
                value = float_imm20(insn);
            } else {
                const raw = if (opcode == .f2f_reg) x(em, field(insn, 20, 8)) else cbuf_value(em, insn, false);
                value = if (src_size == 1) half_pair(em, raw, if (bit(insn, 41)) 3 else 2)[0] else f32_of(em, raw);
            }
            value = abs_neg(em, value, bit(insn, 49), bit(insn, 45));
            if (src_size == dst_size) {
                value = switch (field(insn, 39, 4) & 0xB) {
                    8 => un(em, .fp_round_even32, value),
                    9 => un(em, .fp_floor32, value),
                    10 => un(em, .fp_ceil32, value),
                    11 => un(em, .fp_trunc32, value),
                    else => value,
                };
            }
            value = saturate(em, value, bit(insn, 50));
            if (dst_size == 1) {
                em.set_reg(dest, pack_half(em, value, ir.imm_f32(0.0)));
            } else {
                set_f(em, dest, value);
            }
        },
        .rro_reg, .rro_cbuf, .rro_imm => {
            const kind: u32 = if (opcode == .rro_reg) 0 else if (opcode == .rro_cbuf) 1 else 2;
            set_f(em, dest, abs_neg(em, float_b(em, kind, insn), bit(insn, 49), bit(insn, 45)));
        },
        .fmul32i => {
            const sat = bit(insn, 55);
            const value = bin(em, .fp_mul32, fr(em, a_reg), float_imm32(insn));
            set_f(em, dest, saturate(em, value, sat));
        },
        .fadd32i => {
            const a = abs_neg(em, fr(em, a_reg), bit(insn, 54), bit(insn, 56));
            const b = abs_neg(em, float_imm32(insn), bit(insn, 57), bit(insn, 53));
            set_f(em, dest, saturate(em, bin(em, .fp_add32, a, b), bit(insn, 55)));
        },
        .ffma32i => {
            const a = abs_neg(em, fr(em, a_reg), false, bit(insn, 56));
            const c = abs_neg(em, fr(em, dest), false, bit(insn, 57));
            set_f(em, dest, saturate(em, em.inst(.fp_fma32, &.{ a, float_imm32(insn), c }), bit(insn, 55)));
        },
        .sel_reg, .sel_cbuf, .sel_imm => {
            const kind: u32 = if (opcode == .sel_reg) 0 else if (opcode == .sel_cbuf) 1 else 2;
            const chosen = em.get_pred(field(insn, 39, 3), bit(insn, 42));
            em.set_reg(dest, em.inst(.select_u32, &.{ chosen, x(em, a_reg), int_b(em, kind, insn) }));
        },
        .mufu => {
            const a = abs_neg(em, fr(em, a_reg), bit(insn, 46), bit(insn, 48));
            const result = switch (field(insn, 20, 4)) {
                0 => un(em, .fp_cos, a),
                1 => un(em, .fp_sin, a),
                2 => un(em, .fp_exp2, a),
                3 => un(em, .fp_log2, a),
                4 => un(em, .fp_recip32, a),
                5 => un(em, .fp_recip_sqrt32, a),
                8 => un(em, .fp_sqrt, a),
                else => {
                    unsupported_form(insn);
                    return true;
                },
            };
            set_f(em, dest, saturate(em, result, bit(insn, 50)));
        },
        else => return false,
    }
    return true;
}

fn compare_forms(em: Emitter, opcode: maxwell.Opcode, insn: u64) bool {
    const dest = field(insn, 0, 8);
    const a_reg = field(insn, 8, 8);
    switch (opcode) {
        .fsetp_reg, .fsetp_cbuf, .fsetp_imm => {
            const kind: u32 = if (opcode == .fsetp_reg) 0 else if (opcode == .fsetp_cbuf) 1 else 2;
            const a = abs_neg(em, fr(em, a_reg), bit(insn, 7), bit(insn, 43));
            const b = abs_neg(em, float_b(em, kind, insn), bit(insn, 44), bit(insn, 6));
            set_predicates(em, insn, compare_float(em, field(insn, 48, 4), a, b));
        },
        .isetp_reg, .isetp_cbuf, .isetp_imm => {
            if (bit(insn, 43)) {
                unsupported_form(insn);
                return true;
            }
            const kind: u32 = if (opcode == .isetp_reg) 0 else if (opcode == .isetp_cbuf) 1 else 2;
            set_predicates(em, insn, compare_int(em, field(insn, 49, 3), x(em, a_reg), int_b(em, kind, insn), bit(insn, 48)));
        },
        .fset_reg, .fset_cbuf, .fset_imm => {
            const kind: u32 = if (opcode == .fset_reg) 0 else if (opcode == .fset_cbuf) 1 else 2;
            const a = abs_neg(em, fr(em, a_reg), bit(insn, 54), bit(insn, 43));
            const b = abs_neg(em, float_b(em, kind, insn), bit(insn, 44), bit(insn, 53));
            const result = compare_float(em, field(insn, 48, 4), a, b);
            const other = em.get_pred(field(insn, 39, 3), bit(insn, 42));
            const passed = combine(em, field(insn, 45, 2), result, other);
            const value = if (bit(insn, 52)) ir.imm_f32(1.0) else ir.imm_f32(@bitCast(@as(u32, 0xFFFFFFFF)));
            set_f(em, dest, em.inst(.select_f32, &.{ passed, value, ir.imm_f32(0.0) }));
        },
        else => return false,
    }
    return true;
}

fn load_attribute(em: Emitter, word: u32) Value {
    return em.inst(.get_attribute, &.{ ir.attribute(word), ir.imm_u32(0) });
}

fn other_forms(em: Emitter, opcode: maxwell.Opcode, insn: u64) bool {
    const dest = field(insn, 0, 8);
    switch (opcode) {
        .mov_reg => em.set_reg(dest, x(em, field(insn, 20, 8))),
        .mov_cbuf => em.set_reg(dest, cbuf_value(em, insn, false)),
        .mov_imm => em.set_reg(dest, int_imm20(insn)),
        .mov32i => em.set_reg(dest, ir.imm_u32(field(insn, 20, 32))),
        .tex, .tex_b => tex(em, insn, opcode == .tex_b),
        .texs => texs(em, insn),
        .ldg => ldg(em, insn),
        .atom => atomic_global(em, insn, true),
        .red => atomic_global(em, insn, false),
        .stg => stg(em, insn),
        .tlds => tlds(em, insn),
        .txq, .txq_b => txq(em, insn, opcode == .txq_b),
        .tmml, .tmml_b => tmml(em, insn, opcode == .tmml_b),
        .tld4, .tld4_b => tld4(em, insn, opcode == .tld4_b),
        .tld, .tld_b => tld(em, insn, opcode == .tld_b),
        .ald => {
            const offset = field(insn, 20, 10);
            for (0..field(insn, 47, 2) + 1) |element| {
                const index: u32 = @intCast(element);
                set_f(em, dest + index, load_attribute(em, offset / 4 + index));
            }
        },
        .ast => {
            const offset = field(insn, 20, 10);
            for (0..field(insn, 47, 2) + 1) |element| {
                const index: u32 = @intCast(element);
                _ = em.inst(.set_attribute, &.{ ir.attribute(offset / 4 + index), fr(em, dest + index), ir.imm_u32(0) });
            }
        },
        .ipa => {
            const attribute = field(insn, 30, 8);
            var value = load_attribute(em, attribute);
            if (attribute >= 32) {
                value = bin(em, .fp_mul32, value, load_attribute(em, 31));
            }
            if (field(insn, 54, 2) == 1) {
                value = bin(em, .fp_mul32, value, fr(em, field(insn, 20, 8)));
            }
            set_f(em, dest, saturate(em, value, bit(insn, 51)));
        },
        else => return false,
    }
    return true;
}

fn imm32(insn: u64) Value {
    return ir.imm_u32(field(insn, 20, 32));
}

fn bitfield_extract(em: Emitter, value: Value, offset: u32, count: u32, signed: bool) Value {
    return em.inst(if (signed) .bit_field_s_extract else .bit_field_u_extract, &.{ value, ir.imm_u32(offset), ir.imm_u32(count) });
}

fn lower_than(em: Emitter, a: Value, b: Value, signed: bool) Value {
    return bin(em, if (signed) .s_less_than else .u_less_than, a, b);
}

fn shift_left(em: Emitter, insn: u64, shift: Value) void {
    if (bit(insn, 43) or bit(insn, 47)) {
        unsupported_form(insn);
        return;
    }
    const base = x(em, field(insn, 8, 8));
    var result: Value = undefined;
    if (bit(insn, 39)) {
        result = bin(em, .shift_left_logical32, base, bin(em, .bitwise_and32, shift, ir.imm_u32(31)));
    } else {
        const is_safe = lower_than(em, shift, ir.imm_u32(32), false);
        result = em.inst(.select_u32, &.{ is_safe, bin(em, .shift_left_logical32, base, shift), ir.imm_u32(0) });
    }
    em.set_reg(field(insn, 0, 8), result);
}

fn shift_right(em: Emitter, insn: u64, shift: Value) void {
    if (bit(insn, 43) or bit(insn, 47) or bit(insn, 40)) {
        unsupported_form(insn);
        return;
    }
    const base = x(em, field(insn, 8, 8));
    const signed = bit(insn, 48);
    const wrapped = bit(insn, 39);
    const safe_shift = if (wrapped) bin(em, .bitwise_and32, shift, ir.imm_u32(31)) else shift;
    var result = bin(em, if (signed) .shift_right_arithmetic32 else .shift_right_logical32, base, safe_shift);
    if (!wrapped) {
        const is_negative = lower_than(em, result, ir.imm_u32(0), true);
        const is_safe = lower_than(em, shift, ir.imm_u32(32), false);
        const clamped = em.inst(.select_u32, &.{ is_negative, ir.imm_u32(0xFFFFFFFF), ir.imm_u32(0) });
        result = em.inst(.select_u32, &.{ is_safe, result, clamped });
    }
    em.set_reg(field(insn, 0, 8), result);
}

fn funnel_shift(em: Emitter, insn: u64, shift: Value, right: bool) void {
    if (bit(insn, 47) or field(insn, 48, 2) != 0 or field(insn, 37, 2) == 1) {
        unsupported_form(insn);
        return;
    }
    const low = x(em, field(insn, 8, 8));
    const high = x(em, field(insn, 39, 8));
    const mode = field(insn, 37, 2);
    const max_shift = ir.imm_u32(if (mode == 0) 32 else 63);
    const safe = if (bit(insn, 50)) bin(em, .bitwise_and32, shift, ir.imm_u32(if (mode == 0) 31 else 62)) else bin(em, .u_min32, shift, max_shift);
    const signed = mode == 3;
    const zero = ir.imm_u32(0);
    const below = lower_than(em, safe, ir.imm_u32(32), false);
    const is_zero = bin(em, .i_equal, safe, zero);
    const inverse = bin(em, .i_sub32, ir.imm_u32(32), safe);
    const over = bin(em, .i_sub32, safe, ir.imm_u32(32));
    var result: Value = undefined;
    if (right) {
        const small = em.inst(.select_u32, &.{ is_zero, low, bin(em, .bitwise_or32, bin(em, .shift_right_logical32, low, safe), bin(em, .shift_left_logical32, high, inverse)) });
        const large_over = em.inst(.select_u32, &.{ lower_than(em, over, ir.imm_u32(32), false), bin(em, if (signed) .shift_right_arithmetic32 else .shift_right_logical32, high, over), if (signed) bin(em, .shift_right_arithmetic32, high, ir.imm_u32(31)) else zero });
        result = em.inst(.select_u32, &.{ below, small, large_over });
    } else {
        const small = em.inst(.select_u32, &.{ is_zero, high, bin(em, .bitwise_or32, bin(em, .shift_left_logical32, high, safe), bin(em, .shift_right_logical32, low, inverse)) });
        const large_over = em.inst(.select_u32, &.{ lower_than(em, over, ir.imm_u32(32), false), bin(em, .shift_left_logical32, low, over), zero });
        result = em.inst(.select_u32, &.{ below, small, large_over });
    }
    em.set_reg(field(insn, 0, 8), result);
}

fn int_add(em: Emitter, insn: u64, source_b: Value, neg_a: bool, po: bool, sat: bool, x_flag: bool) void {
    if (sat or x_flag) {
        unsupported_form(insn);
        return;
    }
    var a = x(em, field(insn, 8, 8));
    if (neg_a) {
        a = un(em, .i_neg32, a);
    }
    var result = bin(em, .i_add32, a, source_b);
    if (po) {
        result = bin(em, .i_add32, result, ir.imm_u32(1));
    }
    em.set_reg(field(insn, 0, 8), result);
}

fn int_add_forms(em: Emitter, insn: u64, source_b: Value) void {
    const po = field(insn, 48, 2) == 3;
    const b = if (!po and bit(insn, 48)) un(em, .i_neg32, source_b) else source_b;
    int_add(em, insn, b, bit(insn, 49), po, bit(insn, 50), bit(insn, 43));
}

fn logic(em: Emitter, insn: u64, source_b: Value, x_flag: bool, inv_a: bool, inv_b: bool, bit_op: u32, with_pred: bool) void {
    if (x_flag) {
        unsupported_form(insn);
        return;
    }
    var a = x(em, field(insn, 8, 8));
    var b = source_b;
    if (inv_a) {
        a = un(em, .bitwise_not32, a);
    }
    if (inv_b) {
        b = un(em, .bitwise_not32, b);
    }
    const result = switch (bit_op) {
        0 => bin(em, .bitwise_and32, a, b),
        1 => bin(em, .bitwise_or32, a, b),
        2 => bin(em, .bitwise_xor32, a, b),
        else => b,
    };
    if (with_pred) {
        const pred_result = switch (field(insn, 44, 2)) {
            0 => ir.imm_u1(false),
            1 => ir.imm_u1(true),
            2 => bin(em, .i_equal, result, ir.imm_u32(0)),
            else => bin(em, .i_not_equal, result, ir.imm_u32(0)),
        };
        em.set_pred(field(insn, 48, 3), pred_result);
    }
    em.set_reg(field(insn, 0, 8), result);
}

fn scaled_add(em: Emitter, insn: u64, source_b: Value, neg_a: bool, neg_b: bool, scale: u32) void {
    var a = x(em, field(insn, 8, 8));
    var b = source_b;
    if (neg_a and neg_b) {
        b = bin(em, .i_add32, b, ir.imm_u32(1));
    } else {
        if (neg_a) {
            a = un(em, .i_neg32, a);
        }
        if (neg_b) {
            b = un(em, .i_neg32, b);
        }
    }
    em.set_reg(field(insn, 0, 8), bin(em, .i_add32, bin(em, .shift_left_logical32, a, ir.imm_u32(scale)), b));
}

fn xmad(em: Emitter, insn: u64, source_b: Value, source_c: Value, select_mode: u32, half_b: u32, psl: bool, mrg: bool, x_flag: bool) void {
    if (x_flag or bit(insn, 47) or select_mode == 3) {
        unsupported_form(insn);
        return;
    }
    const half_a: u32 = if (bit(insn, 53)) 16 else 0;
    const op_a = bitfield_extract(em, x(em, field(insn, 8, 8)), half_a, 16, bit(insn, 48));
    const op_b = bitfield_extract(em, source_b, half_b * 16, 16, bit(insn, 49));
    var product = bin(em, .i_mul32, op_a, op_b);
    if (psl) {
        product = bin(em, .shift_left_logical32, product, ir.imm_u32(16));
    }
    const op_c = switch (select_mode) {
        0 => source_c,
        1 => bitfield_extract(em, source_c, 0, 16, false),
        2 => bitfield_extract(em, source_c, 16, 16, false),
        else => bin(em, .i_add32, bin(em, .shift_left_logical32, source_b, ir.imm_u32(16)), source_c),
    };
    var result = bin(em, .i_add32, product, op_c);
    if (mrg) {
        const low_b = bitfield_extract(em, source_b, 0, 16, false);
        result = em.inst(.bit_field_insert, &.{ result, low_b, ir.imm_u32(16), ir.imm_u32(16) });
    }
    em.set_reg(field(insn, 0, 8), result);
}

fn small_abs(em: Emitter, value: Value, bits: u32) Value {
    const least = ir.imm_u32(@bitCast(-(@as(i32, 1) << @intCast(bits - 1))));
    const mask = bin(em, .shift_right_arithmetic32, value, ir.imm_u32(bits - 1));
    const absolute = bin(em, .bitwise_xor32, bin(em, .i_add32, value, mask), mask);
    return em.inst(.select_u32, &.{ bin(em, .i_equal, value, least), value, absolute });
}

fn int_to_float(em: Emitter, insn: u64, source: Value) void {
    const float_format = field(insn, 8, 2);
    const int_format = field(insn, 10, 2);
    const signed = bit(insn, 13);
    const selector = field(insn, 41, 2);
    const absolute = bit(insn, 49);
    if (bit(insn, 47) or int_format == 3 or (float_format != 1 and float_format != 2)) {
        unsupported_form(insn);
        return;
    }
    var value = source;
    var bits: u32 = 32;
    switch (int_format) {
        0 => {
            value = bitfield_extract(em, value, selector * 8, 8, signed);
            if (absolute) {
                value = small_abs(em, value, 8);
            }
            bits = 8;
        },
        1 => {
            if (selector == 1 or selector == 3) {
                unsupported_form(insn);
                return;
            }
            value = bitfield_extract(em, value, selector * 8, 16, signed);
            if (absolute) {
                value = small_abs(em, value, 16);
            }
            bits = 16;
        },
        else => {
            if (selector != 0) {
                unsupported_form(insn);
                return;
            }
            if (absolute and signed) {
                value = un(em, .i_abs32, value);
            }
        },
    }
    var result = un(em, if (signed) .convert_f32_s32 else .convert_f32_u32, value);
    if (bit(insn, 45)) {
        if (absolute or !signed) {
            result = un(em, .fp_neg32, result);
        } else {
            const least = ir.imm_u32(@bitCast(-(@as(i32, 1) << @intCast(bits - 1))));
            result = em.inst(.select_f32, &.{ bin(em, .i_equal, value, least), result, un(em, .fp_neg32, result) });
        }
    }
    if (float_format == 1) {
        em.set_reg(field(insn, 0, 8), pack_half(em, result, ir.imm_f32(0.0)));
    } else {
        set_f(em, field(insn, 0, 8), result);
    }
}

fn load_constant(em: Emitter, insn: u64) void {
    const mode = field(insn, 44, 2);
    const size = field(insn, 48, 3);
    if (mode != 0 or size != 4) {
        unsupported_form(insn);
        return;
    }
    const raw = field(insn, 20, 16);
    const offset: u32 = if ((raw & 0x8000) != 0) raw | 0xFFFF0000 else raw;
    const address = bin(em, .i_add32, x(em, field(insn, 8, 8)), ir.imm_u32(offset));
    em.set_reg(field(insn, 0, 8), em.inst(.get_cbuf_u32, &.{ ir.imm_u32(field(insn, 36, 5)), address }));
}

fn special_register(em: Emitter, insn: u64) void {
    const value: u32 = switch (field(insn, 20, 8)) {
        30, 31 => 0x3F800000,
        0, 17, 19, 33, 34, 35, 37, 38, 39 => 0,
        else => {
            unsupported_form(insn);
            return;
        },
    };
    em.set_reg(field(insn, 0, 8), ir.imm_u32(value));
}

fn integer_forms(em: Emitter, opcode: maxwell.Opcode, insn: u64) bool {
    switch (opcode) {
        .shl_reg => shift_left(em, insn, x(em, field(insn, 20, 8))),
        .shl_cbuf => shift_left(em, insn, cbuf_value(em, insn, false)),
        .shl_imm => shift_left(em, insn, int_imm20(insn)),
        .shr_reg => shift_right(em, insn, x(em, field(insn, 20, 8))),
        .shr_cbuf => shift_right(em, insn, cbuf_value(em, insn, false)),
        .shr_imm => shift_right(em, insn, int_imm20(insn)),
        .shf_l_reg => funnel_shift(em, insn, x(em, field(insn, 20, 8)), false),
        .shf_l_imm => funnel_shift(em, insn, int_imm20(insn), false),
        .shf_r_reg => funnel_shift(em, insn, x(em, field(insn, 20, 8)), true),
        .shf_r_imm => funnel_shift(em, insn, int_imm20(insn), true),
        .iadd_reg => int_add_forms(em, insn, x(em, field(insn, 20, 8))),
        .iadd_cbuf => int_add_forms(em, insn, cbuf_value(em, insn, false)),
        .iadd_imm => int_add_forms(em, insn, int_imm20(insn)),
        .iadd32i => {
            const po = field(insn, 55, 2) == 3;
            int_add(em, insn, imm32(insn), !po and bit(insn, 56), po, bit(insn, 54), bit(insn, 53));
        },
        .lop_reg => logic(em, insn, x(em, field(insn, 20, 8)), bit(insn, 43), bit(insn, 39), bit(insn, 40), field(insn, 41, 2), true),
        .lop_cbuf => logic(em, insn, cbuf_value(em, insn, false), bit(insn, 43), bit(insn, 39), bit(insn, 40), field(insn, 41, 2), true),
        .lop_imm => logic(em, insn, int_imm20(insn), bit(insn, 43), bit(insn, 39), bit(insn, 40), field(insn, 41, 2), true),
        .lop32i => logic(em, insn, imm32(insn), bit(insn, 57), bit(insn, 55), bit(insn, 56), field(insn, 53, 2), false),
        .iscadd_reg => scaled_add(em, insn, x(em, field(insn, 20, 8)), bit(insn, 49), bit(insn, 48), field(insn, 39, 5)),
        .iscadd_cbuf => scaled_add(em, insn, cbuf_value(em, insn, false), bit(insn, 49), bit(insn, 48), field(insn, 39, 5)),
        .iscadd_imm => scaled_add(em, insn, int_imm20(insn), bit(insn, 49), bit(insn, 48), field(insn, 39, 5)),
        .iscadd32i => scaled_add(em, insn, imm32(insn), false, false, field(insn, 53, 5)),
        .xmad_reg => xmad(em, insn, x(em, field(insn, 20, 8)), x(em, field(insn, 39, 8)), field(insn, 50, 3), field(insn, 35, 1), bit(insn, 36), bit(insn, 37), bit(insn, 38)),
        .xmad_rc => xmad(em, insn, x(em, field(insn, 39, 8)), cbuf_value(em, insn, false), field(insn, 50, 2), field(insn, 52, 1), false, false, bit(insn, 54)),
        .xmad_cr => xmad(em, insn, cbuf_value(em, insn, false), x(em, field(insn, 39, 8)), field(insn, 50, 2), field(insn, 52, 1), bit(insn, 55), bit(insn, 56), bit(insn, 54)),
        .xmad_imm => xmad(em, insn, ir.imm_u32(field(insn, 20, 16)), x(em, field(insn, 39, 8)), field(insn, 50, 3), 0, bit(insn, 36), bit(insn, 37), bit(insn, 38)),
        .i2f_reg => int_to_float(em, insn, x(em, field(insn, 20, 8))),
        .i2f_cbuf => int_to_float(em, insn, cbuf_value(em, insn, false)),
        .i2f_imm => int_to_float(em, insn, int_imm20(insn)),
        .ldc => load_constant(em, insn),
        .s2r => special_register(em, insn),
        else => return false,
    }
    return true;
}

fn instruction(em: Emitter, insn: u64) void {
    if (maxwell.decode(insn)) |opcode| {
        dispatch(em, opcode, insn);
    } else {
        unsupported_form(insn);
    }
}

fn dispatch(em: Emitter, opcode: maxwell.Opcode, insn: u64) void {
    switch (opcode) {
        .nop, .ssy, .sync, .pbk, .brk, .bra, .membar, .depbar, .kil => return,
        .exit => {
            if (stage == STAGE_FRAGMENT) {
                exit_fragment(em);
            }
            return;
        },
        else => {},
    }
    if (!float_arith(em, opcode, insn) and !compare_forms(em, opcode, insn) and !other_forms(em, opcode, insn) and !integer_forms(em, opcode, insn) and !half_arith(em, opcode, insn)) {
        unsupported_form(insn);
    }
}

pub fn translate_block(block: u32, begin: u32, end: u32) void {
    const em: Emitter = .{ .block = block };
    var offset = begin;
    for (0..4096) |_| {
        if (offset >= end) {
            break;
        }
        const index = offset / 8;
        if (index < program.len and index % 4 != 0) {
            instruction(em, program[index]);
        }
        offset = offset + 8;
    }
}
