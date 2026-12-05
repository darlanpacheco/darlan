const opcodes = @import("ir_opcodes.zig");

pub const Opcode = opcodes.Opcode;
pub const Type = opcodes.Type;

pub const NONE: u32 = 0xFFFFFFFF;
pub const MAX_INSTRUCTIONS: usize = 1 << 16;
pub const MAX_BLOCKS: usize = 2048;
pub const MAX_PHI_OPERANDS: usize = 1 << 14;
pub const MAX_NEIGHBORS: usize = 8;
pub const REG_ZERO: u32 = 255;
pub const PRED_TRUE: u32 = 7;

pub const Kind = enum(u8) { void, inst, reg, pred, attribute, patch, imm_u1, imm_u32, imm_u64, imm_f32, label };

pub const Value = struct {
    kind: Kind = .void,
    data: u64 = 0,

    pub fn is_empty(self: Value) bool {
        return self.kind == .void;
    }

    pub fn is_immediate(self: Value) bool {
        return self.kind == .imm_u1 or self.kind == .imm_u32 or self.kind == .imm_u64 or self.kind == .imm_f32;
    }

    pub fn is_inst(self: Value) bool {
        return self.kind == .inst;
    }

    pub fn inst_index(self: Value) u32 {
        return @intCast(self.data);
    }

    pub fn u32_bits(self: Value) u32 {
        return @truncate(self.data);
    }

    pub fn f32_value(self: Value) f32 {
        return @bitCast(@as(u32, @truncate(self.data)));
    }

    pub fn u1_value(self: Value) bool {
        return self.data != 0;
    }

    pub fn equals(self: Value, other: Value) bool {
        return self.kind == other.kind and self.data == other.data;
    }
};

pub fn imm_u1(value: bool) Value {
    return .{ .kind = .imm_u1, .data = @intFromBool(value) };
}

pub fn imm_u32(value: u32) Value {
    return .{ .kind = .imm_u32, .data = value };
}

pub fn imm_u64(value: u64) Value {
    return .{ .kind = .imm_u64, .data = value };
}

pub fn imm_f32(value: f32) Value {
    return .{ .kind = .imm_f32, .data = @as(u32, @bitCast(value)) };
}

pub fn reg(index: u32) Value {
    return .{ .kind = .reg, .data = index };
}

pub fn pred(index: u32) Value {
    return .{ .kind = .pred, .data = index };
}

pub fn attribute(index: u32) Value {
    return .{ .kind = .attribute, .data = index };
}

pub fn patch(index: u32) Value {
    return .{ .kind = .patch, .data = index };
}

pub fn label(block: u32) Value {
    return .{ .kind = .label, .data = block };
}

pub fn inst_value(index: u32) Value {
    return .{ .kind = .inst, .data = index };
}

pub const Inst = struct {
    opcode: Opcode = .void,
    flags: u32 = 0,
    args: [5]Value = @splat(.{}),
    arg_count: u8 = 0,
    uses: u32 = 0,
    block: u32 = NONE,
    prev: u32 = NONE,
    next: u32 = NONE,
    phi_first: u32 = NONE,
    phi_last: u32 = NONE,
    assoc: [4]u32 = @splat(NONE),
};

pub const PhiOperand = struct { block: u32, value: Value, next: u32 };

pub const Block = struct {
    first: u32 = NONE,
    last: u32 = NONE,
    predecessors: [MAX_NEIGHBORS]u32 = @splat(NONE),
    predecessor_count: u8 = 0,
    successors: [2]u32 = @splat(NONE),
    successor_count: u8 = 0,
    order: u32 = 0,
};

pub var insts: [MAX_INSTRUCTIONS]Inst = undefined;
pub var inst_count: usize = 0;
pub var blocks: [MAX_BLOCKS]Block = undefined;
pub var block_count: usize = 0;
pub var phi_operands: [MAX_PHI_OPERANDS]PhiOperand = undefined;
pub var phi_operand_count: usize = 0;

pub var overflow: bool = false;

pub fn reset() void {
    overflow = false;
    inst_count = 0;
    block_count = 0;
    phi_operand_count = 0;
}

pub fn new_block() u32 {
    if (block_count == MAX_BLOCKS) {
        overflow = true;
        block_count = MAX_BLOCKS - 1;
    }
    blocks[block_count] = .{};
    block_count = block_count + 1;
    return @intCast(block_count - 1);
}

pub fn add_edge(from: u32, to: u32) void {
    const source = &blocks[from];
    const target = &blocks[to];
    if (source.successor_count == 2 or target.predecessor_count == MAX_NEIGHBORS) {
        overflow = true;
        return;
    }
    source.successors[source.successor_count] = to;
    source.successor_count = source.successor_count + 1;
    target.predecessors[target.predecessor_count] = from;
    target.predecessor_count = target.predecessor_count + 1;
}

fn add_use(value: Value) void {
    if (value.kind == .inst) {
        insts[value.inst_index()].uses = insts[value.inst_index()].uses + 1;
    }
}

fn remove_use(value: Value) void {
    if (value.kind == .inst) {
        insts[value.inst_index()].uses = insts[value.inst_index()].uses - 1;
    }
}

pub fn resolve(value: Value) Value {
    var current = value;
    for (0..64) |_| {
        if (current.kind != .inst or insts[current.inst_index()].opcode != .identity) {
            break;
        }
        current = insts[current.inst_index()].args[0];
    }
    return current;
}

fn allocate(opcode: Opcode, block: u32) u32 {
    if (inst_count == MAX_INSTRUCTIONS) {
        overflow = true;
        inst_count = MAX_INSTRUCTIONS - 1;
    }
    insts[inst_count] = .{ .opcode = opcode, .block = block };
    inst_count = inst_count + 1;
    return @intCast(inst_count - 1);
}

fn link_before(block: u32, before: u32, index: u32) void {
    const target = &blocks[block];
    if (before == NONE) {
        insts[index].prev = target.last;
        insts[index].next = NONE;
        if (target.last != NONE) {
            insts[target.last].next = index;
        } else {
            target.first = index;
        }
        target.last = index;
        return;
    }
    const previous = insts[before].prev;
    insts[index].prev = previous;
    insts[index].next = before;
    insts[before].prev = index;
    if (previous != NONE) {
        insts[previous].next = index;
    } else {
        target.first = index;
    }
}

pub fn make(block: u32, before: u32, opcode: Opcode, flags: u32, args: []const Value) Value {
    const index = allocate(opcode, block);
    insts[index].flags = flags;
    insts[index].arg_count = @intCast(args.len);
    for (args, 0..) |argument, i| {
        insts[index].args[i] = argument;
        add_use(argument);
    }
    link_before(block, before, index);
    const slot: u32 = switch (opcode) {
        .get_zero_from_op => 0,
        .get_sign_from_op => 1,
        .get_carry_from_op => 2,
        .get_overflow_from_op => 3,
        else => NONE,
    };
    if (slot != NONE and args.len > 0 and args[0].kind == .inst) {
        insts[args[0].inst_index()].assoc[slot] = index;
    }
    return inst_value(index);
}

pub fn append(block: u32, opcode: Opcode, flags: u32, args: []const Value) Value {
    return make(block, NONE, opcode, flags, args);
}

pub fn set_arg(index: u32, slot: usize, value: Value) void {
    remove_use(insts[index].args[slot]);
    insts[index].args[slot] = value;
    add_use(value);
}

pub fn add_phi_operand(index: u32, from: u32, value: Value) void {
    if (phi_operand_count == MAX_PHI_OPERANDS) {
        overflow = true;
        phi_operand_count = MAX_PHI_OPERANDS - 1;
    }
    phi_operands[phi_operand_count] = .{ .block = from, .value = value, .next = NONE };
    const node: u32 = @intCast(phi_operand_count);
    phi_operand_count = phi_operand_count + 1;
    if (insts[index].phi_last == NONE) {
        insts[index].phi_first = node;
    } else {
        phi_operands[insts[index].phi_last].next = node;
    }
    insts[index].phi_last = node;
    add_use(value);
}

pub fn phi_value(node: u32) Value {
    return phi_operands[node].value;
}

pub fn set_phi_value(node: u32, value: Value) void {
    remove_use(phi_operands[node].value);
    phi_operands[node].value = value;
    add_use(value);
}

pub fn unlink(index: u32) void {
    const target = &blocks[insts[index].block];
    const previous = insts[index].prev;
    const following = insts[index].next;
    if (previous != NONE) {
        insts[previous].next = following;
    } else {
        target.first = following;
    }
    if (following != NONE) {
        insts[following].prev = previous;
    } else {
        target.last = previous;
    }
    insts[index].prev = NONE;
    insts[index].next = NONE;
}

pub fn invalidate(index: u32) void {
    for (0..insts[index].arg_count) |slot| {
        remove_use(insts[index].args[slot]);
        insts[index].args[slot] = .{};
    }
    var node = insts[index].phi_first;
    for (0..MAX_PHI_OPERANDS) |_| {
        if (node == NONE) {
            break;
        }
        remove_use(phi_operands[node].value);
        node = phi_operands[node].next;
    }
    insts[index].phi_first = NONE;
    insts[index].phi_last = NONE;
    insts[index].arg_count = 0;
    insts[index].opcode = .void;
    unlink(index);
}

pub fn replace_uses_with(index: u32, value: Value) void {
    const keep_block = insts[index].block;
    const keep_prev = insts[index].prev;
    const keep_next = insts[index].next;
    const keep_uses = insts[index].uses;
    for (0..insts[index].arg_count) |slot| {
        remove_use(insts[index].args[slot]);
        insts[index].args[slot] = .{};
    }
    insts[index].opcode = .identity;
    insts[index].arg_count = 1;
    insts[index].args[0] = value;
    insts[index].flags = 0;
    insts[index].block = keep_block;
    insts[index].prev = keep_prev;
    insts[index].next = keep_next;
    insts[index].uses = keep_uses;
    add_use(value);
}

pub fn value_type(value: Value) Type {
    return switch (value.kind) {
        .void => .void,
        .inst => opcodes.get_info(insts[value.inst_index()].opcode).result,
        .reg => .reg,
        .pred => .pred,
        .attribute => .attribute,
        .patch => .patch,
        .imm_u1 => .u1,
        .imm_u32 => .u32,
        .imm_u64 => .u64,
        .imm_f32 => .f32,
        .label => .void,
    };
}

pub fn has_side_effects(opcode: Opcode) bool {
    return opcodes.get_info(opcode).result == .void;
}
