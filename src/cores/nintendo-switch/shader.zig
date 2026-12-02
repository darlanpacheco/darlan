pub const STAGE_VERTEX: u32 = 1;
pub const STAGE_FRAGMENT: u32 = 5;
pub const MAX_TEXTURES: usize = 16;
const BODY_WORDS: usize = 1 << 15;

pub const Info = struct {
    words: usize = 0,
    input_mask: u64 = 0,
    output_mask: u64 = 0,
    cbuf_mask: u32 = 0,
    texture_count: u32 = 0,
    texture_offsets: [MAX_TEXTURES]u32 = @splat(0),
    unsupported: u32 = 0,
    missing: [16]u64 = @splat(0),
    missing_count: u32 = 0,
};

const Op = enum { ald, ast, fadd_cbuf, fadd_reg, fmnmx_cbuf, fmnmx_reg, fmul_cbuf, fmul_reg, mov_cbuf, mov_reg, mufu, bra, exit, fadd_imm, fmnmx_imm, fmul_imm, fsetp_cbuf, fsetp_reg, kil, mov32i, mov_imm, fsetp_imm, ffma_cr, ffma_rc, ffma_reg, ffma_imm, fset_cbuf, fset_reg, ipa, fset_imm, texs, tex, tex_b, depbar, rro_reg, rro_cbuf, rro_imm, fmul32i, fadd32i, ffma32i, sel_reg, sel_cbuf, sel_imm, hadd2_reg, hadd2_cbuf, hadd2_imm, hadd2_32i, hmul2_reg, hmul2_cbuf, hmul2_imm, hmul2_32i, hfma2_reg, hfma2_rc, hfma2_cr, hfma2_imm, hfma2_32i, hsetp2_reg, hsetp2_cbuf, hsetp2_imm, f2f_reg, f2f_cbuf, f2f_imm, isetp_reg, isetp_cbuf, isetp_imm };

const Entry = struct { mask: u32, value: u32, op: Op };

const table = [_]Entry{
    .{ .mask = 0xFFF8, .value = 0xEFD8, .op = .ald },
    .{ .mask = 0xFFF8, .value = 0xEFF0, .op = .ast },
    .{ .mask = 0xFFF8, .value = 0x4C58, .op = .fadd_cbuf },
    .{ .mask = 0xFFF8, .value = 0x5C58, .op = .fadd_reg },
    .{ .mask = 0xFFF8, .value = 0x4C60, .op = .fmnmx_cbuf },
    .{ .mask = 0xFFF8, .value = 0x5C60, .op = .fmnmx_reg },
    .{ .mask = 0xFFF8, .value = 0x4C68, .op = .fmul_cbuf },
    .{ .mask = 0xFFF8, .value = 0x5C68, .op = .fmul_reg },
    .{ .mask = 0xFFF8, .value = 0x4C98, .op = .mov_cbuf },
    .{ .mask = 0xFFF8, .value = 0x5C98, .op = .mov_reg },
    .{ .mask = 0xFFF8, .value = 0x5080, .op = .mufu },
    .{ .mask = 0xFFF0, .value = 0xE240, .op = .bra },
    .{ .mask = 0xFFF0, .value = 0xE300, .op = .exit },
    .{ .mask = 0xFEF8, .value = 0x3858, .op = .fadd_imm },
    .{ .mask = 0xFEF8, .value = 0x3860, .op = .fmnmx_imm },
    .{ .mask = 0xFEF8, .value = 0x3868, .op = .fmul_imm },
    .{ .mask = 0xFFF0, .value = 0x4BB0, .op = .fsetp_cbuf },
    .{ .mask = 0xFFF0, .value = 0x5BB0, .op = .fsetp_reg },
    .{ .mask = 0xFFF0, .value = 0xE330, .op = .kil },
    .{ .mask = 0xFFF0, .value = 0x0100, .op = .mov32i },
    .{ .mask = 0xFEF8, .value = 0x3898, .op = .mov_imm },
    .{ .mask = 0xFEF0, .value = 0x36B0, .op = .fsetp_imm },
    .{ .mask = 0xFF80, .value = 0x4980, .op = .ffma_cr },
    .{ .mask = 0xFF80, .value = 0x5180, .op = .ffma_rc },
    .{ .mask = 0xFF80, .value = 0x5980, .op = .ffma_reg },
    .{ .mask = 0xFE80, .value = 0x3280, .op = .ffma_imm },
    .{ .mask = 0xFF00, .value = 0x4800, .op = .fset_cbuf },
    .{ .mask = 0xFF00, .value = 0x5800, .op = .fset_reg },
    .{ .mask = 0xFF00, .value = 0xE000, .op = .ipa },
    .{ .mask = 0xFE00, .value = 0x3000, .op = .fset_imm },
    .{ .mask = 0xF600, .value = 0xD000, .op = .texs },
    .{ .mask = 0xFFF0, .value = 0xF0F0, .op = .depbar },
    .{ .mask = 0xFFC0, .value = 0xDE80, .op = .tex_b },
    .{ .mask = 0xF800, .value = 0xC000, .op = .tex },
    .{ .mask = 0xFFF8, .value = 0x5C90, .op = .rro_reg },
    .{ .mask = 0xFFF8, .value = 0x4C90, .op = .rro_cbuf },
    .{ .mask = 0xFEF8, .value = 0x3890, .op = .rro_imm },
    .{ .mask = 0xFF00, .value = 0x1E00, .op = .fmul32i },
    .{ .mask = 0xFC00, .value = 0x0800, .op = .fadd32i },
    .{ .mask = 0xFC00, .value = 0x0C00, .op = .ffma32i },
    .{ .mask = 0xFFF8, .value = 0x5CA0, .op = .sel_reg },
    .{ .mask = 0xFFF8, .value = 0x4CA0, .op = .sel_cbuf },
    .{ .mask = 0xFEF8, .value = 0x38A0, .op = .sel_imm },
    .{ .mask = 0xFFF8, .value = 0x5D10, .op = .hadd2_reg },
    .{ .mask = 0xFE80, .value = 0x7A80, .op = .hadd2_cbuf },
    .{ .mask = 0xFE80, .value = 0x7A00, .op = .hadd2_imm },
    .{ .mask = 0xFE00, .value = 0x2C00, .op = .hadd2_32i },
    .{ .mask = 0xFFF8, .value = 0x5D08, .op = .hmul2_reg },
    .{ .mask = 0xFE80, .value = 0x7880, .op = .hmul2_cbuf },
    .{ .mask = 0xFE80, .value = 0x7800, .op = .hmul2_imm },
    .{ .mask = 0xFE00, .value = 0x2A00, .op = .hmul2_32i },
    .{ .mask = 0xFFF8, .value = 0x5D00, .op = .hfma2_reg },
    .{ .mask = 0xF880, .value = 0x6080, .op = .hfma2_rc },
    .{ .mask = 0xF880, .value = 0x7080, .op = .hfma2_cr },
    .{ .mask = 0xF880, .value = 0x7000, .op = .hfma2_imm },
    .{ .mask = 0xFE00, .value = 0x2800, .op = .hfma2_32i },
    .{ .mask = 0xFFF8, .value = 0x5D20, .op = .hsetp2_reg },
    .{ .mask = 0xFE80, .value = 0x7E80, .op = .hsetp2_cbuf },
    .{ .mask = 0xFE80, .value = 0x7E00, .op = .hsetp2_imm },
    .{ .mask = 0xFFF8, .value = 0x5CA8, .op = .f2f_reg },
    .{ .mask = 0xFFF8, .value = 0x4CA8, .op = .f2f_cbuf },
    .{ .mask = 0xFEF8, .value = 0x38A8, .op = .f2f_imm },
    .{ .mask = 0xFFF0, .value = 0x5B60, .op = .isetp_reg },
    .{ .mask = 0xFFF0, .value = 0x4B60, .op = .isetp_cbuf },
    .{ .mask = 0xFEF0, .value = 0x3660, .op = .isetp_imm },
};

fn decode(insn: u64) ?Op {
    const high: u32 = @intCast(insn >> 48);
    for (table) |entry| {
        if ((high & entry.mask) == entry.value) {
            return entry.op;
        }
    }
    return null;
}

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
const SC_FUNCTION: u32 = 7;

const CBUF_VECTORS: u32 = 4096;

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
var decl_store: [8192]u32 = undefined;
var vars_store: [4096]u32 = undefined;
var body_store: [BODY_WORDS]u32 = undefined;

const Const = struct { value: u32, id: u32, float: bool };

const Builder = struct {
    decor: Words,
    decl: Words,
    vars: Words,
    body: Words,
    next_id: u32 = 1,
    stage: u32,
    info: Info = .{},
    interface: [64]u32 = @splat(0),
    interface_count: usize = 0,
    consts: [160]Const = undefined,
    const_count: usize = 0,
    t_void: u32 = 0,
    t_bool: u32 = 0,
    t_u32: u32 = 0,
    t_f32: u32 = 0,
    t_v2: u32 = 0,
    t_v4: u32 = 0,
    t_fn: u32 = 0,
    p_fn_u32: u32 = 0,
    p_fn_bool: u32 = 0,
    p_unif_u32: u32 = 0,
    p_in_v4: u32 = 0,
    p_out_v4: u32 = 0,
    p_in_f32: u32 = 0,
    p_out_f32: u32 = 0,
    t_image: u32 = 0,
    t_sampled: u32 = 0,
    p_sampled: u32 = 0,
    c_true: u32 = 0,
    c_false: u32 = 0,
    glsl: u32 = 0,
    regs: [256]u32 = @splat(0),
    origin: [256]u32 = @splat(0xFFFFFFFF),
    preds: [8]u32 = @splat(0),
    cbufs: [18]u32 = @splat(0),
    inputs: [32]u32 = @splat(0),
    outputs: [32]u32 = @splat(0),
    textures: [MAX_TEXTURES]u32 = @splat(0),
    position_out: u32 = 0,
    frag_coord: u32 = 0,
    terminated: bool = false,
    pc: u32 = 0,
    active: u32 = 0,
    label_count: usize = 0,
    label_target: [8]u32 = @splat(0),
    label_skip: [8]u32 = @splat(0),

    fn id(self: *Builder) u32 {
        const value = self.next_id;
        self.next_id = self.next_id + 1;
        return value;
    }

    fn declare(self: *Builder, code: u32, operands: []const u32) u32 {
        const result = self.id();
        var all: [10]u32 = undefined;
        all[0] = result;
        for (operands, 0..) |value, i| {
            all[1 + i] = value;
        }
        self.decl.put(code, all[0 .. operands.len + 1]);
        return result;
    }

    fn constant(self: *Builder, value: u32, float: bool) u32 {
        for (0..self.const_count) |i| {
            if (self.consts[i].value == value and self.consts[i].float == float) {
                return self.consts[i].id;
            }
        }
        const result = self.id();
        self.decl.put(43, &.{ if (float) self.t_f32 else self.t_u32, result, value });
        self.consts[self.const_count] = .{ .value = value, .id = result, .float = float };
        self.const_count = self.const_count + 1;
        return result;
    }

    fn u(self: *Builder, value: u32) u32 {
        return self.constant(value, false);
    }

    fn f(self: *Builder, value: f32) u32 {
        return self.constant(@bitCast(value), true);
    }

    fn pointer(self: *Builder, class: u32, element: u32) u32 {
        return self.declare(32, &.{ class, element });
    }

    fn setup(self: *Builder) void {
        self.glsl = self.id();
        self.t_void = self.declare(19, &.{});
        self.t_bool = self.declare(20, &.{});
        self.t_u32 = self.declare(21, &.{ 32, 0 });
        self.t_f32 = self.declare(22, &.{32});
        self.t_v2 = self.declare(23, &.{ self.t_f32, 2 });
        self.t_v4 = self.declare(23, &.{ self.t_f32, 4 });
        self.t_fn = self.declare(33, &.{self.t_void});
        self.c_true = self.id();
        self.decl.put(41, &.{ self.t_bool, self.c_true });
        self.c_false = self.id();
        self.decl.put(42, &.{ self.t_bool, self.c_false });
        self.p_fn_u32 = self.pointer(SC_FUNCTION, self.t_u32);
        self.p_fn_bool = self.pointer(SC_FUNCTION, self.t_bool);
        self.p_unif_u32 = self.pointer(SC_UNIFORM, self.t_u32);
        self.p_in_v4 = self.pointer(SC_INPUT, self.t_v4);
        self.p_out_v4 = self.pointer(SC_OUTPUT, self.t_v4);
        self.p_in_f32 = self.pointer(SC_INPUT, self.t_f32);
        self.p_out_f32 = self.pointer(SC_OUTPUT, self.t_f32);
        self.t_image = self.declare(25, &.{ self.t_f32, 1, 0, 0, 0, 1, 0 });
        self.t_sampled = self.declare(27, &.{self.t_image});
        self.p_sampled = self.pointer(SC_UNIFORM_CONSTANT, self.t_sampled);
    }

    fn global(self: *Builder, class: u32, pointer_type: u32) u32 {
        const result = self.id();
        self.decl.put(59, &.{ pointer_type, result, class });
        if (class == SC_INPUT or class == SC_OUTPUT) {
            self.interface[self.interface_count] = result;
            self.interface_count = self.interface_count + 1;
        }
        return result;
    }

    fn reg_var(self: *Builder, index: u32) u32 {
        if (self.regs[index] == 0) {
            const result = self.id();
            self.vars.put(59, &.{ self.p_fn_u32, result, SC_FUNCTION, self.u(0) });
            self.regs[index] = result;
        }
        return self.regs[index];
    }

    fn pred_var(self: *Builder, index: u32) u32 {
        if (self.preds[index] == 0) {
            const result = self.id();
            self.vars.put(59, &.{ self.p_fn_bool, result, SC_FUNCTION, self.c_false });
            self.preds[index] = result;
        }
        return self.preds[index];
    }

    fn op(self: *Builder, code: u32, result_type: u32, operands: []const u32) u32 {
        const result = self.id();
        var all: [12]u32 = undefined;
        all[0] = result_type;
        all[1] = result;
        for (operands, 0..) |value, i| {
            all[2 + i] = value;
        }
        self.body.put(code, all[0 .. operands.len + 2]);
        return result;
    }

    fn ext_type(self: *Builder, function: u32, result_type: u32, operands: []const u32) u32 {
        var all: [8]u32 = undefined;
        all[0] = self.glsl;
        all[1] = function;
        for (operands, 0..) |value, i| {
            all[2 + i] = value;
        }
        return self.op(12, result_type, all[0 .. operands.len + 2]);
    }

    fn ext(self: *Builder, function: u32, operands: []const u32) u32 {
        return self.ext_type(function, self.t_f32, operands);
    }

    fn read_u(self: *Builder, index: u32) u32 {
        if (index == 255) {
            return self.u(0);
        }
        return self.op(61, self.t_u32, &.{self.reg_var(index)});
    }

    fn read_f(self: *Builder, index: u32) u32 {
        if (index == 255) {
            return self.f(0.0);
        }
        return self.op(124, self.t_f32, &.{self.read_u(index)});
    }

    fn write_u(self: *Builder, index: u32, value: u32) void {
        if (index != 255) {
            self.origin[index] = 0xFFFFFFFF;
            self.body.put(62, &.{ self.reg_var(index), value });
        }
    }

    fn write_f(self: *Builder, index: u32, value: u32) void {
        if (index != 255) {
            self.write_u(index, self.op(124, self.t_u32, &.{value}));
        }
    }

    fn read_pred(self: *Builder, index: u32, negated: bool) u32 {
        const value = if (index == 7) self.c_true else self.op(61, self.t_bool, &.{self.pred_var(index)});
        if (negated) {
            return self.op(168, self.t_bool, &.{value});
        }
        return value;
    }

    fn write_pred(self: *Builder, index: u32, value: u32) void {
        if (index != 7) {
            self.body.put(62, &.{ self.pred_var(index), value });
        }
    }

    fn cbuf_word(self: *Builder, binding: u32, byte_offset: u32) u32 {
        if (self.cbufs[binding] == 0) {
            const vector = self.declare(23, &.{ self.t_u32, 4 });
            const array = self.declare(28, &.{ vector, self.u(CBUF_VECTORS) });
            const block = self.declare(30, &.{array});
            self.decor.put(71, &.{ array, 6, 16 });
            self.decor.put(71, &.{ block, 2 });
            self.decor.put(72, &.{ block, 0, 35, 0 });
            const variable = self.global(SC_UNIFORM, self.pointer(SC_UNIFORM, block));
            self.decor.put(71, &.{ variable, 34, if (self.stage == STAGE_VERTEX) 0 else 1 });
            self.decor.put(71, &.{ variable, 33, binding });
            self.cbufs[binding] = variable;
            self.info.cbuf_mask = self.info.cbuf_mask | (@as(u32, 1) << @intCast(binding));
        }
        const slot = self.op(65, self.p_unif_u32, &.{ self.cbufs[binding], self.u(0), self.u(byte_offset / 16), self.u((byte_offset / 4) % 4) });
        return self.op(61, self.t_u32, &.{slot});
    }

    fn cbuf_u32(self: *Builder, insn: u64) u32 {
        const binding: u32 = @intCast((insn >> 34) & 0x1F);
        const offset: u32 = @intCast(((insn >> 20) & 0x3FFF) * 4);
        if (binding >= 18) {
            self.info.unsupported = self.info.unsupported + 1;
            return self.u(0);
        }
        return self.cbuf_word(binding, offset);
    }

    fn imm20(self: *Builder, insn: u64) u32 {
        const sign: u32 = if (((insn >> 56) & 1) != 0) 0x80000000 else 0;
        const value: u32 = @as(u32, @intCast((insn >> 20) & 0x7FFFF)) << 12;
        return self.constant(value | sign, true);
    }

    fn operand_b(self: *Builder, kind: u32, insn: u64) u32 {
        switch (kind) {
            0 => return self.read_f(@intCast((insn >> 20) & 0xFF)),
            1 => return self.op(124, self.t_f32, &.{self.cbuf_u32(insn)}),
            else => return self.imm20(insn),
        }
    }

    fn absneg(self: *Builder, value: u32, abs: bool, neg: bool) u32 {
        var result = value;
        if (abs) {
            result = self.ext(GLSL_FABS, &.{result});
        }
        if (neg) {
            result = self.op(127, self.t_f32, &.{result});
        }
        return result;
    }

    fn saturate(self: *Builder, value: u32) u32 {
        return self.ext(GLSL_FCLAMP, &.{ value, self.f(0.0), self.f(1.0) });
    }

    fn bit(insn: u64, position: u6) bool {
        return ((insn >> position) & 1) != 0;
    }

    fn field(insn: u64, position: u6, width: u6) u32 {
        return @intCast((insn >> position) & ((@as(u64, 1) << width) - 1));
    }

    fn input_var(self: *Builder, location: u32) u32 {
        if (self.inputs[location] == 0) {
            const variable = self.global(SC_INPUT, self.p_in_v4);
            self.decor.put(71, &.{ variable, 30, location });
            self.inputs[location] = variable;
            self.info.input_mask = self.info.input_mask | (@as(u64, 1) << @intCast(location));
        }
        return self.inputs[location];
    }

    fn output_var(self: *Builder, location: u32) u32 {
        if (self.outputs[location] == 0) {
            const variable = self.global(SC_OUTPUT, self.p_out_v4);
            self.decor.put(71, &.{ variable, 30, location });
            self.outputs[location] = variable;
            self.info.output_mask = self.info.output_mask | (@as(u64, 1) << @intCast(location));
        }
        return self.outputs[location];
    }

    fn builtin_var(self: *Builder, slot: *u32, class: u32, pointer_type: u32, builtin: u32) u32 {
        if (slot.* == 0) {
            slot.* = self.global(class, pointer_type);
            self.decor.put(71, &.{ slot.*, 11, builtin });
        }
        return slot.*;
    }

    fn load_attribute(self: *Builder, word: u32) u32 {
        if (word >= 32 and word < 32 + 4 * 32) {
            const slot = self.op(65, self.p_in_f32, &.{ self.input_var((word - 32) / 4), self.u((word - 32) % 4) });
            return self.op(61, self.t_f32, &.{slot});
        }
        if (word >= 28 and word < 32 and self.stage == STAGE_FRAGMENT) {
            const variable = self.builtin_var(&self.frag_coord, SC_INPUT, self.p_in_v4, 15);
            const slot = self.op(65, self.p_in_f32, &.{ variable, self.u(word - 28) });
            return self.op(61, self.t_f32, &.{slot});
        }
        self.info.unsupported = self.info.unsupported + 1;
        return self.f(0.0);
    }

    fn store_attribute(self: *Builder, word: u32, value: u32) void {
        if (word >= 32 and word < 32 + 4 * 32) {
            const slot = self.op(65, self.p_out_f32, &.{ self.output_var((word - 32) / 4), self.u((word - 32) % 4) });
            self.body.put(62, &.{ slot, value });
        } else if (word >= 28 and word < 32) {
            const variable = self.builtin_var(&self.position_out, SC_OUTPUT, self.p_out_v4, 0);
            const slot = self.op(65, self.p_out_f32, &.{ variable, self.u(word - 28) });
            self.body.put(62, &.{ slot, value });
        } else {
            self.info.unsupported = self.info.unsupported + 1;
        }
    }

    fn compare(self: *Builder, compare_op: u32, a: u32, b: u32) u32 {
        const ordered = [_]u32{ 0, 184, 180, 188, 186, 182, 190 };
        const unordered = [_]u32{ 185, 181, 189, 187, 183, 191 };
        if (compare_op == 0) {
            return self.c_false;
        }
        if (compare_op < 7) {
            return self.op(ordered[compare_op], self.t_bool, &.{ a, b });
        }
        if (compare_op == 7) {
            const na = self.op(168, self.t_bool, &.{self.op(156, self.t_bool, &.{a})});
            const nb = self.op(168, self.t_bool, &.{self.op(156, self.t_bool, &.{b})});
            return self.op(167, self.t_bool, &.{ na, nb });
        }
        if (compare_op == 8) {
            return self.op(166, self.t_bool, &.{ self.op(156, self.t_bool, &.{a}), self.op(156, self.t_bool, &.{b}) });
        }
        if (compare_op < 15) {
            return self.op(unordered[compare_op - 9], self.t_bool, &.{ a, b });
        }
        return self.c_true;
    }

    fn icompare(self: *Builder, compare_op: u32, a: u32, b: u32, signed: bool) u32 {
        const unsigned_codes = [8]u32{ 0, 176, 170, 178, 172, 171, 174, 0 };
        const signed_codes = [8]u32{ 0, 177, 170, 179, 173, 171, 175, 0 };
        if (compare_op == 0) {
            return self.c_false;
        }
        if (compare_op == 7) {
            return self.c_true;
        }
        return self.op(if (signed) signed_codes[compare_op] else unsigned_codes[compare_op], self.t_bool, &.{ a, b });
    }

    fn combine(self: *Builder, boolean_op: u32, a: u32, b: u32) u32 {
        if (boolean_op == 0) {
            return self.op(167, self.t_bool, &.{ a, b });
        }
        if (boolean_op == 1) {
            return self.op(166, self.t_bool, &.{ a, b });
        }
        return self.op(165, self.t_bool, &.{ a, b });
    }

    fn texture_var(self: *Builder, offset: u32) u32 {
        for (0..self.info.texture_count) |i| {
            if (self.info.texture_offsets[i] == offset) {
                return self.textures[i];
            }
        }
        const slot = self.info.texture_count;
        if (slot == MAX_TEXTURES) {
            return self.textures[0];
        }
        const variable = self.global(SC_UNIFORM_CONSTANT, self.p_sampled);
        self.decor.put(71, &.{ variable, 34, if (self.stage == STAGE_VERTEX) 0 else 1 });
        self.decor.put(71, &.{ variable, 33, 32 + @as(u32, @intCast(slot)) });
        self.textures[slot] = variable;
        self.info.texture_offsets[slot] = offset;
        self.info.texture_count = @intCast(slot + 1);
        return variable;
    }

    fn tex_sample(self: *Builder, insn: u64, bindless: bool) void {
        const dest = field(insn, 0, 8);
        const coordinate_register = field(insn, 8, 8);
        const meta = field(insn, 20, 8);
        const texture_type = field(insn, 28, 3);
        const mask = field(insn, 31, 4);
        var handle_offset: u32 = 0;
        var blod: u32 = 0;
        var aoffi = false;
        if (bindless) {
            aoffi = bit(insn, 36);
            blod = field(insn, 37, 3);
            if (meta >= 255 or self.origin[meta] == 0xFFFFFFFF) {
                self.info.unsupported = self.info.unsupported + 1;
                return;
            }
            handle_offset = self.origin[meta];
        } else {
            aoffi = bit(insn, 54);
            blod = field(insn, 55, 3);
            handle_offset = field(insn, 36, 13) * 4;
        }
        if (texture_type != 2 or aoffi or bit(insn, 50) or (blod != 0 and blod != 1 and blod != 3)) {
            self.info.unsupported = self.info.unsupported + 1;
            return;
        }
        const lod_register = if (bindless) meta + 1 else meta;
        const sampled = self.op(61, self.t_sampled, &.{self.texture_var(handle_offset)});
        const coordinate = self.op(80, self.t_v2, &.{ self.read_f(coordinate_register), self.read_f(coordinate_register + 1) });
        var sample: u32 = 0;
        if (blod == 0) {
            sample = self.op(87, self.t_v4, &.{ sampled, coordinate });
        } else {
            const lod = if (blod == 1) self.f(0.0) else self.read_f(lod_register);
            sample = self.op(88, self.t_v4, &.{ sampled, coordinate, 2, lod });
        }
        var stored: u32 = 0;
        for (0..4) |component| {
            if (((mask >> @intCast(component)) & 1) != 0) {
                self.write_f(dest + stored, self.op(81, self.t_f32, &.{ sample, @as(u32, @intCast(component)) }));
                stored = stored + 1;
            }
        }
    }

    fn texs(self: *Builder, insn: u64) void {
        const encoding = field(insn, 53, 4);
        const dest_a = field(insn, 0, 8);
        const dest_b = field(insn, 28, 8);
        const src_a = field(insn, 8, 8);
        const src_b = field(insn, 20, 8);
        const swizzle = field(insn, 50, 3);
        if (encoding < 1 or encoding > 3) {
            self.info.unsupported = self.info.unsupported + 1;
            return;
        }
        const sampled = self.op(61, self.t_sampled, &.{self.texture_var(field(insn, 36, 13) * 4)});
        const second = if (encoding == 3) src_a + 1 else src_b;
        const coordinate = self.op(80, self.t_v2, &.{ self.read_f(src_a), self.read_f(second) });
        var sample: u32 = 0;
        if (encoding == 1) {
            sample = self.op(87, self.t_v4, &.{ sampled, coordinate });
        } else {
            const lod = if (encoding == 2) self.f(0.0) else self.read_f(src_b);
            sample = self.op(88, self.t_v4, &.{ sampled, coordinate, 2, lod });
        }
        const rg_table = [8]u32{ 1, 2, 4, 8, 3, 9, 10, 12 };
        const rgba_table = [5]u32{ 7, 11, 13, 14, 15 };
        var mask: u32 = 0;
        if (dest_b == 255) {
            mask = rg_table[swizzle];
        } else if (swizzle < 5) {
            mask = rgba_table[swizzle];
        }
        var stored: u32 = 0;
        var values: [4]u32 = undefined;
        for (0..4) |component| {
            if (((mask >> @intCast(component)) & 1) != 0) {
                values[stored] = self.op(81, self.t_f32, &.{ sample, @as(u32, @intCast(component)) });
                stored = stored + 1;
            }
        }
        if (bit(insn, 59)) {
            const dests = [4]u32{ dest_a, dest_a + 1, dest_b, dest_b + 1 };
            for (0..stored) |i| {
                self.write_f(dests[i], values[i]);
            }
            return;
        }
        if (stored == 0) {
            return;
        }
        const zero = self.f(0.0);
        self.write_u(dest_a, self.ext_type(GLSL_PACK_HALF, self.t_u32, &.{self.op(80, self.t_v2, &.{ values[0], if (stored > 1) values[1] else zero })}));
        if (stored > 2) {
            self.write_u(dest_b, self.ext_type(GLSL_PACK_HALF, self.t_u32, &.{self.op(80, self.t_v2, &.{ values[2], if (stored > 3) values[3] else zero })}));
        }
    }

    fn finish(self: *Builder) void {
        if (self.stage == STAGE_FRAGMENT) {
            const variable = self.global(SC_OUTPUT, self.p_out_v4);
            self.decor.put(71, &.{ variable, 30, 0 });
            const color = self.op(80, self.t_v4, &.{ self.read_f(0), self.read_f(1), self.read_f(2), self.read_f(3) });
            self.body.put(62, &.{ variable, color });
        }
        if (self.stage == STAGE_VERTEX and self.position_out != 0) {
            const z_slot = self.op(65, self.p_out_f32, &.{ self.position_out, self.u(2) });
            const w_slot = self.op(65, self.p_out_f32, &.{ self.position_out, self.u(3) });
            const z = self.op(61, self.t_f32, &.{z_slot});
            const w = self.op(61, self.t_f32, &.{w_slot});
            const sum = self.op(129, self.t_f32, &.{ z, w });
            const mapped = self.op(133, self.t_f32, &.{ sum, self.f(0.5) });
            self.body.put(62, &.{ z_slot, mapped });
        }
        self.body.put(253, &.{});
        self.terminated = true;
    }

    fn float_ops(self: *Builder, which: Op, insn: u64) bool {
        const dest = field(insn, 0, 8);
        const a_reg = field(insn, 8, 8);
        const reg39 = field(insn, 39, 8);
        switch (which) {
            .fmul_reg, .fmul_cbuf, .fmul_imm => {
                const kind: u32 = if (which == .fmul_reg) 0 else if (which == .fmul_cbuf) 1 else 2;
                var result = self.op(133, self.t_f32, &.{ self.read_f(a_reg), self.absneg(self.operand_b(kind, insn), false, bit(insn, 48)) });
                if (bit(insn, 50)) {
                    result = self.saturate(result);
                }
                self.write_f(dest, result);
            },
            .fadd_reg, .fadd_cbuf, .fadd_imm => {
                const kind: u32 = if (which == .fadd_reg) 0 else if (which == .fadd_cbuf) 1 else 2;
                const a = self.absneg(self.read_f(a_reg), bit(insn, 46), bit(insn, 48));
                const b = self.absneg(self.operand_b(kind, insn), bit(insn, 49), bit(insn, 45));
                var result = self.op(129, self.t_f32, &.{ a, b });
                if (bit(insn, 50)) {
                    result = self.saturate(result);
                }
                self.write_f(dest, result);
            },
            .ffma_cr, .ffma_rc, .ffma_reg, .ffma_imm => {
                var b: u32 = 0;
                var c: u32 = 0;
                if (which == .ffma_cr) {
                    b = self.operand_b(1, insn);
                    c = self.read_f(reg39);
                } else if (which == .ffma_rc) {
                    b = self.read_f(reg39);
                    c = self.operand_b(1, insn);
                } else if (which == .ffma_reg) {
                    b = self.operand_b(0, insn);
                    c = self.read_f(reg39);
                } else {
                    b = self.operand_b(2, insn);
                    c = self.read_f(reg39);
                }
                var result = self.ext(GLSL_FMA, &.{ self.read_f(a_reg), self.absneg(b, false, bit(insn, 48)), self.absneg(c, false, bit(insn, 49)) });
                if (bit(insn, 50)) {
                    result = self.saturate(result);
                }
                self.write_f(dest, result);
            },
            .fmnmx_reg, .fmnmx_cbuf, .fmnmx_imm => {
                const kind: u32 = if (which == .fmnmx_reg) 0 else if (which == .fmnmx_cbuf) 1 else 2;
                const a = self.absneg(self.read_f(a_reg), bit(insn, 46), bit(insn, 48));
                const b = self.absneg(self.operand_b(kind, insn), bit(insn, 49), bit(insn, 45));
                const smaller = self.read_pred(field(insn, 39, 3), bit(insn, 42));
                const low = self.ext(GLSL_FMIN, &.{ a, b });
                const high = self.ext(GLSL_FMAX, &.{ a, b });
                self.write_f(dest, self.op(169, self.t_f32, &.{ smaller, low, high }));
            },
            .f2f_reg, .f2f_cbuf, .f2f_imm => {
                const src_size = field(insn, 10, 2);
                const dst_size = field(insn, 8, 2);
                if (src_size == 0 or dst_size == 0 or src_size == 3 or dst_size == 3 or bit(insn, 47)) {
                    self.info.unsupported = self.info.unsupported + 1;
                    return true;
                }
                var value: u32 = 0;
                if (which == .f2f_imm) {
                    value = self.imm20(insn);
                } else {
                    const raw = if (which == .f2f_reg) self.read_u(field(insn, 20, 8)) else self.cbuf_u32(insn);
                    value = if (src_size == 1) self.half_pair(raw, if (bit(insn, 41)) 3 else 2)[0] else self.op(124, self.t_f32, &.{raw});
                }
                value = self.absneg(value, bit(insn, 49), bit(insn, 45));
                if (src_size == dst_size) {
                    value = switch (field(insn, 39, 4) & 0xB) {
                        8 => self.ext(GLSL_ROUND_EVEN, &.{value}),
                        9 => self.ext(GLSL_FLOOR, &.{value}),
                        10 => self.ext(GLSL_CEIL, &.{value}),
                        11 => self.ext(GLSL_TRUNC, &.{value}),
                        else => value,
                    };
                }
                if (bit(insn, 50)) {
                    value = self.saturate(value);
                }
                if (dst_size == 1) {
                    self.write_u(dest, self.ext_type(GLSL_PACK_HALF, self.t_u32, &.{self.op(80, self.t_v2, &.{ value, self.f(0.0) })}));
                } else {
                    self.write_f(dest, value);
                }
            },
            .depbar => {},
            .rro_reg, .rro_cbuf, .rro_imm => {
                const kind: u32 = if (which == .rro_reg) 0 else if (which == .rro_cbuf) 1 else 2;
                self.write_f(dest, self.absneg(self.operand_b(kind, insn), bit(insn, 49), bit(insn, 45)));
            },
            .fmul32i => {
                const imm = self.constant(@intCast((insn >> 20) & 0xFFFFFFFF), true);
                var result = self.op(133, self.t_f32, &.{ self.read_f(a_reg), imm });
                if (bit(insn, 55)) {
                    result = self.saturate(result);
                }
                self.write_f(dest, result);
            },
            .fadd32i => {
                const imm = self.constant(@intCast((insn >> 20) & 0xFFFFFFFF), true);
                const a = self.absneg(self.read_f(a_reg), bit(insn, 54), bit(insn, 56));
                const b = self.absneg(imm, bit(insn, 57), bit(insn, 53));
                var result = self.op(129, self.t_f32, &.{ a, b });
                if (bit(insn, 55)) {
                    result = self.saturate(result);
                }
                self.write_f(dest, result);
            },
            .ffma32i => {
                const imm = self.constant(@intCast((insn >> 20) & 0xFFFFFFFF), true);
                const a = self.absneg(self.read_f(a_reg), false, bit(insn, 56));
                const c = self.absneg(self.read_f(dest), false, bit(insn, 57));
                var result = self.ext(GLSL_FMA, &.{ a, imm, c });
                if (bit(insn, 55)) {
                    result = self.saturate(result);
                }
                self.write_f(dest, result);
            },
            .sel_reg, .sel_cbuf, .sel_imm => {
                var b: u32 = 0;
                if (which == .sel_reg) {
                    b = self.read_u(field(insn, 20, 8));
                } else if (which == .sel_cbuf) {
                    b = self.cbuf_u32(insn);
                } else {
                    const raw = field(insn, 20, 19);
                    b = self.constant(if (bit(insn, 56)) raw | 0xFFF80000 else raw, false);
                }
                const chosen = self.read_pred(field(insn, 39, 3), bit(insn, 42));
                self.write_u(dest, self.op(169, self.t_u32, &.{ chosen, self.read_u(a_reg), b }));
            },
            .mufu => {
                const a = self.absneg(self.read_f(a_reg), bit(insn, 46), bit(insn, 48));
                var result: u32 = 0;
                switch (field(insn, 20, 4)) {
                    0 => result = self.ext(GLSL_COS, &.{a}),
                    1 => result = self.ext(GLSL_SIN, &.{a}),
                    2 => result = self.ext(GLSL_EXP2, &.{a}),
                    3 => result = self.ext(GLSL_LOG2, &.{a}),
                    4 => result = self.op(136, self.t_f32, &.{ self.f(1.0), a }),
                    5 => result = self.ext(GLSL_RSQRT, &.{a}),
                    8 => result = self.ext(GLSL_SQRT, &.{a}),
                    else => {
                        self.info.unsupported = self.info.unsupported + 1;
                        return true;
                    },
                }
                if (bit(insn, 50)) {
                    result = self.saturate(result);
                }
                self.write_f(dest, result);
            },
            else => return false,
        }
        return true;
    }


    fn half_pair(self: *Builder, value: u32, swizzle: u32) [2]u32 {
        if (swizzle == 1) {
            const scalar = self.op(124, self.t_f32, &.{value});
            return .{ scalar, scalar };
        }
        const vector = self.ext_type(GLSL_UNPACK_HALF, self.t_v2, &.{value});
        const low = self.op(81, self.t_f32, &.{ vector, 0 });
        const high = self.op(81, self.t_f32, &.{ vector, 1 });
        return switch (swizzle) {
            0 => .{ low, high },
            2 => .{ low, low },
            else => .{ high, high },
        };
    }

    fn half_merge(self: *Builder, dest: u32, low: u32, high: u32, merge: u32) u32 {
        if (merge == 1) {
            return self.op(124, self.t_u32, &.{low});
        }
        var first = low;
        var second = high;
        if (merge >= 2) {
            const old = self.ext_type(GLSL_UNPACK_HALF, self.t_v2, &.{self.read_u(dest)});
            if (merge == 2) {
                second = self.op(81, self.t_f32, &.{ old, 1 });
            } else {
                first = self.op(81, self.t_f32, &.{ old, 0 });
            }
        }
        return self.ext_type(GLSL_PACK_HALF, self.t_u32, &.{self.op(80, self.t_v2, &.{ first, second })});
    }

    fn half_imm(self: *Builder, insn: u64) u32 {
        const value = (field(insn, 20, 9) << 6) | (@as(u32, @intFromBool(bit(insn, 29))) << 15) | (field(insn, 30, 9) << 22) | (@as(u32, @intFromBool(bit(insn, 56))) << 31);
        return self.u(value);
    }

    fn half_ops(self: *Builder, which: Op, insn: u64) bool {
        const dest = field(insn, 0, 8);
        const reg20 = self.read_u(field(insn, 20, 8));
        const reg39 = field(insn, 39, 8);
        if (which == .hsetp2_reg or which == .hsetp2_cbuf or which == .hsetp2_imm) {
            var source_b = reg20;
            var swizzle_b: u32 = field(insn, 28, 2);
            var abs_b = bit(insn, 30);
            var neg_b = bit(insn, 31);
            var compare_op = field(insn, 35, 4);
            var h_and = bit(insn, 49);
            if (which == .hsetp2_cbuf) {
                source_b = self.cbuf_u32(insn);
                swizzle_b = 1;
                abs_b = bit(insn, 54);
                neg_b = bit(insn, 56);
                compare_op = field(insn, 49, 4);
                h_and = bit(insn, 53);
            } else if (which == .hsetp2_imm) {
                source_b = self.half_imm(insn);
                swizzle_b = 0;
                abs_b = false;
                neg_b = false;
                compare_op = field(insn, 49, 4);
                h_and = bit(insn, 53);
            }
            const a = self.half_pair(self.read_u(field(insn, 8, 8)), field(insn, 47, 2));
            const b = self.half_pair(source_b, swizzle_b);
            const other = self.read_pred(field(insn, 39, 3), bit(insn, 42));
            const boolean_op = field(insn, 45, 2);
            const first = self.combine(boolean_op, self.compare(compare_op, self.absneg(a[0], bit(insn, 44), bit(insn, 43)), self.absneg(b[0], abs_b, neg_b)), other);
            const second = self.combine(boolean_op, self.compare(compare_op, self.absneg(a[1], bit(insn, 44), bit(insn, 43)), self.absneg(b[1], abs_b, neg_b)), other);
            if (h_and) {
                const both = self.op(167, self.t_bool, &.{ first, second });
                self.write_pred(field(insn, 3, 3), both);
                self.write_pred(field(insn, 0, 3), self.op(168, self.t_bool, &.{both}));
            } else {
                self.write_pred(field(insn, 3, 3), first);
                self.write_pred(field(insn, 0, 3), second);
            }
            return true;
        }
        const kind: u32 = switch (which) {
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
        var source_c = self.read_u(reg39);
        var swizzle_c: u32 = 0;
        var neg_c = false;
        var sat = false;
        switch (which) {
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
                source_b = self.cbuf_u32(insn);
            },
            .hadd2_imm, .hmul2_imm => {
                abs_a = bit(insn, 44);
                neg_a = bit(insn, 43);
                sat = bit(insn, 52);
                source_b = self.half_imm(insn);
            },
            .hadd2_32i, .hmul2_32i => {
                merge = 0;
                swizzle_a = field(insn, 53, 2);
                neg_a = kind == 0 and bit(insn, 56);
                sat = bit(insn, 52);
                source_b = self.u(field(insn, 20, 32));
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
                source_b = self.read_u(reg39);
                source_c = self.cbuf_u32(insn);
                swizzle_c = 1;
            },
            .hfma2_cr => {
                neg_c = bit(insn, 51);
                sat = bit(insn, 52);
                swizzle_c = field(insn, 53, 2);
                neg_b = bit(insn, 56);
                source_b = self.cbuf_u32(insn);
                swizzle_b = 1;
            },
            .hfma2_imm => {
                neg_c = bit(insn, 51);
                sat = bit(insn, 52);
                swizzle_c = field(insn, 53, 2);
                source_b = self.half_imm(insn);
            },
            else => {
                merge = 0;
                swizzle_a = field(insn, 53, 2);
                neg_c = bit(insn, 52);
                source_b = self.u(field(insn, 20, 32));
                source_c = self.read_u(dest);
            },
        }
        const a = self.half_pair(self.read_u(field(insn, 8, 8)), swizzle_a);
        const b = self.half_pair(source_b, swizzle_b);
        const c = self.half_pair(source_c, swizzle_c);
        var lanes: [2]u32 = undefined;
        for (0..2) |i| {
            const x = self.absneg(a[i], abs_a, neg_a);
            const y = self.absneg(b[i], abs_b, neg_b);
            var result: u32 = 0;
            if (kind == 0) {
                result = self.op(129, self.t_f32, &.{ x, y });
            } else if (kind == 1) {
                result = self.op(133, self.t_f32, &.{ x, y });
            } else {
                result = self.ext(GLSL_FMA, &.{ x, y, self.absneg(c[i], false, neg_c) });
            }
            lanes[i] = if (sat) self.saturate(result) else result;
        }
        self.write_u(dest, self.half_merge(dest, lanes[0], lanes[1], merge));
        return true;
    }

    fn compare_ops(self: *Builder, which: Op, insn: u64) bool {
        const dest = field(insn, 0, 8);
        const a_reg = field(insn, 8, 8);
        switch (which) {
            .fsetp_reg, .fsetp_cbuf, .fsetp_imm => {
                const kind: u32 = if (which == .fsetp_reg) 0 else if (which == .fsetp_cbuf) 1 else 2;
                const a = self.absneg(self.read_f(a_reg), bit(insn, 7), bit(insn, 43));
                const b = self.absneg(self.operand_b(kind, insn), bit(insn, 44), bit(insn, 6));
                const result = self.compare(field(insn, 48, 4), a, b);
                const other = self.read_pred(field(insn, 39, 3), bit(insn, 42));
                const boolean_op = field(insn, 45, 2);
                self.write_pred(field(insn, 3, 3), self.combine(boolean_op, result, other));
                self.write_pred(field(insn, 0, 3), self.combine(boolean_op, self.op(168, self.t_bool, &.{result}), other));
            },
            .isetp_reg, .isetp_cbuf, .isetp_imm => {
                if (bit(insn, 43)) {
                    self.info.unsupported = self.info.unsupported + 1;
                    return true;
                }
                var b: u32 = 0;
                if (which == .isetp_reg) {
                    b = self.read_u(field(insn, 20, 8));
                } else if (which == .isetp_cbuf) {
                    b = self.cbuf_u32(insn);
                } else {
                    const raw = field(insn, 20, 19);
                    b = self.constant(if (bit(insn, 56)) raw | 0xFFF80000 else raw, false);
                }
                const result = self.icompare(field(insn, 49, 3), self.read_u(a_reg), b, bit(insn, 48));
                const other = self.read_pred(field(insn, 39, 3), bit(insn, 42));
                const boolean_op = field(insn, 45, 2);
                self.write_pred(field(insn, 3, 3), self.combine(boolean_op, result, other));
                self.write_pred(field(insn, 0, 3), self.combine(boolean_op, self.op(168, self.t_bool, &.{result}), other));
            },
            .fset_reg, .fset_cbuf, .fset_imm => {
                const kind: u32 = if (which == .fset_reg) 0 else if (which == .fset_cbuf) 1 else 2;
                const a = self.absneg(self.read_f(a_reg), bit(insn, 54), bit(insn, 43));
                const b = self.absneg(self.operand_b(kind, insn), bit(insn, 44), bit(insn, 53));
                const result = self.compare(field(insn, 48, 4), a, b);
                const other = self.read_pred(field(insn, 39, 3), bit(insn, 42));
                const passed = self.combine(field(insn, 45, 2), result, other);
                const value = if (bit(insn, 52)) self.f(1.0) else self.constant(0xFFFFFFFF, true);
                self.write_f(dest, self.op(169, self.t_f32, &.{ passed, value, self.f(0.0) }));
            },
            else => return false,
        }
        return true;
    }

    fn other_ops(self: *Builder, which: Op, insn: u64) bool {
        const dest = field(insn, 0, 8);
        switch (which) {
            .mov_reg => self.write_u(dest, self.read_u(field(insn, 20, 8))),
            .mov_cbuf => {
                self.write_u(dest, self.cbuf_u32(insn));
                if (dest != 255) {
                    self.origin[dest] = 0x80000000 | (field(insn, 34, 5) << 16) | (field(insn, 20, 14) * 4);
                }
            },
            .tex, .tex_b => self.tex_sample(insn, which == .tex_b),
            .mov_imm => self.write_u(dest, self.u(field(insn, 20, 19) | (if (bit(insn, 56)) @as(u32, 0xFFF80000) else 0))),
            .mov32i => self.write_u(dest, self.u(field(insn, 20, 32))),
            .ald => {
                const offset = field(insn, 20, 10);
                for (0..field(insn, 47, 2) + 1) |element| {
                    self.write_f(dest + @as(u32, @intCast(element)), self.load_attribute(offset / 4 + @as(u32, @intCast(element))));
                }
            },
            .ast => {
                const offset = field(insn, 20, 10);
                for (0..field(insn, 47, 2) + 1) |element| {
                    self.store_attribute(offset / 4 + @as(u32, @intCast(element)), self.read_f(dest + @as(u32, @intCast(element))));
                }
            },
            .ipa => {
                const attribute = field(insn, 30, 8);
                var value = self.load_attribute(attribute);
                if (attribute >= 32) {
                    value = self.op(133, self.t_f32, &.{ value, self.load_attribute(31) });
                }
                if (field(insn, 54, 2) == 1) {
                    value = self.op(133, self.t_f32, &.{ value, self.read_f(field(insn, 20, 8)) });
                }
                if (bit(insn, 51)) {
                    value = self.saturate(value);
                }
                self.write_f(dest, value);
            },
            .texs => self.texs(insn),
            else => return false,
        }
        return true;
    }

    fn bool_var(self: *Builder, initial: u32) u32 {
        const result = self.id();
        self.vars.put(59, &.{ self.p_fn_bool, result, SC_FUNCTION, initial });
        return result;
    }

    fn branch(self: *Builder, insn: u64) bool {
        const raw = field(insn, 20, 24);
        const offset: i64 = if ((raw & 0x800000) != 0) @as(i64, raw) - 0x1000000 else raw;
        const target: i64 = @as(i64, self.pc) + 8 + offset;
        if (field(insn, 0, 5) != 15 or target <= self.pc or self.label_count >= 8) {
            self.info.unsupported = self.info.unsupported + 1;
            return false;
        }
        if (self.active == 0) {
            self.active = self.bool_var(self.c_true);
        }
        const skip = self.bool_var(self.c_false);
        const guard = self.read_pred(field(insn, 16, 3), bit(insn, 19));
        const current = self.op(61, self.t_bool, &.{self.active});
        const taken = self.op(167, self.t_bool, &.{ current, guard });
        self.body.put(62, &.{ skip, taken });
        self.body.put(62, &.{ self.active, self.op(167, self.t_bool, &.{ current, self.op(168, self.t_bool, &.{guard}) }) });
        self.label_target[self.label_count] = @intCast(target);
        self.label_skip[self.label_count] = skip;
        self.label_count = self.label_count + 1;
        return true;
    }

    fn reach_labels(self: *Builder) void {
        var kept: usize = 0;
        for (0..self.label_count) |i| {
            if (self.label_target[i] <= self.pc) {
                const merged = self.op(166, self.t_bool, &.{ self.op(61, self.t_bool, &.{self.active}), self.op(61, self.t_bool, &.{self.label_skip[i]}) });
                self.body.put(62, &.{ self.active, merged });
            } else {
                self.label_target[kept] = self.label_target[i];
                self.label_skip[kept] = self.label_skip[i];
                kept = kept + 1;
            }
        }
        self.label_count = kept;
    }

    fn instruction(self: *Builder, insn: u64) bool {
        const which = if (decode(insn)) |found| found else {
            self.info.unsupported = self.info.unsupported + 1;
            if (self.info.missing_count < 16) {
                self.info.missing[self.info.missing_count] = insn;
                self.info.missing_count = self.info.missing_count + 1;
            }
            return true;
        };
        if (self.label_count != 0) {
            self.reach_labels();
        }
        if (which == .bra) {
            return self.branch(insn);
        }
        const guard = field(insn, 16, 3);
        const tracked = self.active != 0;
        const guarded = tracked or guard != 7 or bit(insn, 19);
        var merge: u32 = 0;
        if (guarded) {
            var condition = if (guard != 7 or bit(insn, 19)) self.read_pred(guard, bit(insn, 19)) else self.c_true;
            if (tracked) {
                condition = self.op(167, self.t_bool, &.{ self.op(61, self.t_bool, &.{self.active}), condition });
            }
            const then_label = self.id();
            merge = self.id();
            self.body.put(247, &.{ merge, 0 });
            self.body.put(250, &.{ condition, then_label, merge });
            self.body.put(248, &.{then_label});
        }
        var keep = true;
        if (which == .exit) {
            self.finish();
            keep = guarded;
        } else if (which == .kil) {
            self.body.put(252, &.{});
            self.terminated = true;
            keep = guarded;
        } else if (!self.float_ops(which, insn) and !self.compare_ops(which, insn) and !self.other_ops(which, insn) and !self.half_ops(which, insn)) {
            self.info.unsupported = self.info.unsupported + 1;
        }
        if (guarded) {
            if (!self.terminated) {
                self.body.put(249, &.{merge});
            }
            self.body.put(248, &.{merge});
            self.terminated = false;
        }
        return keep;
    }
};

pub fn translate(code: []const u64, stage: u32, out: []u32) Info {
    var builder: Builder = .{
        .decor = .{ .data = &decor_store },
        .decl = .{ .data = &decl_store },
        .vars = .{ .data = &vars_store },
        .body = .{ .data = &body_store },
        .stage = stage,
    };
    builder.setup();
    var finished = false;
    for (code, 0..) |insn, i| {
        if (i % 4 == 0) {
            continue;
        }
        builder.pc = @intCast(i * 8);
        if (!builder.instruction(insn)) {
            finished = true;
            break;
        }
    }
    if (!finished or !builder.terminated) {
        builder.finish();
    }
    var head: Words = .{ .data = out };
    const main_id = builder.id();
    const entry_label = builder.id();
    head.data[0] = 0x07230203;
    head.data[1] = 0x00010000;
    head.data[2] = 0;
    head.data[4] = 0;
    head.len = 5;
    head.put(17, &.{1});
    head.put(11, &.{ builder.glsl, 0x4C534C47, 0x6474732E, 0x3035342E, 0 });
    head.put(14, &.{ 0, 1 });
    var entry: [72]u32 = undefined;
    entry[0] = if (stage == STAGE_VERTEX) 0 else 4;
    entry[1] = main_id;
    entry[2] = 0x6E69616D;
    entry[3] = 0;
    for (0..builder.interface_count) |i| {
        entry[4 + i] = builder.interface[i];
    }
    head.put(15, entry[0 .. 4 + builder.interface_count]);
    if (stage == STAGE_FRAGMENT) {
        head.put(16, &.{ main_id, 7 });
    }
    for (0..builder.decor.len) |i| {
        head.data[head.len + i] = builder.decor.data[i];
    }
    head.len = head.len + builder.decor.len;
    for (0..builder.decl.len) |i| {
        head.data[head.len + i] = builder.decl.data[i];
    }
    head.len = head.len + builder.decl.len;
    head.put(54, &.{ builder.t_void, main_id, 0, builder.t_fn });
    head.put(248, &.{entry_label});
    for (0..builder.vars.len) |i| {
        head.data[head.len + i] = builder.vars.data[i];
    }
    head.len = head.len + builder.vars.len;
    for (0..builder.body.len) |i| {
        head.data[head.len + i] = builder.body.data[i];
    }
    head.len = head.len + builder.body.len;
    head.put(56, &.{});
    head.data[3] = builder.next_id;
    builder.info.words = head.len;
    return builder.info;
}
