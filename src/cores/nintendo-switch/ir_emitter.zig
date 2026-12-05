const ir = @import("ir.zig");

pub const Value = ir.Value;

pub var unsupported: bool = false;

pub const Emitter = struct {
    block: u32,
    before: u32 = ir.NONE,

    pub fn inst(self: Emitter, opcode: ir.Opcode, args: []const Value) Value {
        return ir.make(self.block, self.before, opcode, 0, args);
    }

    pub fn inst_flags(self: Emitter, opcode: ir.Opcode, flags: u32, args: []const Value) Value {
        return ir.make(self.block, self.before, opcode, flags, args);
    }

    pub fn prologue(self: Emitter) void {
        _ = self.inst(.prologue, &.{});
    }

    pub fn epilogue(self: Emitter) void {
        _ = self.inst(.epilogue, &.{});
    }

    pub fn demote_to_helper_invocation(self: Emitter) void {
        _ = self.inst(.demote_to_helper_invocation, &.{});
    }

    pub fn condition_ref(self: Emitter, value: Value) Value {
        return self.inst(.condition_ref, &.{value});
    }

    pub fn get_reg(self: Emitter, index: u32) Value {
        if (index == ir.REG_ZERO) {
            return ir.imm_u32(0);
        }
        return self.inst(.get_register, &.{ir.reg(index)});
    }

    pub fn set_reg(self: Emitter, index: u32, value: Value) void {
        if (index == ir.REG_ZERO) {
            return;
        }
        _ = self.inst(.set_register, &.{ ir.reg(index), value });
    }

    pub fn get_pred(self: Emitter, index: u32, negated: bool) Value {
        if (index == ir.PRED_TRUE) {
            return ir.imm_u1(!negated);
        }
        const value = self.inst(.get_pred, &.{ir.pred(index)});
        if (negated) {
            return self.logical_not(value);
        }
        return value;
    }

    pub fn set_pred(self: Emitter, index: u32, value: Value) void {
        if (index != ir.PRED_TRUE) {
            _ = self.inst(.set_pred, &.{ ir.pred(index), value });
        }
    }

    pub fn get_goto_variable(self: Emitter, id: u32) Value {
        return self.inst(.get_goto_variable, &.{ir.imm_u32(id)});
    }

    pub fn set_goto_variable(self: Emitter, id: u32, value: Value) void {
        _ = self.inst(.set_goto_variable, &.{ ir.imm_u32(id), value });
    }

    pub fn logical_or(self: Emitter, a: Value, b: Value) Value {
        return self.inst(.logical_or, &.{ a, b });
    }

    pub fn logical_and(self: Emitter, a: Value, b: Value) Value {
        return self.inst(.logical_and, &.{ a, b });
    }

    pub fn logical_not(self: Emitter, value: Value) Value {
        return self.inst(.logical_not, &.{value});
    }

    pub fn i_equal(self: Emitter, a: Value, b: Value) Value {
        return self.inst(.i_equal, &.{ a, b });
    }

    pub fn i_add(self: Emitter, a: Value, b: Value) Value {
        return self.inst(.i_add32, &.{ a, b });
    }

    pub fn get_z_flag(self: Emitter) Value {
        return self.inst(.get_z_flag, &.{});
    }

    pub fn get_s_flag(self: Emitter) Value {
        return self.inst(.get_s_flag, &.{});
    }

    pub fn get_c_flag(self: Emitter) Value {
        return self.inst(.get_c_flag, &.{});
    }

    pub fn get_o_flag(self: Emitter) Value {
        return self.inst(.get_o_flag, &.{});
    }

    pub fn set_z_flag(self: Emitter, value: Value) void {
        _ = self.inst(.set_z_flag, &.{value});
    }

    pub fn set_s_flag(self: Emitter, value: Value) void {
        _ = self.inst(.set_s_flag, &.{value});
    }

    pub fn set_c_flag(self: Emitter, value: Value) void {
        _ = self.inst(.set_c_flag, &.{value});
    }

    pub fn set_o_flag(self: Emitter, value: Value) void {
        _ = self.inst(.set_o_flag, &.{value});
    }

    pub fn reset_c_flag(self: Emitter) void {
        self.set_c_flag(ir.imm_u1(false));
    }

    pub fn reset_o_flag(self: Emitter) void {
        self.set_o_flag(ir.imm_u1(false));
    }

    pub fn get_zero_from_op(self: Emitter, op: Value) Value {
        return self.inst(.get_zero_from_op, &.{op});
    }

    pub fn get_sign_from_op(self: Emitter, op: Value) Value {
        return self.inst(.get_sign_from_op, &.{op});
    }

    pub fn get_carry_from_op(self: Emitter, op: Value) Value {
        return self.inst(.get_carry_from_op, &.{op});
    }

    pub fn get_overflow_from_op(self: Emitter, op: Value) Value {
        return self.inst(.get_overflow_from_op, &.{op});
    }

    pub fn select_u32(self: Emitter, cond: Value, a: Value, b: Value) Value {
        return self.inst(.select_u32, &.{ cond, a, b });
    }

    pub fn get_flow_test(self: Emitter, flow_test: u32) Value {
        switch (flow_test) {
            0 => return ir.imm_u1(false),
            1 => return self.logical_xor(self.logical_and(self.get_s_flag(), self.logical_not(self.get_z_flag())), self.get_o_flag()),
            2 => return self.logical_and(self.logical_not(self.get_s_flag()), self.get_z_flag()),
            3 => return self.logical_xor(self.get_s_flag(), self.logical_or(self.get_z_flag(), self.get_o_flag())),
            4 => return self.logical_and(self.logical_xor(self.logical_not(self.get_s_flag()), self.get_o_flag()), self.logical_not(self.get_z_flag())),
            5 => return self.logical_not(self.get_z_flag()),
            6 => return self.logical_not(self.logical_xor(self.get_s_flag(), self.get_o_flag())),
            7 => return self.logical_or(self.logical_not(self.get_s_flag()), self.logical_not(self.get_z_flag())),
            8 => return self.logical_and(self.get_s_flag(), self.get_z_flag()),
            9 => return self.logical_xor(self.get_s_flag(), self.get_o_flag()),
            10 => return self.get_z_flag(),
            11 => return self.logical_or(self.logical_xor(self.get_s_flag(), self.get_o_flag()), self.get_z_flag()),
            12 => return self.logical_xor(self.logical_not(self.get_s_flag()), self.logical_or(self.get_z_flag(), self.get_o_flag())),
            13 => return self.logical_or(self.get_s_flag(), self.logical_not(self.get_z_flag())),
            14 => return self.logical_xor(self.logical_or(self.logical_not(self.get_s_flag()), self.get_z_flag()), self.get_o_flag()),
            15 => return ir.imm_u1(true),
            16 => return self.logical_not(self.get_o_flag()),
            17 => return self.logical_not(self.get_c_flag()),
            18 => return self.logical_not(self.get_s_flag()),
            19 => return self.logical_or(self.get_z_flag(), self.logical_not(self.get_c_flag())),
            20 => return self.logical_and(self.get_c_flag(), self.logical_not(self.get_z_flag())),
            21 => return self.get_s_flag(),
            22 => return self.get_c_flag(),
            23 => return self.get_o_flag(),
            28 => return ir.imm_u1(false),
            30 => return self.logical_or(self.get_s_flag(), self.get_z_flag()),
            31 => return self.logical_and(self.logical_not(self.get_s_flag()), self.logical_not(self.get_z_flag())),
            else => {
                unsupported = true;
                return ir.imm_u1(false);
            },
        }
    }

    pub fn logical_xor(self: Emitter, a: Value, b: Value) Value {
        return self.inst(.logical_xor, &.{ a, b });
    }

    pub fn condition(self: Emitter, flow_test: u32, pred_index: u32, negated: bool) Value {
        const predicate = self.get_pred(pred_index, negated);
        if (flow_test == 15) {
            return predicate;
        }
        return self.logical_and(predicate, self.get_flow_test(flow_test));
    }
};
