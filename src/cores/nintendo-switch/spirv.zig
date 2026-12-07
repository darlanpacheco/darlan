const ir = @import("ir.zig");
const structured = @import("structured.zig");
const passes = @import("passes.zig");
const shader = @import("shader.zig");
const vk = @import("vk.zig");

const NONE = ir.NONE;
const Value = ir.Value;
const Info = shader.Info;

const GLSL_ROUND_EVEN: u32 = 2;
const GLSL_TRUNC: u32 = 3;
const GLSL_FABS: u32 = 4;
const GLSL_FLOOR: u32 = 8;
const GLSL_CEIL: u32 = 9;
const GLSL_SIN: u32 = 13;
const GLSL_COS: u32 = 14;
const GLSL_EXP2: u32 = 29;
const GLSL_LOG2: u32 = 30;
const GLSL_SQRT: u32 = 31;
const GLSL_RSQRT: u32 = 32;
const GLSL_FMIN: u32 = 37;
const GLSL_FMAX: u32 = 40;
const GLSL_FCLAMP: u32 = 43;
const GLSL_FMA: u32 = 50;
const GLSL_PACK_HALF: u32 = 58;
const GLSL_UNPACK_HALF: u32 = 62;

const SC_UNIFORM_CONSTANT: u32 = 0;
const SC_INPUT: u32 = 1;
const SC_UNIFORM: u32 = 2;
const SC_OUTPUT: u32 = 3;
const SC_PUSH_CONSTANT: u32 = 9;
const SC_FUNCTION: u32 = 7;

const CBUF_VECTORS: u32 = 4096;
const MAX_CONSTANTS: usize = 1024;

const Words = struct {
    data: []u32,
    len: usize = 0,

    fn put(self: *Words, code: u32, operands: []const u32) void {
        self.data[self.len] = ((@as(u32, @intCast(operands.len)) + 1) << 16) | code;
        for (operands, 0..) |value, i| {
            self.data[self.len + 1 + i] = value;
        }
        self.len = self.len + operands.len + 1;
    }
};

var decor_store: [4096]u32 = undefined;
var decl_store: [16384]u32 = undefined;
var vars_store: [1024]u32 = undefined;
var body_store: [1 << 17]u32 = undefined;
var inst_ids: [ir.MAX_INSTRUCTIONS]u32 = undefined;
var block_labels: [ir.MAX_BLOCKS]u32 = undefined;

const Const = struct { value: u32, id: u32, float: bool };

var decor: Words = undefined;
var decl: Words = undefined;
var vars: Words = undefined;
var body: Words = undefined;
var next_id: u32 = 1;
var stage: u32 = 0;
var info: Info = .{};
var interface: [96]u32 = undefined;
var interface_count: usize = 0;
var consts: [MAX_CONSTANTS]Const = undefined;
var const_count: usize = 0;
var t_void: u32 = 0;
var t_bool: u32 = 0;
var t_u32: u32 = 0;
var t_f32: u32 = 0;
var t_v2: u32 = 0;
var t_v3: u32 = 0;
var t_uv2: u32 = 0;
var t_uv3: u32 = 0;
var t_uv4: u32 = 0;
var t_v4: u32 = 0;
var t_fn: u32 = 0;
var p_fn_bool: u32 = 0;
var p_unif_u32: u32 = 0;
var p_in_v4: u32 = 0;
var p_out_v4: u32 = 0;
var p_in_f32: u32 = 0;
var p_out_f32: u32 = 0;
var cube_array_used: bool = false;
var sampled_types: [14]u32 = undefined;
var sampled_pointers: [14]u32 = undefined;
var image_types: [14]u32 = undefined;
var c_true: u32 = 0;
var c_false: u32 = 0;
var glsl: u32 = 0;
var render_area_var: u32 = 0;
var layer_var: u32 = 0;
var viewport_index_var: u32 = 0;
var point_size_var: u32 = 0;
var layer_used: bool = false;
var cbufs: [18]u32 = undefined;
var storages: [16]u32 = undefined;
var inputs: [32]u32 = undefined;
var outputs: [32]u32 = undefined;
var frag_outputs: [8]u32 = undefined;
var textures: [shader.MAX_TEXTURES]u32 = undefined;
var position_out: u32 = 0;
var frag_coord: u32 = 0;
var killed: u32 = 0;
var open: bool = false;

fn id() u32 {
    const value = next_id;
    next_id = next_id + 1;
    return value;
}

fn declare(code: u32, operands: []const u32) u32 {
    const result = id();
    var all: [10]u32 = undefined;
    all[0] = result;
    for (operands, 0..) |value, i| {
        all[1 + i] = value;
    }
    decl.put(code, all[0 .. operands.len + 1]);
    return result;
}

fn constant(value: u32, float: bool) u32 {
    for (0..const_count) |i| {
        if (consts[i].value == value and consts[i].float == float) {
            return consts[i].id;
        }
    }
    const result = id();
    decl.put(43, &.{ if (float) t_f32 else t_u32, result, value });
    if (const_count < MAX_CONSTANTS) {
        consts[const_count] = .{ .value = value, .id = result, .float = float };
        const_count = const_count + 1;
    }
    return result;
}

fn u(value: u32) u32 {
    return constant(value, false);
}

fn f(value: f32) u32 {
    return constant(@bitCast(value), true);
}

fn pointer(class: u32, element: u32) u32 {
    return declare(32, &.{ class, element });
}

fn setup() void {
    glsl = id();
    t_void = declare(19, &.{});
    t_bool = declare(20, &.{});
    t_u32 = declare(21, &.{ 32, 0 });
    t_f32 = declare(22, &.{32});
    t_v2 = declare(23, &.{ t_f32, 2 });
    t_v3 = declare(23, &.{ t_f32, 3 });
    t_uv2 = declare(23, &.{ t_u32, 2 });
    t_uv3 = declare(23, &.{ t_u32, 3 });
    t_uv4 = declare(23, &.{ t_u32, 4 });
    t_v4 = declare(23, &.{ t_f32, 4 });
    t_fn = declare(33, &.{t_void});
    c_true = id();
    decl.put(41, &.{ t_bool, c_true });
    c_false = id();
    decl.put(42, &.{ t_bool, c_false });
    p_fn_bool = pointer(SC_FUNCTION, t_bool);
    p_unif_u32 = pointer(SC_UNIFORM, t_u32);
    p_in_v4 = pointer(SC_INPUT, t_v4);
    p_out_v4 = pointer(SC_OUTPUT, t_v4);
    p_in_f32 = pointer(SC_INPUT, t_f32);
    p_out_f32 = pointer(SC_OUTPUT, t_f32);
    sampled_types = @splat(0);
    cube_array_used = false;
    image_types = @splat(0);
}

fn global(class: u32, pointer_type: u32) u32 {
    const result = id();
    decl.put(59, &.{ pointer_type, result, class });
    if ((class == SC_INPUT or class == SC_OUTPUT) and interface_count < interface.len) {
        interface[interface_count] = result;
        interface_count = interface_count + 1;
    }
    return result;
}

fn op(code: u32, result_type: u32, operands: []const u32) u32 {
    const result = id();
    op_id(code, result_type, result, operands);
    return result;
}

fn op_id(code: u32, result_type: u32, result: u32, operands: []const u32) void {
    var all: [14]u32 = undefined;
    all[0] = result_type;
    all[1] = result;
    for (operands, 0..) |value, i| {
        all[2 + i] = value;
    }
    body.put(code, all[0 .. operands.len + 2]);
}

fn ext_id(function: u32, result_type: u32, result: u32, operands: []const u32) void {
    var all: [8]u32 = undefined;
    all[0] = glsl;
    all[1] = function;
    for (operands, 0..) |value, i| {
        all[2 + i] = value;
    }
    op_id(12, result_type, result, all[0 .. operands.len + 2]);
}

fn ext(function: u32, operands: []const u32) u32 {
    const result = id();
    ext_id(function, t_f32, result, operands);
    return result;
}

fn input_var(location: u32) u32 {
    if (inputs[location] == 0) {
        const variable = global(SC_INPUT, p_in_v4);
        decor.put(71, &.{ variable, 30, location });
        inputs[location] = variable;
        info.input_mask = info.input_mask | (@as(u64, 1) << @intCast(location));
    }
    return inputs[location];
}

fn output_var(location: u32) u32 {
    if (outputs[location] == 0) {
        const variable = global(SC_OUTPUT, p_out_v4);
        decor.put(71, &.{ variable, 30, location });
        outputs[location] = variable;
        info.output_mask = info.output_mask | (@as(u64, 1) << @intCast(location));
    }
    return outputs[location];
}

fn frag_output_var(target: u32) u32 {
    if (frag_outputs[target] == 0) {
        const variable = global(SC_OUTPUT, p_out_v4);
        decor.put(71, &.{ variable, 30, target });
        frag_outputs[target] = variable;
    }
    return frag_outputs[target];
}

fn builtin_var(slot: *u32, class: u32, pointer_type: u32, builtin: u32) u32 {
    if (slot.* == 0) {
        slot.* = global(class, pointer_type);
        decor.put(71, &.{ slot.*, 11, builtin });
    }
    return slot.*;
}

// Image type of a view slot (SLOT_1D..SLOT_ARRAY_CUBE) as DefineTextures of Eden: dimension, depth and arrayed.
fn sampled_type(kind: u32) u32 {
    const slot = kind & 0xFF;
    const depth: u32 = (kind >> 8) & 1;
    const index = slot * 2 + depth;
    if (sampled_types[index] == 0) {
        const dim: u32 = switch (slot) {
            0, 1 => 0,
            2, 3 => 1,
            4 => 2,
            else => 3,
        };
        const arrayed: u32 = if (slot == 1 or slot == 3 or slot == 6) 1 else 0;
        cube_array_used = cube_array_used or slot == 6;
        const image = declare(25, &.{ t_f32, dim, depth, arrayed, 0, 1, 0 });
        image_types[index] = image;
        sampled_types[index] = declare(27, &.{image});
        sampled_pointers[index] = pointer(SC_UNIFORM_CONSTANT, sampled_types[index]);
    }
    return sampled_types[index];
}

fn texture_var(key: u32, kind: u32) u32 {
    for (0..info.texture_count) |i| {
        if (info.texture_offsets[i] == key and info.texture_types[i] == (kind & 0x1FF)) {
            return textures[i];
        }
    }
    const slot = info.texture_count;
    if (slot == shader.MAX_TEXTURES) {
        return textures[0];
    }
    _ = sampled_type(kind);
    const variable = global(SC_UNIFORM_CONSTANT, sampled_pointers[(kind & 0xFF) * 2 + ((kind >> 8) & 1)]);
    decor.put(71, &.{ variable, 34, if (stage == shader.STAGE_VERTEX) 0 else 1 });
    decor.put(71, &.{ variable, 33, 32 + @as(u32, @intCast(slot)) });
    textures[slot] = variable;
    info.texture_offsets[slot] = key;
    info.texture_types[slot] = kind & 0x1FF;
    info.texture_count = @intCast(slot + 1);
    return variable;
}

// Storage buffer binding as DefineStorageBuffers of Eden: a block with one runtime array of uint at binding STORAGE_BINDING + index.
pub const STORAGE_BINDING: u32 = 64;

fn storage_var(buffer: u32) u32 {
    if (storages[buffer] == 0) {
        const array = declare(29, &.{t_u32});
        const block = declare(30, &.{array});
        decor.put(71, &.{ array, 6, 4 });
        decor.put(71, &.{ block, 3 });
        decor.put(72, &.{ block, 0, 35, 0 });
        const variable = global(SC_UNIFORM, pointer(SC_UNIFORM, block));
        decor.put(71, &.{ variable, 34, if (stage == shader.STAGE_VERTEX) 0 else 1 });
        decor.put(71, &.{ variable, 33, STORAGE_BINDING + buffer });
        storages[buffer] = variable;
    }
    return storages[buffer];
}

fn storage_word(buffer: u32, word_index: u32) u32 {
    return op(65, p_unif_u32, &.{ storage_var(buffer), u(0), word_index });
}

fn storage_load_word(buffer: u32, offset: u32, word: u32) u32 {
    const index = op(194, t_u32, &.{ offset, u(2) });
    const address = if (word == 0) index else op(128, t_u32, &.{ index, u(word) });
    return op(61, t_u32, &.{storage_word(buffer, address)});
}

fn storage_store_word(buffer: u32, offset: u32, word: u32, value: u32) void {
    const index = op(194, t_u32, &.{ offset, u(2) });
    const address = if (word == 0) index else op(128, t_u32, &.{ index, u(word) });
    body.put(62, &.{ storage_word(buffer, address), value });
}

// Bit position of a sub-word access inside its 32-bit word.
fn storage_bit(offset: u32, bits: u32) u32 {
    if (bits == 8) {
        return op(196, t_u32, &.{ op(199, t_u32, &.{ offset, u(3) }), u(3) });
    }
    return op(196, t_u32, &.{ op(199, t_u32, &.{ op(194, t_u32, &.{ offset, u(1) }), u(1) }), u(4) });
}

fn cbuf_dynamic(binding: u32, offset: u32) u32 {
    _ = cbuf_word(binding, 0);
    const vector = op(194, t_u32, &.{ offset, u(4) });
    const component = op(199, t_u32, &.{ op(194, t_u32, &.{ offset, u(2) }), u(3) });
    const slot = op(65, p_unif_u32, &.{ cbufs[binding], u(0), vector, component });
    return op(61, t_u32, &.{slot});
}

fn cbuf_word(binding: u32, byte_offset: u32) u32 {
    if (cbufs[binding] == 0) {
        const vector = declare(23, &.{ t_u32, 4 });
        const array = declare(28, &.{ vector, u(CBUF_VECTORS) });
        const block = declare(30, &.{array});
        decor.put(71, &.{ array, 6, 16 });
        decor.put(71, &.{ block, 2 });
        decor.put(72, &.{ block, 0, 35, 0 });
        const variable = global(SC_UNIFORM, pointer(SC_UNIFORM, block));
        decor.put(71, &.{ variable, 34, if (stage == shader.STAGE_VERTEX) 0 else 1 });
        decor.put(71, &.{ variable, 33, binding });
        cbufs[binding] = variable;
        info.cbuf_mask = info.cbuf_mask | (@as(u32, 1) << @intCast(binding));
    }
    const slot = op(65, p_unif_u32, &.{ cbufs[binding], u(0), u(byte_offset / 16), u((byte_offset / 4) % 4) });
    return op(61, t_u32, &.{slot});
}

fn type_id(kind: ir.Type) u32 {
    return switch (kind) {
        .u1 => t_bool,
        .u32 => t_u32,
        .f32 => t_f32,
        .f32x2 => t_v2,
        .f32x3 => t_v3,
        .u32x2 => t_uv2,
        .u32x3 => t_uv3,
        .u32x4 => t_uv4,
        .f32x4 => t_v4,
        else => t_u32,
    };
}

fn zero_of(kind: ir.Type) u32 {
    return switch (kind) {
        .u1 => c_false,
        .f32 => f(0.0),
        .f32x2 => op(80, t_v2, &.{ f(0.0), f(0.0) }),
        .f32x4 => op(80, t_v4, &.{ f(0.0), f(0.0), f(0.0), f(0.0) }),
        else => u(0),
    };
}

fn value_id(value: Value) u32 {
    return switch (value.kind) {
        .inst => inst_ids[value.inst_index()],
        .imm_u32 => u(value.u32_bits()),
        .imm_f32 => constant(value.u32_bits(), true),
        .imm_u1 => if (value.u1_value()) c_true else c_false,
        else => u(0),
    };
}

fn inst_type(index: u32) u32 {
    const inst = &ir.insts[index];
    if (inst.opcode == .phi) {
        return if (inst.flags == passes.PHI_U1) t_bool else t_u32;
    }
    return type_id(ir.value_type(ir.inst_value(index)));
}

fn texture_key(handle: Value) ?u32 {
    if (handle.kind == .imm_u32) {
        return handle.u32_bits();
    }
    if (handle.is_inst()) {
        const source = &ir.insts[handle.inst_index()];
        if (source.opcode == .get_cbuf_u32 and source.args[0].kind == .imm_u32 and source.args[1].kind == .imm_u32) {
            return 0x80000000 | (source.args[0].u32_bits() << 16) | source.args[1].u32_bits();
        }
    }
    return null;
}

fn simple_code(opcode: ir.Opcode) u32 {
    return switch (opcode) {
        .fp_add32 => 129,
        .fp_mul32 => 133,
        .i_add32 => 128,
        .i_sub32 => 130,
        .i_mul32 => 132,
        .shift_left_logical32 => 196,
        .shift_right_logical32 => 194,
        .shift_right_arithmetic32 => 195,
        .bitwise_or32 => 197,
        .bitwise_xor32 => 198,
        .bitwise_and32 => 199,
        .logical_or => 166,
        .logical_and => 167,
        .logical_xor => 165,
        .i_equal => 170,
        .i_not_equal => 171,
        .u_greater_than => 172,
        .s_greater_than => 173,
        .u_greater_than_equal => 174,
        .s_greater_than_equal => 175,
        .u_less_than => 176,
        .s_less_than => 177,
        .u_less_than_equal => 178,
        .s_less_than_equal => 179,
        .fp_ord_equal32 => 180,
        .fp_unord_equal32 => 181,
        .fp_ord_not_equal32 => 182,
        .fp_unord_not_equal32 => 183,
        .fp_ord_less_than32 => 184,
        .fp_unord_less_than32 => 185,
        .fp_ord_greater_than32 => 186,
        .fp_unord_greater_than32 => 187,
        .fp_ord_less_than_equal32 => 188,
        .fp_unord_less_than_equal32 => 189,
        .fp_ord_greater_than_equal32 => 190,
        .fp_unord_greater_than_equal32 => 191,
        else => 0,
    };
}

fn glsl_code(opcode: ir.Opcode) u32 {
    return switch (opcode) {
        .fp_abs32 => GLSL_FABS,
        .fp_floor32 => GLSL_FLOOR,
        .fp_ceil32 => GLSL_CEIL,
        .fp_trunc32 => GLSL_TRUNC,
        .fp_round_even32 => GLSL_ROUND_EVEN,
        .fp_sin => GLSL_SIN,
        .fp_cos => GLSL_COS,
        .fp_exp2 => GLSL_EXP2,
        .fp_log2 => GLSL_LOG2,
        .fp_sqrt => GLSL_SQRT,
        .fp_recip_sqrt32 => GLSL_RSQRT,
        .fp_min32 => GLSL_FMIN,
        .fp_max32 => GLSL_FMAX,
        .fp_fma32 => GLSL_FMA,
        else => 0,
    };
}

fn unsupported_inst(index: u32) void {
    info.unsupported = info.unsupported + 1;
    const kind = ir.value_type(ir.inst_value(index));
    if (kind != .void) {
        op_id(83, type_id(kind), inst_ids[index], &.{zero_of(kind)});
    }
}

fn attribute_pointer(word: u32, output: bool) u32 {
    if (word >= 32 and word < 32 + 4 * 32) {
        const variable = if (output) output_var((word - 32) / 4) else input_var((word - 32) / 4);
        return op(65, if (output) p_out_f32 else p_in_f32, &.{ variable, u((word - 32) % 4) });
    }
    if (word >= 28 and word < 32) {
        if (output) {
            return op(65, p_out_f32, &.{ builtin_var(&position_out, SC_OUTPUT, p_out_v4, 0), u(word - 28) });
        }
        if (stage == shader.STAGE_FRAGMENT) {
            return op(65, p_in_f32, &.{ builtin_var(&frag_coord, SC_INPUT, p_in_v4, 15), u(word - 28) });
        }
    }
    if (output and stage == shader.STAGE_VERTEX) {
        switch (word) {
            25 => if (vk.features & vk.FEATURE_SHADER_LAYER != 0) {
                layer_used = true;
                return builtin_var(&layer_var, SC_OUTPUT, pointer(SC_OUTPUT, t_u32), 9);
            },
            26 => if (vk.features & vk.FEATURE_SHADER_LAYER != 0) {
                layer_used = true;
                return builtin_var(&viewport_index_var, SC_OUTPUT, pointer(SC_OUTPUT, t_u32), 10);
            },
            27 => return builtin_var(&point_size_var, SC_OUTPUT, p_out_f32, 1),
            else => {},
        }
    }
    return 0;
}

fn emit_epilogue() void {
    if (stage == shader.STAGE_VERTEX and position_out != 0) {
        const z_slot = op(65, p_out_f32, &.{ position_out, u(2) });
        const w_slot = op(65, p_out_f32, &.{ position_out, u(3) });
        const z = op(61, t_f32, &.{z_slot});
        const w = op(61, t_f32, &.{w_slot});
        const mapped = op(133, t_f32, &.{ op(129, t_f32, &.{ z, w }), f(0.5) });
        body.put(62, &.{ z_slot, mapped });
    }
    if (killed != 0) {
        const flag = op(61, t_bool, &.{killed});
        const kill_label = id();
        const merge = id();
        body.put(247, &.{ merge, 0 });
        body.put(250, &.{ flag, kill_label, merge });
        body.put(248, &.{kill_label});
        body.put(252, &.{});
        body.put(248, &.{merge});
    }
}

fn emit_inst(index: u32) void {
    const inst = &ir.insts[index];
    const out = inst_ids[index];
    const kind = inst_type(index);
    const a = value_id(inst.args[0]);
    const b = value_id(inst.args[1]);
    const c = value_id(inst.args[2]);
    switch (inst.opcode) {
        .phi => {
            var operands: [2 * ir.MAX_NEIGHBORS + 2]u32 = undefined;
            var count: usize = 0;
            operands[0] = kind;
            operands[1] = out;
            count = 2;
            var node = inst.phi_first;
            for (0..ir.MAX_NEIGHBORS) |_| {
                if (node == NONE) {
                    break;
                }
                operands[count] = value_id(ir.phi_value(node));
                operands[count + 1] = block_labels[ir.phi_operands[node].block];
                count = count + 2;
                node = ir.phi_operands[node].next;
            }
            body.put(245, operands[0..count]);
        },
        .prologue, .condition_ref => {
            if (inst.opcode == .condition_ref) {
                op_id(83, t_bool, out, &.{a});
            }
        },
        .epilogue => emit_epilogue(),
        .demote_to_helper_invocation => {
            if (killed != 0) {
                body.put(62, &.{ killed, c_true });
            }
        },
        .bit_cast_f32_u32 => op_id(124, t_f32, out, &.{a}),
        .bit_cast_u32_f32 => op_id(124, t_u32, out, &.{a}),
        .fp_neg32 => op_id(127, t_f32, out, &.{a}),
        .fp_saturate32 => ext_id(GLSL_FCLAMP, t_f32, out, &.{ a, f(0.0), f(1.0) }),
        .fp_recip32 => op_id(136, t_f32, out, &.{ f(1.0), a }),
        .fp_is_nan32 => op_id(156, t_bool, out, &.{a}),
        .logical_not => op_id(168, t_bool, out, &.{a}),
        .select_u32, .select_f32, .select_u1 => op_id(169, kind, out, &.{ a, b, c }),
        .pack_half2x16 => ext_id(GLSL_PACK_HALF, t_u32, out, &.{a}),
        .unpack_half2x16 => ext_id(GLSL_UNPACK_HALF, t_v2, out, &.{a}),
        .composite_construct_f32x2 => op_id(80, t_v2, out, &.{ a, b }),
        .i_neg32 => op_id(126, t_u32, out, &.{a}),
        .bitwise_not32 => op_id(200, t_u32, out, &.{a}),
        .i_abs32 => ext_id(5, t_u32, out, &.{a}),
        .convert_u32_f32 => op_id(109, t_u32, out, &.{a}),
        .convert_f32_s32 => op_id(111, t_f32, out, &.{a}),
        .convert_f32_u32 => op_id(112, t_f32, out, &.{a}),
        .u_min32 => ext_id(38, t_u32, out, &.{ a, b }),
        .bit_field_u_extract => op_id(203, t_u32, out, &.{ a, b, c }),
        .bit_field_s_extract => op_id(202, t_u32, out, &.{ a, b, c }),
        .bit_field_insert => op_id(201, t_u32, out, &.{ a, b, c, value_id(inst.args[3]) }),
        .composite_extract_f32x2, .composite_extract_f32x4 => op_id(81, t_f32, out, &.{ a, inst.args[1].u32_bits() }),
        .get_cbuf_u32, .get_cbuf_f32 => {
            if (inst.args[0].kind != .imm_u32 or inst.args[0].u32_bits() >= 18) {
                unsupported_inst(index);
                return;
            }
            const word = if (inst.args[1].kind == .imm_u32) cbuf_word(inst.args[0].u32_bits(), inst.args[1].u32_bits()) else cbuf_dynamic(inst.args[0].u32_bits(), b);
            if (inst.opcode == .get_cbuf_f32) {
                op_id(124, t_f32, out, &.{word});
            } else {
                op_id(83, t_u32, out, &.{word});
            }
        },
        .render_area => {
            if (render_area_var == 0) {
                const block = declare(30, &.{t_v4});
                decor.put(71, &.{ block, 2 });
                decor.put(72, &.{ block, 0, 35, 0 });
                render_area_var = global(SC_PUSH_CONSTANT, pointer(SC_PUSH_CONSTANT, block));
            }
            const member = op(65, pointer(SC_PUSH_CONSTANT, t_v4), &.{ render_area_var, u(0) });
            op_id(61, t_v4, out, &.{member});
        },
        .get_attribute => {
            const slot = attribute_pointer(@intCast(inst.args[0].data), false);
            if (slot == 0) {
                unsupported_inst(index);
                return;
            }
            op_id(61, t_f32, out, &.{slot});
        },
        .set_attribute => {
            const slot = attribute_pointer(@intCast(inst.args[0].data), true);
            if (slot == 0) {
                info.unsupported = info.unsupported + 1;
                return;
            }
            const attribute_word: u32 = @intCast(inst.args[0].data);
            const is_integer = attribute_word == 25 or attribute_word == 26;
            body.put(62, &.{ slot, if (is_integer) op(124, t_u32, &.{value_id(inst.args[1])}) else value_id(inst.args[1]) });
        },
        .set_frag_color => {
            const slot = op(65, p_out_f32, &.{ frag_output_var(inst.args[0].u32_bits()), u(inst.args[1].u32_bits()) });
            body.put(62, &.{ slot, c });
        },
        .image_sample_implicit_lod, .image_sample_explicit_lod, .image_sample_dref_implicit_lod, .image_sample_dref_explicit_lod => {
            if (texture_key(inst.args[0])) |key| {
                const kind_flags = inst.flags & 0x1FF;
                const sampled = op(61, sampled_type(kind_flags), &.{texture_var(key, kind_flags)});
                const dref = inst.opcode == .image_sample_dref_implicit_lod or inst.opcode == .image_sample_dref_explicit_lod;
                const explicit = inst.opcode == .image_sample_explicit_lod or inst.opcode == .image_sample_dref_explicit_lod;
                const lod = value_id(inst.args[if (dref) 3 else 2]);
                const bias = (inst.flags & 0x200) != 0;
                const result_type = if (dref) t_f32 else t_v4;
                var operands: [6]u32 = undefined;
                operands[0] = sampled;
                operands[1] = b;
                var count: usize = 2;
                if (dref) {
                    operands[2] = c;
                    count = 3;
                }
                if (explicit) {
                    operands[count] = 2;
                    operands[count + 1] = lod;
                    count += 2;
                } else if (bias) {
                    operands[count] = 1;
                    operands[count + 1] = lod;
                    count += 2;
                }
                const code: u32 = if (dref) (if (explicit) 90 else 89) else (if (explicit) 88 else 87);
                op_id(code, result_type, out, operands[0..count]);
            } else {
                unsupported_inst(index);
            }
        },
        .load_storage32, .load_storage64, .load_storage128 => {
            const buffer = inst.args[0].u32_bits();
            const count: u32 = if (inst.opcode == .load_storage32) 1 else if (inst.opcode == .load_storage64) 2 else 4;
            if (count == 1) {
                const word_index = op(194, t_u32, &.{ b, u(2) });
                op_id(61, t_u32, out, &.{storage_word(buffer, word_index)});
            } else {
                var parts: [4]u32 = undefined;
                for (0..count) |i| {
                    parts[i] = storage_load_word(buffer, b, @intCast(i));
                }
                op_id(80, if (count == 2) t_uv2 else t_uv4, out, parts[0..count]);
            }
        },
        .load_storage_u8, .load_storage_s8, .load_storage_u16, .load_storage_s16 => {
            const buffer = inst.args[0].u32_bits();
            const bits: u32 = if (inst.opcode == .load_storage_u8 or inst.opcode == .load_storage_s8) 8 else 16;
            const signed = inst.opcode == .load_storage_s8 or inst.opcode == .load_storage_s16;
            const word = storage_load_word(buffer, b, 0);
            op_id(if (signed) 202 else 203, t_u32, out, &.{ word, storage_bit(b, bits), u(bits) });
        },
        .write_storage32, .write_storage64, .write_storage128 => {
            const buffer = inst.args[0].u32_bits();
            const count: u32 = if (inst.opcode == .write_storage32) 1 else if (inst.opcode == .write_storage64) 2 else 4;
            if (count == 1) {
                storage_store_word(buffer, b, 0, c);
            } else {
                for (0..count) |i| {
                    storage_store_word(buffer, b, @intCast(i), op(81, t_u32, &.{ c, @as(u32, @intCast(i)) }));
                }
            }
        },
        .write_storage_u8, .write_storage_s8, .write_storage_u16, .write_storage_s16 => {
            const buffer = inst.args[0].u32_bits();
            const bits: u32 = if (inst.opcode == .write_storage_u8 or inst.opcode == .write_storage_s8) 8 else 16;
            const word = storage_load_word(buffer, b, 0);
            const merged = op(201, t_u32, &.{ word, c, storage_bit(b, bits), u(bits) });
            storage_store_word(buffer, b, 0, merged);
        },
        .storage_atomic_i_add32, .storage_atomic_s_min32, .storage_atomic_u_min32, .storage_atomic_s_max32, .storage_atomic_u_max32, .storage_atomic_and32, .storage_atomic_or32, .storage_atomic_xor32, .storage_atomic_exchange32 => {
            const buffer = inst.args[0].u32_bits();
            const word_index = op(194, t_u32, &.{ b, u(2) });
            const code: u32 = switch (inst.opcode) {
                .storage_atomic_i_add32 => 234,
                .storage_atomic_s_min32 => 236,
                .storage_atomic_u_min32 => 237,
                .storage_atomic_s_max32 => 238,
                .storage_atomic_u_max32 => 239,
                .storage_atomic_and32 => 240,
                .storage_atomic_or32 => 241,
                .storage_atomic_xor32 => 242,
                else => 229,
            };
            op_id(code, t_u32, out, &.{ storage_word(buffer, word_index), u(1), u(0), c });
        },
        .image_gather, .image_gather_dref => {
            if (texture_key(inst.args[0])) |key| {
                const kind_flags = inst.flags & 0x1FF;
                const sampled = op(61, sampled_type(kind_flags), &.{texture_var(key, kind_flags)});
                if (inst.opcode == .image_gather_dref) {
                    op_id(97, t_v4, out, &.{ sampled, b, c });
                } else {
                    op_id(96, t_v4, out, &.{ sampled, b, u((inst.flags >> 10) & 3) });
                }
            } else {
                unsupported_inst(index);
            }
        },
        .image_query_dimensions => {
            if (texture_key(inst.args[0])) |key| {
                const kind_flags = inst.flags & 0x1FF;
                const slot = kind_flags & 0xFF;
                const sampled = op(61, sampled_type(kind_flags), &.{texture_var(key, kind_flags)});
                const image = op(100, image_types[slot * 2 + ((kind_flags >> 8) & 1)], &.{sampled});
                const components: u32 = switch (slot) {
                    0 => 1,
                    2, 5 => 2,
                    else => if (slot == 1) 2 else 3,
                };
                const size = op(103, if (components == 1) t_u32 else if (components == 2) t_uv2 else t_uv3, &.{ image, b });
                var parts: [3]u32 = undefined;
                for (0..components) |i| {
                    parts[i] = if (components == 1) size else op(81, t_u32, &.{ size, @as(u32, @intCast(i)) });
                }
                const mips = op(106, t_u32, &.{image});
                const zero = u(0);
                const result: [4]u32 = switch (slot) {
                    0 => .{ parts[0], zero, zero, mips },
                    1 => .{ parts[0], zero, parts[1], mips },
                    2, 5 => .{ parts[0], parts[1], zero, mips },
                    else => .{ parts[0], parts[1], parts[2], mips },
                };
                op_id(80, t_uv4, out, &result);
            } else {
                unsupported_inst(index);
            }
        },
        .image_query_lod => {
            if (texture_key(inst.args[0])) |key| {
                const kind_flags = inst.flags & 0x1FF;
                const sampled = op(61, sampled_type(kind_flags), &.{texture_var(key, kind_flags)});
                const lod = op(105, t_v2, &.{ sampled, b });
                const x_lod = op(81, t_f32, &.{ lod, 0 });
                const y_lod = op(81, t_f32, &.{ lod, 1 });
                op_id(80, t_v4, out, &.{ x_lod, y_lod, f(0.0), f(0.0) });
            } else {
                unsupported_inst(index);
            }
        },
        .composite_extract_u32x4 => op_id(81, t_u32, out, &.{ a, inst.args[1].u32_bits() }),
        .image_fetch => {
            if (texture_key(inst.args[0])) |key| {
                const kind_flags = inst.flags & 0x1FF;
                const sampled = op(61, sampled_type(kind_flags), &.{texture_var(key, kind_flags)});
                const image = op(100, image_types[(kind_flags & 0xFF) * 2 + ((kind_flags >> 8) & 1)], &.{sampled});
                op_id(95, t_v4, out, &.{ image, b, 2, c });
            } else {
                unsupported_inst(index);
            }
        },
        .composite_construct_u32x2, .composite_construct_u32x3, .composite_construct_u32x4 => {
            var parts: [4]u32 = undefined;
            const count: usize = if (inst.opcode == .composite_construct_u32x2) 2 else if (inst.opcode == .composite_construct_u32x3) 3 else 4;
            for (0..count) |i| {
                parts[i] = value_id(inst.args[i]);
            }
            op_id(80, kind, out, parts[0..count]);
        },
        .composite_construct_f32x3 => op_id(80, t_v3, out, &.{ a, b, c }),
        .composite_construct_f32x4 => op_id(80, t_v4, out, &.{ a, b, c, value_id(inst.args[3]) }),
        else => {
            const simple = simple_code(inst.opcode);
            if (simple != 0) {
                op_id(simple, kind, out, &.{ a, b });
                return;
            }
            const glsl_function = glsl_code(inst.opcode);
            if (glsl_function != 0) {
                var operands: [3]u32 = .{ a, b, c };
                ext_id(glsl_function, t_f32, out, operands[0..inst.arg_count]);
                return;
            }
            unsupported_inst(index);
        },
    }
}

fn prepare() void {
    for (0..ir.inst_count) |i| {
        inst_ids[i] = 0;
    }
    for (0..ir.block_count) |i| {
        block_labels[i] = id();
        var index = ir.blocks[i].first;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == NONE) {
                break;
            }
            inst_ids[index] = id();
            if (ir.insts[index].opcode == .demote_to_helper_invocation and killed == 0) {
                killed = id();
                vars.put(59, &.{ p_fn_bool, killed, SC_FUNCTION, c_false });
            }
            index = ir.insts[index].next;
        }
    }
}

fn terminate(code: u32, operands: []const u32) void {
    if (open) {
        body.put(code, operands);
        open = false;
    }
}

fn emit_block(block: u32) void {
    if (open) {
        body.put(249, &.{block_labels[block]});
    }
    body.put(248, &.{block_labels[block]});
    open = true;
    if (!passes.reachable[block]) {
        terminate(255, &.{});
        return;
    }
    var index = ir.blocks[block].first;
    for (0..ir.MAX_INSTRUCTIONS) |_| {
        if (index == NONE) {
            break;
        }
        emit_inst(index);
        index = ir.insts[index].next;
    }
}

fn emit_syntax() void {
    for (0..structured.syntax_count) |i| {
        const node = structured.syntax[i];
        switch (node.kind) {
            .block => emit_block(node.block),
            .@"if" => {
                if (open) {
                    body.put(247, &.{ block_labels[node.merge], 0 });
                }
                terminate(250, &.{ value_id(node.cond), block_labels[node.body], block_labels[node.merge] });
            },
            .end_if => terminate(249, &.{block_labels[node.merge]}),
            .loop => {
                if (open) {
                    body.put(246, &.{ block_labels[node.merge], block_labels[node.continue_block], 0 });
                }
                terminate(249, &.{block_labels[node.body]});
            },
            .repeat => terminate(250, &.{ value_id(node.cond), block_labels[node.loop_header], block_labels[node.merge] }),
            .@"break" => terminate(250, &.{ value_id(node.cond), block_labels[node.merge], block_labels[node.skip] }),
            .@"return" => terminate(253, &.{}),
            .unreachable_node => terminate(255, &.{}),
        }
    }
}

pub fn emit(shader_stage: u32, out: []u32) Info {
    decor = .{ .data = &decor_store };
    decl = .{ .data = &decl_store };
    vars = .{ .data = &vars_store };
    body = .{ .data = &body_store };
    next_id = 1;
    stage = shader_stage;
    info = .{};
    interface_count = 0;
    const_count = 0;
    cbufs = @splat(0);
    storages = @splat(0);
    inputs = @splat(0);
    outputs = @splat(0);
    frag_outputs = @splat(0);
    textures = @splat(0);
    position_out = 0;
    render_area_var = 0;
    layer_var = 0;
    viewport_index_var = 0;
    point_size_var = 0;
    layer_used = false;
    frag_coord = 0;
    killed = 0;
    setup();
    prepare();
    const entry_label = id();
    open = true;
    emit_syntax();
    if (open) {
        body.put(253, &.{});
        open = false;
    }
    var head: Words = .{ .data = out };
    const main_id = id();
    head.data[0] = 0x07230203;
    head.data[1] = 0x00010000;
    head.data[2] = 0;
    head.data[4] = 0;
    head.len = 5;
    head.put(17, &.{1});
    head.put(17, &.{43});
    head.put(17, &.{50});
    if (cube_array_used) {
        head.put(17, &.{45});
    }
    if (layer_used) {
        head.put(17, &.{5254});
        head.put(10, &.{ 0x5f565053, 0x5f545845, 0x64616873, 0x765f7265, 0x70776569, 0x5f74726f, 0x65646e69, 0x616c5f78, 0x726579 });
    }
    head.put(11, &.{ glsl, 0x4C534C47, 0x6474732E, 0x3035342E, 0 });
    head.put(14, &.{ 0, 1 });
    var entry: [104]u32 = undefined;
    entry[0] = if (stage == shader.STAGE_VERTEX) 0 else 4;
    entry[1] = main_id;
    entry[2] = 0x6E69616D;
    entry[3] = 0;
    for (0..interface_count) |i| {
        entry[4 + i] = interface[i];
    }
    head.put(15, entry[0 .. 4 + interface_count]);
    if (stage == shader.STAGE_FRAGMENT) {
        head.put(16, &.{ main_id, 7 });
    }
    for (0..decor.len) |i| {
        head.data[head.len + i] = decor.data[i];
    }
    head.len = head.len + decor.len;
    for (0..decl.len) |i| {
        head.data[head.len + i] = decl.data[i];
    }
    head.len = head.len + decl.len;
    head.put(54, &.{ t_void, main_id, 0, t_fn });
    head.put(248, &.{entry_label});
    for (0..vars.len) |i| {
        head.data[head.len + i] = vars.data[i];
    }
    head.len = head.len + vars.len;
    for (0..body.len) |i| {
        head.data[head.len + i] = body.data[i];
    }
    head.len = head.len + body.len;
    head.put(56, &.{});
    head.data[3] = next_id;
    info.words = head.len;
    return info;
}
