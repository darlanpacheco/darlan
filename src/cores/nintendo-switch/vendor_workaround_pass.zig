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
    const lhs_shl = if (inst_of(inst.args[0])) |value| value else return;
    const rhs_bfe = if (inst_of(inst.args[1])) |value| value else return;
    if (lhs_shl.opcode != .shift_left_logical32 or !is_imm(lhs_shl.args[1], 16)) {
        return;
    }
    if (rhs_bfe.opcode != .bit_field_u_extract or !is_imm(rhs_bfe.args[1], 16) or !is_imm(rhs_bfe.args[2], 16)) {
        return;
    }
    const lhs_mul = if (inst_of(lhs_shl.args[0])) |value| value else return;
    const lhs_mul_optional = lhs_mul.opcode == .bit_field_u_extract;
    if (lhs_mul.opcode != .i_mul32 and !lhs_mul_optional) {
        return;
    }
    var lhs_bfe = lhs_mul;
    if (!lhs_mul_optional) {
        lhs_bfe = if (inst_of(lhs_mul.args[0])) |value| value else return;
    }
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
    for (0..passes.order_count) |reverse| {
        const i = passes.order_count - 1 - reverse;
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
