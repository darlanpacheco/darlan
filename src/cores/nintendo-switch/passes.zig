const std = @import("std");
const ir = @import("ir.zig");
const global_memory = @import("global_memory_pass.zig");

const NONE = ir.NONE;
const Value = ir.Value;

const MAX_DEFS: usize = 1 << 15;
const MAX_INCOMPLETE: usize = 1 << 12;

pub const PHI_U32: u32 = 0;
pub const PHI_U1: u32 = 1;

const Def = struct { variable: u32, value: Value, next: u32 };

var defs: [MAX_DEFS]Def = undefined;
var def_count: usize = 0;
var block_defs: [ir.MAX_BLOCKS]u32 = undefined;
var sealed: [ir.MAX_BLOCKS]bool = undefined;
pub var reachable: [ir.MAX_BLOCKS]bool = undefined;
var unfilled: [ir.MAX_BLOCKS]u32 = undefined;
var incomplete_block: [MAX_INCOMPLETE]u32 = undefined;
var incomplete_variable: [MAX_INCOMPLETE]u32 = undefined;
var incomplete_phi: [MAX_INCOMPLETE]u32 = undefined;
var incomplete_count: usize = 0;
pub var order: [ir.MAX_BLOCKS]u32 = undefined;
pub var order_count: usize = 0;
pub var failed: bool = false;

const VAR_PRED: u32 = 256;
const VAR_GOTO: u32 = 264;

fn variable_default(variable: u32) Value {
    return if (variable < VAR_PRED) ir.imm_u32(0) else ir.imm_u1(false);
}

fn variable_type(variable: u32) u32 {
    return if (variable < VAR_PRED) PHI_U32 else PHI_U1;
}

fn write_def(block: u32, variable: u32, value: Value) void {
    if (def_count == MAX_DEFS) {
        failed = true;
        return;
    }
    var node = block_defs[block];
    for (0..MAX_DEFS) |_| {
        if (node == NONE) {
            break;
        }
        if (defs[node].variable == variable) {
            defs[node].value = value;
            return;
        }
        node = defs[node].next;
    }
    defs[def_count] = .{ .variable = variable, .value = value, .next = block_defs[block] };
    block_defs[block] = @intCast(def_count);
    def_count = def_count + 1;
}

fn find_def(block: u32, variable: u32) ?Value {
    var node = block_defs[block];
    for (0..MAX_DEFS) |_| {
        if (node == NONE) {
            break;
        }
        if (defs[node].variable == variable) {
            return defs[node].value;
        }
        node = defs[node].next;
    }
    return null;
}

fn reachable_predecessors(block: u32) u32 {
    var count: u32 = 0;
    for (0..ir.blocks[block].predecessor_count) |i| {
        if (reachable[ir.blocks[block].predecessors[i]]) {
            count = count + 1;
        }
    }
    return count;
}

fn first_reachable_predecessor(block: u32) u32 {
    for (0..ir.blocks[block].predecessor_count) |i| {
        if (reachable[ir.blocks[block].predecessors[i]]) {
            return ir.blocks[block].predecessors[i];
        }
    }
    return NONE;
}

fn new_phi(block: u32, variable: u32) Value {
    return ir.make(block, ir.blocks[block].first, .phi, variable_type(variable), &.{});
}

fn add_phi_operands(variable: u32, phi: Value) void {
    const block = ir.insts[phi.inst_index()].block;
    for (0..ir.blocks[block].predecessor_count) |i| {
        const predecessor = ir.blocks[block].predecessors[i];
        if (reachable[predecessor]) {
            ir.add_phi_operand(phi.inst_index(), predecessor, read_variable(variable, predecessor));
        }
    }
}

fn read_variable(variable: u32, block: u32) Value {
    if (find_def(block, variable)) |value| {
        return value;
    }
    var value: Value = undefined;
    if (!sealed[block]) {
        value = new_phi(block, variable);
        if (incomplete_count == MAX_INCOMPLETE) {
            failed = true;
            return variable_default(variable);
        }
        incomplete_block[incomplete_count] = block;
        incomplete_variable[incomplete_count] = variable;
        incomplete_phi[incomplete_count] = value.inst_index();
        incomplete_count = incomplete_count + 1;
    } else {
        const count = reachable_predecessors(block);
        if (count == 0) {
            value = variable_default(variable);
        } else if (count == 1) {
            value = read_variable(variable, first_reachable_predecessor(block));
        } else {
            value = new_phi(block, variable);
            write_def(block, variable, value);
            add_phi_operands(variable, value);
        }
    }
    write_def(block, variable, value);
    return value;
}

fn seal_block(block: u32) void {
    for (0..incomplete_count) |i| {
        if (incomplete_block[i] == block) {
            add_phi_operands(incomplete_variable[i], ir.inst_value(incomplete_phi[i]));
        }
    }
    sealed[block] = true;
}

fn compute_order(entry: u32) void {
    var stack: [ir.MAX_BLOCKS]u32 = undefined;
    var cursor: [ir.MAX_BLOCKS]u8 = undefined;
    var visited: [ir.MAX_BLOCKS]bool = @splat(false);
    var post: [ir.MAX_BLOCKS]u32 = undefined;
    var post_count: usize = 0;
    var depth: usize = 0;
    stack[0] = entry;
    cursor[0] = 0;
    visited[entry] = true;
    depth = 1;
    for (0..ir.MAX_BLOCKS * 4) |_| {
        if (depth == 0) {
            break;
        }
        const block = stack[depth - 1];
        if (cursor[depth - 1] < ir.blocks[block].successor_count) {
            const next = ir.blocks[block].successors[cursor[depth - 1]];
            cursor[depth - 1] = cursor[depth - 1] + 1;
            if (!visited[next]) {
                visited[next] = true;
                stack[depth] = next;
                cursor[depth] = 0;
                depth = depth + 1;
            }
        } else {
            post[post_count] = block;
            post_count = post_count + 1;
            depth = depth - 1;
        }
    }
    order_count = post_count;
    for (0..post_count) |i| {
        order[i] = post[post_count - 1 - i];
    }
    for (0..ir.block_count) |i| {
        reachable[i] = visited[i];
    }
}

fn ssa_rewrite(entry: u32) void {
    def_count = 0;
    incomplete_count = 0;
    failed = false;
    for (0..ir.block_count) |i| {
        block_defs[i] = NONE;
        sealed[i] = false;
    }
    compute_order(entry);
    for (0..order_count) |i| {
        const block = order[i];
        unfilled[block] = reachable_predecessors(block);
    }
    for (0..order_count) |i| {
        const block = order[i];
        if (unfilled[block] == 0) {
            seal_block(block);
        }
    }
    for (0..order_count) |i| {
        const block = order[i];
        var index = ir.blocks[block].first;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == NONE or failed) {
                break;
            }
            const following = ir.insts[index].next;
            const inst = &ir.insts[index];
            switch (inst.opcode) {
                .get_register => ir.replace_uses_with(index, read_variable(@intCast(inst.args[0].data), block)),
                .get_pred => ir.replace_uses_with(index, read_variable(VAR_PRED + @as(u32, @intCast(inst.args[0].data)), block)),
                .get_goto_variable => ir.replace_uses_with(index, read_variable(VAR_GOTO + inst.args[0].u32_bits(), block)),
                .set_register => {
                    write_def(block, @intCast(inst.args[0].data), ir.resolve(inst.args[1]));
                    ir.invalidate(index);
                },
                .set_pred => {
                    write_def(block, VAR_PRED + @as(u32, @intCast(inst.args[0].data)), ir.resolve(inst.args[1]));
                    ir.invalidate(index);
                },
                .set_goto_variable => {
                    write_def(block, VAR_GOTO + inst.args[0].u32_bits(), ir.resolve(inst.args[1]));
                    ir.invalidate(index);
                },
                else => {},
            }
            index = following;
        }
        for (0..ir.blocks[block].successor_count) |s| {
            const successor = ir.blocks[block].successors[s];
            if (unfilled[successor] > 0) {
                unfilled[successor] = unfilled[successor] - 1;
                if (unfilled[successor] == 0) {
                    seal_block(successor);
                }
            }
        }
    }
}

fn resolve_arguments(index: u32) void {
    const inst = &ir.insts[index];
    for (0..inst.arg_count) |slot| {
        const current = inst.args[slot];
        const resolved = ir.resolve(current);
        if (!resolved.equals(current)) {
            ir.set_arg(index, slot, resolved);
        }
    }
    var node = inst.phi_first;
    for (0..ir.MAX_PHI_OPERANDS) |_| {
        if (node == NONE) {
            break;
        }
        const current = ir.phi_value(node);
        const resolved = ir.resolve(current);
        if (!resolved.equals(current)) {
            ir.set_phi_value(node, resolved);
        }
        node = ir.phi_operands[node].next;
    }
}

fn remove_trivial_phis() void {
    for (0..32) |_| {
        var changed = false;
        for (0..order_count) |i| {
            var index = ir.blocks[order[i]].first;
            for (0..ir.MAX_INSTRUCTIONS) |_| {
                if (index == NONE) {
                    break;
                }
                const following = ir.insts[index].next;
                if (ir.insts[index].opcode == .phi) {
                    var same: Value = .{};
                    var trivial = true;
                    var node = ir.insts[index].phi_first;
                    for (0..ir.MAX_PHI_OPERANDS) |_| {
                        if (node == NONE) {
                            break;
                        }
                        const value = ir.resolve(ir.phi_value(node));
                        const self_value = value.kind == .inst and value.inst_index() == index;
                        if (!self_value) {
                            if (same.is_empty()) {
                                same = value;
                            } else if (!same.equals(value)) {
                                trivial = false;
                                break;
                            }
                        }
                        node = ir.phi_operands[node].next;
                    }
                    if (trivial) {
                        if (same.is_empty()) {
                            same = if (ir.insts[index].flags == PHI_U1) ir.imm_u1(false) else ir.imm_u32(0);
                        }
                        ir.replace_uses_with(index, same);
                        changed = true;
                    }
                }
                index = following;
            }
        }
        if (!changed) {
            break;
        }
    }
}

fn identity_removal() void {
    for (0..order_count) |i| {
        var index = ir.blocks[order[i]].first;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == NONE) {
                break;
            }
            resolve_arguments(index);
            index = ir.insts[index].next;
        }
    }
    for (0..order_count) |i| {
        var index = ir.blocks[order[i]].first;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == NONE) {
                break;
            }
            const following = ir.insts[index].next;
            if (ir.insts[index].opcode == .identity) {
                ir.invalidate(index);
            }
            index = following;
        }
    }
}

fn fold(index: u32) void {
    const inst = &ir.insts[index];
    const a = if (inst.arg_count > 0) inst.args[0] else Value{};
    const b = if (inst.arg_count > 1) inst.args[1] else Value{};
    switch (inst.opcode) {
        .bit_cast_f32_u32 => {
            if (a.kind == .imm_u32) {
                ir.replace_uses_with(index, ir.imm_f32(@bitCast(a.u32_bits())));
            } else if (a.is_inst() and ir.insts[a.inst_index()].opcode == .bit_cast_u32_f32) {
                ir.replace_uses_with(index, ir.insts[a.inst_index()].args[0]);
            }
        },
        .bit_cast_u32_f32 => {
            if (a.kind == .imm_f32) {
                ir.replace_uses_with(index, ir.imm_u32(a.u32_bits()));
            } else if (a.is_inst() and ir.insts[a.inst_index()].opcode == .bit_cast_f32_u32) {
                ir.replace_uses_with(index, ir.insts[a.inst_index()].args[0]);
            }
        },
        .i_add32 => {
            if (a.kind == .imm_u32 and b.kind == .imm_u32) {
                ir.replace_uses_with(index, ir.imm_u32(a.u32_bits() +% b.u32_bits()));
            } else if (a.kind == .imm_u32 and a.u32_bits() == 0) {
                ir.replace_uses_with(index, b);
            } else if (b.kind == .imm_u32 and b.u32_bits() == 0) {
                ir.replace_uses_with(index, a);
            }
        },
        .logical_not => {
            if (a.kind == .imm_u1) {
                ir.replace_uses_with(index, ir.imm_u1(!a.u1_value()));
            } else if (a.is_inst() and ir.insts[a.inst_index()].opcode == .logical_not) {
                ir.replace_uses_with(index, ir.insts[a.inst_index()].args[0]);
            }
        },
        .logical_and => {
            if (a.kind == .imm_u1) {
                ir.replace_uses_with(index, if (a.u1_value()) b else ir.imm_u1(false));
            } else if (b.kind == .imm_u1) {
                ir.replace_uses_with(index, if (b.u1_value()) a else ir.imm_u1(false));
            }
        },
        .logical_or => {
            if (a.kind == .imm_u1) {
                ir.replace_uses_with(index, if (a.u1_value()) ir.imm_u1(true) else b);
            } else if (b.kind == .imm_u1) {
                ir.replace_uses_with(index, if (b.u1_value()) ir.imm_u1(true) else a);
            }
        },
        else => {},
    }
}

fn constant_propagation() void {
    for (0..order_count) |i| {
        var index = ir.blocks[order[i]].first;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == NONE) {
                break;
            }
            const following = ir.insts[index].next;
            resolve_arguments(index);
            fold(index);
            index = following;
        }
    }
}

// Inst::MayHaveSideEffects of Eden: every atomic modifies memory even when its result is unused.
const atomic_effect: [@typeInfo(ir.Opcode).@"enum".field_names.len]bool = blk: {
    @setEvalBranchQuota(1000000);
    const names = @typeInfo(ir.Opcode).@"enum".field_names;
    var table: [names.len]bool = @splat(false);
    for (names) |name| {
        table[@backingInt(@field(ir.Opcode, name))] = std.mem.indexOf(u8, name, "atomic") != null;
    }
    break :blk table;
};

fn has_effect(opcode: ir.Opcode) bool {
    return ir.has_side_effects(opcode) or opcode == .condition_ref or atomic_effect[@backingInt(opcode)];
}

fn dead_code() void {
    var position = order_count;
    for (0..ir.MAX_BLOCKS) |_| {
        if (position == 0) {
            break;
        }
        position = position - 1;
        var index = ir.blocks[order[position]].last;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == NONE) {
                break;
            }
            const previous = ir.insts[index].prev;
            if (!has_effect(ir.insts[index].opcode) and ir.insts[index].uses == 0) {
                ir.invalidate(index);
            }
            index = previous;
        }
    }
}

pub fn run(entry: u32) bool {
    ssa_rewrite(entry);
    if (failed) {
        return false;
    }
    remove_trivial_phis();
    identity_removal();
    constant_propagation();
    identity_removal();
    dead_code();
    dead_code();
    global_memory.run();
    dead_code();
    return true;
}
