// Port of VendorWorkaroundPass (vendor_workaround_pass.cpp): the NVIDIA byte swap addition bug seen in Super Mario RPG.
// IAdd32(ShiftLeftLogical32(IMul32?(BitFieldUExtract(x, 0, 16), y), 16), BitFieldUExtract(x, 16, 16)) becomes a BitwiseOr32.
const ir = @import("ir.zig");
const passes = @import("passes.zig");

fn inst_of(value: ir.Value) ?*ir.Inst {
    const resolved = ir.resolve(value);
    if (resolved.kind != .inst) {
        return null;
    }
    return &ir.insts[resolved.inst_index()];
}

fn is_imm(value: ir.Value, expected: u32) bool {
    const resolved = ir.resolve(value);
    return resolved.kind == .imm_u32 and resolved.u32_bits() == expected;
}

fn adding_byte_swaps(block: u32, index: u32) void {
    const inst = &ir.insts[index];
    const lhs_shl = inst_of(inst.args[0]) orelse return;
    const rhs_bfe = inst_of(inst.args[1]) orelse return;
    if (lhs_shl.opcode != .shift_left_logical32 or !is_imm(lhs_shl.args[1], 16)) {
        return;
    }
    if (rhs_bfe.opcode != .bit_field_u_extract or !is_imm(rhs_bfe.args[1], 16) or !is_imm(rhs_bfe.args[2], 16)) {
        return;
    }
    const lhs_mul = inst_of(lhs_shl.args[0]) orelse return;
    const lhs_mul_optional = lhs_mul.opcode == .bit_field_u_extract;
    if (lhs_mul.opcode != .i_mul32 and !lhs_mul_optional) {
        return;
    }
    const lhs_bfe = if (lhs_mul_optional) lhs_mul else (inst_of(lhs_mul.args[0]) orelse return);
    if (lhs_bfe.opcode != .bit_field_u_extract) {
        return;
    }
    if (!is_imm(lhs_bfe.args[1], 0) or !is_imm(lhs_bfe.args[2], 16)) {
        return;
    }
    const value = ir.make(block, index, .bitwise_or32, 0, &.{ inst.args[0], inst.args[1] });
    ir.replace_uses_with(index, value);
}

pub fn run() void {
    var i = passes.order_count;
    while (i > 0) {
        i -= 1;
        const block = passes.order[i];
        var index = ir.blocks[block].first;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == ir.NONE) {
                break;
            }
            const next = ir.insts[index].next;
            if (ir.insts[index].opcode == .i_add32) {
                adding_byte_swaps(block, index);
            }
            index = next;
        }
    }
}
