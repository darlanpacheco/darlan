const maxwell = @import("maxwell.zig");

pub const NONE: u32 = 0xFFFFFFFF;
pub const MAX_BLOCKS: usize = 1024;
pub const MAX_FUNCTIONS: usize = 16;
pub const MAX_LABELS: usize = 256;
pub const STACK_DEPTH: usize = 16;

pub const FLOW_TEST_F: u32 = 0;
pub const FLOW_TEST_T: u32 = 15;
pub const PRED_TRUE: u32 = 7;

pub const EndClass = enum { branch, exit, @"return", call, kill };
pub const Token = enum { ssy, pbk, pexit, pret, pcnt, plongjmp };

pub const Condition = struct {
    flow_test: u32 = FLOW_TEST_T,
    pred: u32 = PRED_TRUE,
    negated: bool = false,

    pub fn is_true(self: Condition) bool {
        return self.flow_test == FLOW_TEST_T and self.pred == PRED_TRUE and !self.negated;
    }

    pub fn is_false(self: Condition) bool {
        return self.flow_test == FLOW_TEST_T and self.pred == PRED_TRUE and self.negated;
    }
};

const ALWAYS: Condition = .{};

pub const Stack = struct {
    tokens: [STACK_DEPTH]Token = undefined,
    targets: [STACK_DEPTH]u32 = undefined,
    len: usize = 0,

    fn push(self: *Stack, token: Token, target: u32) void {
        if (self.len == STACK_DEPTH) {
            failed = true;
            return;
        }
        self.tokens[self.len] = token;
        self.targets[self.len] = target;
        self.len = self.len + 1;
    }

    fn find(self: *const Stack, token: Token) usize {
        var index = self.len;
        for (0..STACK_DEPTH) |_| {
            if (index == 0) {
                break;
            }
            index = index - 1;
            if (self.tokens[index] == token) {
                return index;
            }
        }
        return NONE;
    }

    fn peek(self: *const Stack, token: Token) u32 {
        const index = self.find(token);
        if (index == NONE) {
            return NONE;
        }
        return self.targets[index];
    }

    fn remove(self: *const Stack, token: Token) Stack {
        var result = self.*;
        const index = self.find(token);
        if (index != NONE) {
            result.len = index;
        }
        return result;
    }
};

pub const Block = struct {
    begin: u32 = 0,
    end: u32 = 0,
    end_class: EndClass = .branch,
    cond: Condition = ALWAYS,
    stack: Stack = .{},
    branch_true: u32 = NONE,
    branch_false: u32 = NONE,
    function_call: u32 = NONE,
    return_block: u32 = NONE,
};

const Label = struct { address: u32, block: u32, stack: Stack };

pub const Function = struct {
    entrypoint: u32 = 0,
    blocks: [MAX_BLOCKS]u32 = undefined,
    block_count: usize = 0,
    labels: [MAX_LABELS]Label = undefined,
    label_count: usize = 0,
};

pub var blocks: [MAX_BLOCKS]Block = undefined;
pub var block_count: usize = 0;
pub var functions: [MAX_FUNCTIONS]Function = undefined;
pub var function_count: usize = 0;
pub var failed: bool = false;

var code: []const u64 = &.{};

pub fn step(pc: u32) u32 {
    return pc + 8 + (if (pc % 32 == 24) @as(u32, 8) else 0);
}

fn back(pc: u32) u32 {
    return pc - 8 - (if (pc % 32 == 8) @as(u32, 8) else 0);
}

pub fn align_location(offset: u32) u32 {
    return offset + (if (offset % 32 == 0) @as(u32, 8) else 0);
}

fn advance(pc: u32, count: u32) u32 {
    var result = pc;
    for (0..count) |_| {
        result = step(result);
    }
    return result;
}

fn virtual_of(pc: u32) u32 {
    return pc - 4;
}

fn is_virtual(pc: u32) bool {
    return pc % 8 == 4;
}

fn instruction(pc: u32) u64 {
    const index: usize = pc / 8;
    if (index >= code.len) {
        failed = true;
        return 0;
    }
    return code[index];
}

fn branch_offset(pc: u32, insn: u64) u32 {
    const raw: u32 = @intCast((insn >> 20) & 0xFFFFFF);
    const signed: i32 = (@as(i32, @bitCast(raw << 8))) >> 8;
    return align_location(pc +% @as(u32, @bitCast(signed)) +% 8);
}

fn branch_absolute(insn: u64) u32 {
    return align_location(@intCast((insn >> 20) & 0xFFFFFFFF));
}

fn flow_test_of(insn: u64) u32 {
    return @intCast(insn & 0x1F);
}

fn predicate_index(insn: u64) u32 {
    return @intCast((insn >> 16) & 7);
}

fn predicate_negated(insn: u64) bool {
    return ((insn >> 19) & 1) != 0;
}

fn predicate_true(insn: u64) bool {
    return predicate_index(insn) == PRED_TRUE and !predicate_negated(insn);
}

fn predicate_false(insn: u64) bool {
    return predicate_index(insn) == PRED_TRUE and predicate_negated(insn);
}

fn token_of(opcode: maxwell.Opcode) Token {
    return switch (opcode) {
        .pbk, .brk => .pbk,
        .pcnt, .cont => .pcnt,
        .pexit, .exit => .pexit,
        .plongjmp, .longjmp => .plongjmp,
        .ssy, .sync => .ssy,
        else => .pret,
    };
}

fn has_flow_test(opcode: maxwell.Opcode) bool {
    return switch (opcode) {
        .cal, .jcal => false,
        else => true,
    };
}

fn is_absolute_jump(opcode: maxwell.Opcode) bool {
    return opcode == .jcal or opcode == .jmp or opcode == .jmx;
}

fn new_block(begin: u32, stack: Stack) u32 {
    if (block_count == MAX_BLOCKS) {
        failed = true;
        return 0;
    }
    blocks[block_count] = .{ .begin = begin, .end = begin, .stack = stack };
    block_count = block_count + 1;
    return @intCast(block_count - 1);
}

fn add_function(entrypoint: u32) u32 {
    if (function_count == MAX_FUNCTIONS) {
        failed = true;
        return 0;
    }
    const index = function_count;
    function_count = function_count + 1;
    functions[index].entrypoint = entrypoint;
    functions[index].block_count = 0;
    functions[index].label_count = 0;
    const first = new_block(entrypoint, .{});
    functions[index].labels[0] = .{ .address = entrypoint, .block = first, .stack = .{} };
    functions[index].label_count = 1;
    return @intCast(index);
}

fn insert_block(function: *Function, index: u32) void {
    if (function.block_count == MAX_BLOCKS) {
        failed = true;
        return;
    }
    var position = function.block_count;
    for (0..MAX_BLOCKS) |_| {
        if (position == 0 or blocks[function.blocks[position - 1]].begin <= blocks[index].begin) {
            break;
        }
        function.blocks[position] = function.blocks[position - 1];
        position = position - 1;
    }
    function.blocks[position] = index;
    function.block_count = function.block_count + 1;
}

fn find_exact(function: *const Function, pc: u32) usize {
    for (0..function.block_count) |i| {
        if (blocks[function.blocks[i]].begin == pc) {
            return i;
        }
    }
    return NONE;
}

fn find_containing(function: *const Function, pc: u32) usize {
    for (0..function.block_count) |i| {
        const block = &blocks[function.blocks[i]];
        if (pc >= block.begin and pc < block.end) {
            return i;
        }
    }
    return NONE;
}

fn upper_bound(function: *const Function, pc: u32) usize {
    for (0..function.block_count) |i| {
        if (blocks[function.blocks[i]].begin > pc) {
            return i;
        }
    }
    return NONE;
}

fn add_label(block: u32, stack: Stack, pc: u32, function_id: u32) u32 {
    const function = &functions[function_id];
    if (blocks[block].begin == pc) {
        return block;
    }
    const exact = find_exact(function, pc);
    if (exact != NONE) {
        if (exact > 0) {
            const previous = function.blocks[exact - 1];
            if (virtual_of(blocks[function.blocks[exact]].begin) == blocks[previous].begin) {
                return previous;
            }
        }
        return function.blocks[exact];
    }
    for (0..function.label_count) |i| {
        if (function.labels[i].address == pc) {
            return function.labels[i].block;
        }
    }
    if (function.label_count == MAX_LABELS) {
        failed = true;
        return block;
    }
    const created = new_block(pc, stack);
    function.labels[function.label_count] = .{ .address = pc, .block = created, .stack = stack };
    function.label_count = function.label_count + 1;
    return created;
}

fn split(old_index: u32, new_index: u32, pc: u32) void {
    const old = blocks[old_index];
    blocks[new_index] = old;
    blocks[new_index].begin = pc;
    blocks[old_index] = .{
        .begin = old.begin,
        .end = pc,
        .end_class = .branch,
        .cond = ALWAYS,
        .stack = old.stack,
        .branch_true = new_index,
        .branch_false = NONE,
    };
}

fn inspect_visited(function_id: u32, label: Label) bool {
    const function = &functions[function_id];
    const found = find_containing(function, label.address);
    if (found == NONE) {
        return false;
    }
    const visited = function.blocks[found];
    if (blocks[visited].begin == label.address) {
        failed = true;
        return true;
    }
    split(visited, label.block, label.address);
    insert_block(function, label.block);
    return true;
}

fn analyze_condition(block: u32, function_id: u32, pc: u32, end_class: EndClass, cond: Condition) void {
    if (blocks[block].begin != pc) {
        blocks[block].end = pc;
        blocks[block].cond = ALWAYS;
        blocks[block].branch_true = add_label(block, blocks[block].stack, pc, function_id);
        blocks[block].branch_false = NONE;
        return;
    }
    const conditional = new_block(pc, .{});
    const original = blocks[block];
    blocks[conditional] = original;
    const virtual_begin = virtual_of(original.begin);
    blocks[block] = .{
        .begin = virtual_begin,
        .end = virtual_begin,
        .end_class = .branch,
        .stack = original.stack,
        .cond = cond,
        .branch_true = conditional,
        .branch_false = NONE,
    };
    blocks[conditional].end = step(pc);
    blocks[conditional].end_class = end_class;
    const endif = add_label(conditional, blocks[block].stack, step(pc), function_id);
    blocks[block].branch_false = endif;
    if (end_class == .branch or end_class == .kill) {
        blocks[conditional].cond = ALWAYS;
        blocks[conditional].branch_true = endif;
        blocks[conditional].branch_false = NONE;
    }
    insert_block(&functions[function_id], conditional);
}

fn analyze_branch(block: u32, function_id: u32, pc: u32, insn: u64, opcode: maxwell.Opcode) bool {
    if (((insn >> 5) & 1) != 0) {
        failed = true;
        return false;
    }
    if (predicate_false(insn)) {
        return false;
    }
    const flow_test = if (has_flow_test(opcode)) flow_test_of(insn) else FLOW_TEST_T;
    if (!predicate_true(insn) or flow_test != FLOW_TEST_T) {
        blocks[block].cond = .{ .flow_test = flow_test, .pred = predicate_index(insn), .negated = predicate_negated(insn) };
        blocks[block].branch_false = add_label(block, blocks[block].stack, step(pc), function_id);
    } else {
        blocks[block].cond = ALWAYS;
    }
    return true;
}

fn analyze_exit(block: u32, function_id: u32, pc: u32, insn: u64) bool {
    const flow_test = flow_test_of(insn);
    if (predicate_false(insn) or flow_test == FLOW_TEST_F) {
        return false;
    }
    if (!predicate_true(insn) or flow_test != FLOW_TEST_T) {
        if (blocks[block].stack.peek(.pexit) != NONE) {
            failed = true;
        }
        const cond: Condition = .{ .flow_test = flow_test, .pred = predicate_index(insn), .negated = predicate_negated(insn) };
        analyze_condition(block, function_id, pc, .exit, cond);
        return true;
    }
    const exit_pc = blocks[block].stack.peek(.pexit);
    if (exit_pc != NONE) {
        const popped = blocks[block].stack.remove(.pexit);
        blocks[block].cond = ALWAYS;
        blocks[block].branch_true = add_label(block, popped, exit_pc, function_id);
        blocks[block].branch_false = NONE;
        return true;
    }
    blocks[block].end = step(pc);
    blocks[block].end_class = .exit;
    return true;
}

fn analyze_instruction(block: u32, function_id: u32, pc: u32) bool {
    const insn = instruction(pc);
    const opcode = if (maxwell.decode(insn)) |found| found else {
        failed = true;
        return true;
    };
    switch (opcode) {
        .bra, .jmp, .ret => {
            if (!analyze_branch(block, function_id, pc, insn, opcode)) {
                return false;
            }
            if (opcode == .ret) {
                blocks[block].end_class = .@"return";
            } else {
                const target = if (is_absolute_jump(opcode)) branch_absolute(insn) else branch_offset(pc, insn);
                blocks[block].branch_true = add_label(block, blocks[block].stack, target, function_id);
            }
            blocks[block].end = pc;
            return true;
        },
        .brk, .cont, .longjmp, .sync => {
            if (!analyze_branch(block, function_id, pc, insn, opcode)) {
                return false;
            }
            const token = token_of(opcode);
            const target = blocks[block].stack.peek(token);
            if (target == NONE) {
                failed = true;
                return true;
            }
            const popped = blocks[block].stack.remove(token);
            blocks[block].branch_true = add_label(block, popped, target, function_id);
            blocks[block].end = pc;
            return true;
        },
        .kil => {
            const cond: Condition = .{ .flow_test = flow_test_of(insn), .pred = predicate_index(insn), .negated = predicate_negated(insn) };
            analyze_condition(block, function_id, pc, .kill, cond);
            return true;
        },
        .pbk, .pcnt, .pexit, .plongjmp, .ssy => {
            blocks[block].stack.push(token_of(opcode), branch_offset(pc, insn));
            return false;
        },
        .exit => return analyze_exit(block, function_id, pc, insn),
        .cal, .jcal => {
            const target = if (is_absolute_jump(opcode)) branch_absolute(insn) else branch_offset(pc, insn);
            var call_id: u32 = NONE;
            for (0..function_count) |i| {
                if (functions[i].entrypoint == target) {
                    call_id = @intCast(i);
                    break;
                }
            }
            if (call_id == NONE) {
                call_id = add_function(target);
            }
            blocks[block].end_class = .call;
            blocks[block].function_call = call_id;
            blocks[block].return_block = add_label(block, blocks[block].stack, step(pc), function_id);
            blocks[block].end = pc;
            return true;
        },
        .brx, .jmx, .pret => {
            failed = true;
            return true;
        },
        else => {},
    }
    if (predicate_true(insn) or predicate_false(insn)) {
        return false;
    }
    const cond: Condition = .{ .pred = predicate_index(insn), .negated = predicate_negated(insn) };
    analyze_condition(block, function_id, pc, .branch, cond);
    return true;
}

fn analyze_label(function_id: u32, label: Label) void {
    if (inspect_visited(function_id, label)) {
        return;
    }
    const function = &functions[function_id];
    var pc = label.address;
    const next_index = upper_bound(function, pc);
    const has_next = next_index != NONE;
    const next_block = if (has_next) function.blocks[next_index] else NONE;
    const block = label.block;
    var is_branch = false;
    for (0..1 << 16) |_| {
        if (has_next and pc >= blocks[next_block].begin) {
            break;
        }
        if (pc / 8 >= code.len) {
            failed = true;
            break;
        }
        is_branch = analyze_instruction(block, function_id, pc);
        if (is_branch or failed) {
            break;
        }
        pc = step(pc);
    }
    if (!is_branch) {
        blocks[block].end = pc;
        blocks[block].cond = ALWAYS;
        blocks[block].branch_true = next_block;
        blocks[block].branch_false = NONE;
    }
    insert_block(&functions[function_id], block);
}

pub fn build(program: []const u64, start: u32) bool {
    code = program;
    block_count = 0;
    function_count = 0;
    failed = false;
    _ = add_function(start);
    for (0..MAX_FUNCTIONS) |function_id| {
        if (function_id >= function_count) {
            break;
        }
        for (0..MAX_LABELS * 4) |_| {
            const function = &functions[function_id];
            if (function.label_count == 0 or failed) {
                break;
            }
            function.label_count = function.label_count - 1;
            analyze_label(@intCast(function_id), function.labels[function.label_count]);
        }
    }
    return !failed;
}
