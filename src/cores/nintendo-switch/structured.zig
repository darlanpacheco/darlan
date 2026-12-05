const ir = @import("ir.zig");
const flow = @import("control_flow.zig");
const emitter = @import("ir_emitter.zig");

const NONE = ir.NONE;
const MAX_STATEMENTS: usize = 1 << 14;
const MAX_GOTOS: usize = 1024;
pub const MAX_SYNTAX: usize = 1 << 13;

const Type = enum { code, goto, label, @"if", loop, @"break", @"return", kill, unreachable_node, function, identity, not, @"or", set_variable, variable };

const Statement = struct {
    kind: Type = .code,
    prev: u32 = NONE,
    next: u32 = NONE,
    up: u32 = NONE,
    first: u32 = NONE,
    last: u32 = NONE,
    block: u32 = NONE,
    label: u32 = NONE,
    cond: u32 = NONE,
    op: u32 = NONE,
    op_b: u32 = NONE,
    id: u32 = 0,
    guest: flow.Condition = .{},
};

pub const SyntaxType = enum { block, @"if", end_if, loop, repeat, @"break", @"return", unreachable_node };

pub const SyntaxNode = struct {
    kind: SyntaxType = .block,
    block: u32 = NONE,
    cond: ir.Value = .{},
    body: u32 = NONE,
    merge: u32 = NONE,
    continue_block: u32 = NONE,
    loop_header: u32 = NONE,
    skip: u32 = NONE,
};

pub var syntax: [MAX_SYNTAX]SyntaxNode = undefined;
pub var syntax_count: usize = 0;
pub var failed: bool = false;
pub var uses_demote: bool = false;
pub var translate_block: *const fn (block: u32, begin: u32, end: u32) void = undefined;

var statements: [MAX_STATEMENTS]Statement = undefined;
var statement_count: usize = 0;
var gotos: [MAX_GOTOS]u32 = undefined;
var goto_count: usize = 0;
var label_counter: u32 = 0;
const ROOT: u32 = 0;

fn create(statement: Statement) u32 {
    if (statement_count == MAX_STATEMENTS) {
        failed = true;
        return 0;
    }
    statements[statement_count] = statement;
    statement_count = statement_count + 1;
    return @intCast(statement_count - 1);
}

fn has_children(kind: Type) bool {
    return kind == .@"if" or kind == .loop or kind == .function;
}

fn insert_before(parent: u32, before: u32, node: u32) void {
    const owner = &statements[parent];
    if (before == NONE) {
        statements[node].prev = owner.last;
        statements[node].next = NONE;
        if (owner.last != NONE) {
            statements[owner.last].next = node;
        } else {
            owner.first = node;
        }
        owner.last = node;
        return;
    }
    const previous = statements[before].prev;
    statements[node].prev = previous;
    statements[node].next = before;
    statements[before].prev = node;
    if (previous != NONE) {
        statements[previous].next = node;
    } else {
        owner.first = node;
    }
}

fn erase(parent: u32, node: u32) void {
    const owner = &statements[parent];
    const previous = statements[node].prev;
    const following = statements[node].next;
    if (previous != NONE) {
        statements[previous].next = following;
    } else {
        owner.first = following;
    }
    if (following != NONE) {
        statements[following].prev = previous;
    } else {
        owner.last = previous;
    }
    statements[node].prev = NONE;
    statements[node].next = NONE;
}

fn push_front(parent: u32, node: u32) void {
    insert_before(parent, statements[parent].first, node);
}

fn splice_into(target: u32, source: u32, first: u32, end: u32) void {
    var node = first;
    for (0..MAX_STATEMENTS) |_| {
        if (node == end or node == NONE) {
            break;
        }
        const following = statements[node].next;
        erase(source, node);
        statements[node].up = target;
        insert_before(target, NONE, node);
        node = following;
    }
}

fn level(node: u32) usize {
    var result: usize = 0;
    var current = statements[node].up;
    for (0..1024) |_| {
        if (current == NONE) {
            break;
        }
        result = result + 1;
        current = statements[current].up;
    }
    return result;
}

fn directly_related(goto_node: u32, label_node: u32) bool {
    const goto_level = level(goto_node);
    const label_level = level(label_node);
    var min_level = goto_level;
    var max_level = label_level;
    var min = goto_node;
    var max = label_node;
    if (label_level < goto_level) {
        min_level = label_level;
        max_level = goto_level;
        min = label_node;
        max = goto_node;
    }
    for (0..1024) |_| {
        if (max_level <= min_level) {
            break;
        }
        max_level = max_level - 1;
        max = statements[max].up;
    }
    return statements[min].up == statements[max].up;
}

fn indirectly_related(goto_node: u32, label_node: u32) bool {
    return statements[goto_node].up != statements[label_node].up and !directly_related(goto_node, label_node);
}

fn sibling_from_nephew(uncle: u32, nephew: u32) u32 {
    const parent = statements[uncle].up;
    var current = nephew;
    for (0..1024) |_| {
        if (statements[current].up == parent) {
            break;
        }
        current = statements[current].up;
    }
    return current;
}

fn ordered(left: u32, right: u32) bool {
    var node = right;
    for (0..MAX_STATEMENTS) |_| {
        if (node == NONE) {
            break;
        }
        if (node == left) {
            return false;
        }
        node = statements[node].next;
    }
    return true;
}

fn needs_lift(goto_node: u32, label_node: u32) bool {
    return ordered(sibling_from_nephew(goto_node, label_node), goto_node);
}

fn update_tree_up(tree: u32) void {
    var node = statements[tree].first;
    for (0..MAX_STATEMENTS) |_| {
        if (node == NONE) {
            break;
        }
        statements[node].up = tree;
        node = statements[node].next;
    }
}

fn identity(cond: flow.Condition) u32 {
    return create(.{ .kind = .identity, .guest = cond, .up = ROOT });
}

fn make_not(op: u32) u32 {
    return create(.{ .kind = .not, .op = op, .up = ROOT });
}

fn make_variable(id: u32) u32 {
    return create(.{ .kind = .variable, .id = id, .up = ROOT });
}

fn make_goto(cond: u32, label: u32, up: u32) u32 {
    return create(.{ .kind = .goto, .cond = cond, .label = label, .up = up });
}

fn make_set_variable(id: u32, op: u32, up: u32) u32 {
    return create(.{ .kind = .set_variable, .id = id, .op = op, .up = up });
}

fn eliminate_as_conditional(goto_node: u32, label_node: u32) void {
    const parent = statements[goto_node].up;
    const cond = make_not(statements[goto_node].cond);
    const if_node = create(.{ .kind = .@"if", .cond = cond, .up = parent });
    splice_into(if_node, parent, statements[goto_node].next, label_node);
    insert_before(parent, goto_node, if_node);
    erase(parent, goto_node);
}

fn eliminate_as_loop(goto_node: u32, label_node: u32) void {
    const parent = statements[goto_node].up;
    const loop_node = create(.{ .kind = .loop, .cond = statements[goto_node].cond, .up = parent });
    splice_into(loop_node, parent, label_node, goto_node);
    insert_before(parent, goto_node, loop_node);
    erase(parent, goto_node);
}

fn move_outward_if(goto_node: u32) u32 {
    const parent = statements[goto_node].up;
    const label_id = statements[statements[goto_node].label].id;
    const set_goto_var = make_set_variable(label_id, statements[goto_node].cond, parent);
    insert_before(parent, goto_node, set_goto_var);
    const neg = make_not(make_variable(label_id));
    const if_node = create(.{ .kind = .@"if", .cond = neg, .up = parent });
    splice_into(if_node, parent, statements[goto_node].next, NONE);
    insert_before(parent, goto_node, if_node);
    erase(parent, goto_node);
    const grand = statements[parent].up;
    const new_goto = make_goto(make_variable(label_id), statements[goto_node].label, grand);
    insert_before(grand, statements[parent].next, new_goto);
    return new_goto;
}

fn move_outward_loop(goto_node: u32) u32 {
    const parent = statements[goto_node].up;
    const label_id = statements[statements[goto_node].label].id;
    const set_goto_var = make_set_variable(label_id, statements[goto_node].cond, parent);
    const break_node = create(.{ .kind = .@"break", .cond = make_variable(label_id), .up = parent });
    insert_before(parent, goto_node, set_goto_var);
    insert_before(parent, goto_node, break_node);
    erase(parent, goto_node);
    const grand = statements[parent].up;
    const new_goto = make_goto(make_variable(label_id), statements[goto_node].label, grand);
    insert_before(grand, statements[parent].next, new_goto);
    return new_goto;
}

fn move_outward(goto_node: u32) u32 {
    const kind = statements[statements[goto_node].up].kind;
    if (kind == .@"if") {
        return move_outward_if(goto_node);
    }
    if (kind == .loop) {
        return move_outward_loop(goto_node);
    }
    failed = true;
    return goto_node;
}

fn move_inward(goto_node: u32) u32 {
    const parent = statements[goto_node].up;
    const label_node = statements[goto_node].label;
    const nested = sibling_from_nephew(goto_node, label_node);
    const label_id = statements[label_node].id;
    const set_var = make_set_variable(label_id, statements[goto_node].cond, parent);
    insert_before(parent, goto_node, set_var);
    const variable = make_variable(label_id);
    const neg = make_not(variable);
    const if_node = create(.{ .kind = .@"if", .cond = neg, .up = parent });
    splice_into(if_node, parent, statements[goto_node].next, nested);
    if (statements[if_node].first != NONE) {
        insert_before(parent, goto_node, if_node);
    }
    erase(parent, goto_node);
    if (statements[nested].kind == .@"if") {
        statements[nested].cond = create(.{ .kind = .@"or", .op = variable, .op_b = statements[nested].cond, .up = ROOT });
    } else if (statements[nested].kind != .loop) {
        failed = true;
    }
    const new_goto = make_goto(variable, label_node, nested);
    push_front(nested, new_goto);
    return new_goto;
}

fn lift(goto_node: u32) u32 {
    const parent = statements[goto_node].up;
    const label_node = statements[goto_node].label;
    const label_id = statements[label_node].id;
    const nested = sibling_from_nephew(goto_node, label_node);
    const variable = make_variable(label_id);
    const loop_node = create(.{ .kind = .loop, .cond = variable, .up = parent });
    splice_into(loop_node, parent, nested, goto_node);
    var child = statements[loop_node].first;
    for (0..MAX_STATEMENTS) |_| {
        if (child == NONE) {
            break;
        }
        if (statements[child].kind == .@"break") {
            failed = true;
        }
        child = statements[child].next;
    }
    insert_before(parent, goto_node, loop_node);
    const new_goto = make_goto(variable, label_node, loop_node);
    push_front(loop_node, new_goto);
    const set_var = make_set_variable(label_id, statements[goto_node].cond, loop_node);
    insert_before(loop_node, NONE, set_var);
    erase(parent, goto_node);
    return new_goto;
}

fn remove_goto(start: u32) void {
    var goto_node = start;
    const label_node = statements[goto_node].label;
    if (indirectly_related(goto_node, label_node)) {
        for (0..1024) |_| {
            if (directly_related(goto_node, label_node) or failed) {
                break;
            }
            goto_node = move_outward(goto_node);
        }
    }
    if (directly_related(goto_node, label_node)) {
        const label_level = level(label_node);
        var goto_level = level(goto_node);
        if (goto_level > label_level) {
            for (0..1024) |_| {
                if (goto_level <= label_level or failed) {
                    break;
                }
                goto_node = move_outward(goto_node);
                goto_level = goto_level - 1;
            }
        } else {
            if (needs_lift(goto_node, label_node)) {
                goto_node = lift(goto_node);
            }
            for (0..1024) |_| {
                if (goto_level >= label_level or failed) {
                    break;
                }
                goto_node = move_inward(goto_node);
                goto_level = goto_level + 1;
            }
        }
    }
    if (failed) {
        return;
    }
    if (statements[goto_node].next == label_node) {
        erase(statements[goto_node].up, goto_node);
    } else if (ordered(goto_node, label_node)) {
        eliminate_as_conditional(goto_node, label_node);
    } else {
        eliminate_as_loop(goto_node, label_node);
    }
}

fn flow_block_position(function: *const flow.Function, block: u32) usize {
    for (0..function.block_count) |i| {
        if (function.blocks[i] == block) {
            return i;
        }
    }
    failed = true;
    return 0;
}

fn add_goto(insert_point: u32, cond: u32, label: u32) void {
    const node = make_goto(cond, label, ROOT);
    insert_before(ROOT, insert_point, node);
    if (goto_count == MAX_GOTOS) {
        failed = true;
        return;
    }
    gotos[goto_count] = node;
    goto_count = goto_count + 1;
}

fn build_function(function_id: u32, insert_point: u32, return_label: u32) void {
    const function = &flow.functions[function_id];
    var local_labels: [flow.MAX_BLOCKS]u32 = undefined;
    for (0..function.block_count) |i| {
        const label = create(.{ .kind = .label, .id = label_counter, .up = ROOT });
        insert_before(ROOT, insert_point, label);
        local_labels[i] = label;
        label_counter = label_counter + 1;
    }
    for (0..function.block_count) |i| {
        const block_index = function.blocks[i];
        const block = &flow.blocks[block_index];
        const label = local_labels[i];
        const insert_at = statements[label].next;
        const label_id = statements[label].id;
        const false_cond = identity(.{ .negated = true });
        push_front(ROOT, make_set_variable(label_id, false_cond, ROOT));
        insert_before(ROOT, insert_at, make_set_variable(label_id, false_cond, ROOT));
        insert_before(ROOT, insert_at, create(.{ .kind = .code, .block = block_index, .up = ROOT }));
        switch (block.end_class) {
            .branch => {
                const always = identity(.{});
                if (block.cond.is_true()) {
                    add_goto(insert_at, always, local_labels[flow_block_position(function, block.branch_true)]);
                } else if (block.cond.is_false()) {
                    add_goto(insert_at, always, local_labels[flow_block_position(function, block.branch_false)]);
                } else {
                    add_goto(insert_at, identity(block.cond), local_labels[flow_block_position(function, block.branch_true)]);
                    add_goto(insert_at, always, local_labels[flow_block_position(function, block.branch_false)]);
                }
            },
            .call => {
                build_function(block.function_call, insert_at, local_labels[flow_block_position(function, block.return_block)]);
            },
            .exit => insert_before(ROOT, insert_at, create(.{ .kind = .@"return", .up = ROOT })),
            .@"return" => {
                if (return_label == NONE) {
                    failed = true;
                    return;
                }
                add_goto(insert_at, identity(block.cond), return_label);
            },
            .kill => insert_before(ROOT, insert_at, create(.{ .kind = .kill, .up = ROOT })),
        }
        if (failed) {
            return;
        }
    }
}

fn visit_expression(em: emitter.Emitter, node: u32) ir.Value {
    const statement = &statements[node];
    switch (statement.kind) {
        .identity => return em.condition(statement.guest.flow_test, statement.guest.pred, statement.guest.negated),
        .not => return em.logical_not(visit_expression(em, statement.op)),
        .@"or" => return em.logical_or(visit_expression(em, statement.op), visit_expression(em, statement.op_b)),
        .variable => return em.get_goto_variable(statement.id),
        else => {
            failed = true;
            return ir.imm_u1(false);
        },
    }
}

fn new_syntax(kind: SyntaxType) usize {
    if (syntax_count == MAX_SYNTAX) {
        failed = true;
        return 0;
    }
    syntax[syntax_count] = .{ .kind = kind };
    syntax_count = syntax_count + 1;
    return syntax_count - 1;
}

fn add_block_node(block: u32) void {
    syntax[new_syntax(.block)].block = block;
}

fn forward_code(node: u32) bool {
    var current = statements[node].next;
    for (0..MAX_STATEMENTS) |_| {
        if (current == NONE or has_children(statements[current].kind)) {
            break;
        }
        if (statements[current].kind == .code) {
            return true;
        }
        current = statements[current].next;
    }
    return false;
}

fn merge_block(parent: u32, node: u32) u32 {
    if (!forward_code(node)) {
        const dummy = create(.{ .kind = .code, .block = NONE, .up = parent });
        insert_before(parent, statements[node].next, dummy);
    }
    return ir.new_block();
}

fn visit(parent: u32, break_block: u32, fallthrough_block: u32) void {
    var current: u32 = NONE;
    var node = statements[parent].first;
    for (0..MAX_STATEMENTS) |_| {
        if (node == NONE or failed) {
            break;
        }
        const statement = &statements[node];
        if (statement.kind != .label and statement.kind != .loop and current == NONE) {
            current = ir.new_block();
            add_block_node(current);
        }
        switch (statement.kind) {
            .label => {},
            .code => {
                if (statement.block != NONE) {
                    translate_block(current, flow.blocks[statement.block].begin, flow.blocks[statement.block].end);
                }
            },
            .set_variable => {
                const em: emitter.Emitter = .{ .block = current };
                em.set_goto_variable(statement.id, visit_expression(em, statement.op));
            },
            .@"if" => {
                const merge = merge_block(parent, node);
                const em: emitter.Emitter = .{ .block = current };
                const cond = em.condition_ref(visit_expression(em, statement.cond));
                const if_index = new_syntax(.@"if");
                const then_index = syntax_count;
                visit(node, break_block, merge);
                const then_block = syntax[then_index].block;
                ir.add_edge(current, then_block);
                ir.add_edge(current, merge);
                current = merge;
                syntax[if_index].cond = cond;
                syntax[if_index].body = then_block;
                syntax[if_index].merge = merge;
                syntax[new_syntax(.end_if)].merge = merge;
                add_block_node(merge);
            },
            .loop => {
                const header = ir.new_block();
                if (current != NONE) {
                    ir.add_edge(current, header);
                }
                add_block_node(header);
                const continue_block = ir.new_block();
                const merge = merge_block(parent, node);
                const loop_index = new_syntax(.loop);
                const body_index = syntax_count;
                visit(node, merge, continue_block);
                const em: emitter.Emitter = .{ .block = continue_block };
                const cond = em.condition_ref(visit_expression(em, statement.cond));
                const body_block = syntax[body_index].block;
                ir.add_edge(header, body_block);
                ir.add_edge(continue_block, header);
                ir.add_edge(continue_block, merge);
                current = merge;
                syntax[loop_index].body = body_block;
                syntax[loop_index].continue_block = continue_block;
                syntax[loop_index].merge = merge;
                add_block_node(continue_block);
                const repeat = new_syntax(.repeat);
                syntax[repeat].cond = cond;
                syntax[repeat].loop_header = header;
                syntax[repeat].merge = merge;
                add_block_node(merge);
            },
            .@"break" => {
                const skip = merge_block(parent, node);
                const em: emitter.Emitter = .{ .block = current };
                const cond = em.condition_ref(visit_expression(em, statement.cond));
                ir.add_edge(current, break_block);
                ir.add_edge(current, skip);
                current = skip;
                const break_index = new_syntax(.@"break");
                syntax[break_index].cond = cond;
                syntax[break_index].merge = break_block;
                syntax[break_index].skip = skip;
                add_block_node(skip);
            },
            .@"return" => {
                if (current == NONE) {
                    current = ir.new_block();
                    add_block_node(current);
                }
                const return_block = ir.new_block();
                const em: emitter.Emitter = .{ .block = return_block };
                em.epilogue();
                ir.add_edge(current, return_block);
                add_block_node(return_block);
                current = NONE;
                _ = new_syntax(.@"return");
            },
            .kill => {
                const demote = merge_block(parent, node);
                const em: emitter.Emitter = .{ .block = current };
                em.demote_to_helper_invocation();
                ir.add_edge(current, demote);
                current = demote;
                add_block_node(demote);
                uses_demote = true;
            },
            .unreachable_node => {
                current = NONE;
                _ = new_syntax(.unreachable_node);
            },
            else => failed = true,
        }
        node = statements[node].next;
    }
    if (current != NONE and !failed) {
        if (fallthrough_block != NONE) {
            ir.add_edge(current, fallthrough_block);
        } else {
            _ = new_syntax(.unreachable_node);
        }
    }
}

pub fn build() bool {
    statement_count = 0;
    goto_count = 0;
    label_counter = 0;
    syntax_count = 0;
    failed = false;
    uses_demote = false;
    _ = create(.{ .kind = .function });
    build_function(0, NONE, NONE);
    var index = goto_count;
    for (0..MAX_GOTOS) |_| {
        if (index == 0 or failed) {
            break;
        }
        index = index - 1;
        remove_goto(gotos[index]);
    }
    if (failed) {
        return false;
    }
    visit(ROOT, NONE, NONE);
    if (failed or syntax_count == 0) {
        return false;
    }
    const first = syntax[0].block;
    const em: emitter.Emitter = .{ .block = first, .before = ir.blocks[first].first };
    em.prologue();
    return true;
}
