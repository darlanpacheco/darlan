const r4300 = @import("r4300.zig");

pub const VI_INT: u32 = 0x0001;
pub const COMPARE_INT: u32 = 0x0002;
pub const CHECK_INT: u32 = 0x0004;
pub const SI_INT: u32 = 0x0008;
pub const PI_INT: u32 = 0x0010;
pub const SPECIAL_INT: u32 = 0x0020;
pub const AI_INT: u32 = 0x0040;
pub const SP_INT: u32 = 0x0080;
pub const DP_INT: u32 = 0x0100;
pub const HW2_INT: u32 = 0x0200;
pub const RSP_DMA_EVT: u32 = 0x0800;

pub const HANDLER_VI: usize = 0;
pub const HANDLER_COMPARE: usize = 1;
pub const HANDLER_CHECK: usize = 2;
pub const HANDLER_SI: usize = 3;
pub const HANDLER_PI: usize = 4;
pub const HANDLER_SPECIAL: usize = 5;
pub const HANDLER_AI: usize = 6;
pub const HANDLER_SP: usize = 7;
pub const HANDLER_DP: usize = 8;
pub const HANDLER_HW2: usize = 9;
pub const HANDLER_RSP_DMA: usize = 12;
pub const HANDLER_COUNT: usize = 16;

const POOL_SIZE: usize = 32;
const NONE: u8 = 0xFF;

var node_type: [POOL_SIZE]u32 = @splat(0);
var node_count: [POOL_SIZE]u32 = @splat(0);
var node_next: [POOL_SIZE]u8 = @splat(NONE);
var free_stack: [POOL_SIZE]u8 = @splat(0);
var free_index: usize = 0;
var first: u8 = NONE;

fn no_handler() void {}

pub var handlers: [HANDLER_COUNT]*const fn () void = .{
    no_handler,
    compare_int_handler,
    check_int_handler,
    no_handler,
    no_handler,
    special_int_handler,
    no_handler,
    no_handler,
    no_handler,
    no_handler,
    no_handler,
    no_handler,
    no_handler,
    no_handler,
    no_handler,
    no_handler,
};

fn alloc_node() u8 {
    if (free_index >= POOL_SIZE) {
        return NONE;
    }

    const node = free_stack[free_index];
    free_index = free_index + 1;
    return node;
}

fn free_node(node: u8) void {
    if (free_index == 0 or node == NONE) {
        return;
    }

    free_index = free_index - 1;
    free_stack[free_index] = node;
}

fn clear_queue() void {
    first = NONE;

    for (0..POOL_SIZE) |index| {
        free_stack[index] = @intCast(index);
    }

    free_index = 0;
}

fn before_event(event_a: u32, event_b: u32) bool {
    var count = r4300.cp0_regs[r4300.CP0_COUNT_REG];

    if (r4300.cycle_count > 0) {
        count = count -% @as(u32, @intCast(r4300.cycle_count));
    }

    return (event_a -% count) < (event_b -% count);
}

fn signed_difference(count: u32, event: u32) i32 {
    return @bitCast(count -% event);
}

pub fn get_event(event_type: u32) ?u32 {
    var current = first;

    for (0..POOL_SIZE) |_| {
        if (current == NONE) {
            return null;
        }

        if (node_type[current] == event_type) {
            return node_count[current];
        }

        current = node_next[current];
    }

    return null;
}

pub fn first_count() u32 {
    return node_count[first];
}

pub fn add_event(event_type: u32, delay: u32) void {
    add_event_count(event_type, r4300.cp0_regs[r4300.CP0_COUNT_REG] +% delay);
}

pub fn add_event_count(event_type: u32, count: u32) void {
    const event = alloc_node();

    if (event == NONE) {
        return;
    }

    node_count[event] = count;
    node_type[event] = event_type;

    if (first == NONE) {
        first = event;
        node_next[event] = NONE;
    } else if (before_event(count, node_count[first])) {
        node_next[event] = first;
        first = event;
    } else {
        var current = first;

        for (0..POOL_SIZE) |_| {
            const next = node_next[current];

            if (next == NONE) {
                break;
            }

            if (before_event(count, node_count[next])) {
                break;
            }

            current = next;
        }

        if (node_next[current] == NONE) {
            node_next[current] = event;
            node_next[event] = NONE;
        } else {
            for (0..POOL_SIZE) |_| {
                const next = node_next[current];

                if (next == NONE or node_count[next] != count) {
                    break;
                }

                current = next;
            }

            node_next[event] = node_next[current];
            node_next[current] = event;
        }
    }

    r4300.next_interrupt = node_count[first];
    r4300.cycle_count = signed_difference(r4300.cp0_regs[r4300.CP0_COUNT_REG], node_count[first]);
}

pub fn remove_first_event() void {
    const event = first;
    first = node_next[event];
    free_node(event);

    if (first != NONE) {
        r4300.next_interrupt = node_count[first];
        r4300.cycle_count = signed_difference(r4300.cp0_regs[r4300.CP0_COUNT_REG], node_count[first]);
    } else {
        r4300.next_interrupt = 0;
        r4300.cycle_count = 0;
    }
}

pub fn remove_event(event_type: u32) void {
    if (first == NONE) {
        return;
    }

    if (node_type[first] == event_type) {
        const event = first;
        first = node_next[event];
        free_node(event);
        return;
    }

    var current = first;

    for (0..POOL_SIZE) |_| {
        const next = node_next[current];

        if (next == NONE) {
            return;
        }

        if (node_type[next] == event_type) {
            node_next[current] = node_next[next];
            free_node(next);
            return;
        }

        current = next;
    }
}

pub fn translate_event_queue(base: u32) void {
    remove_event(COMPARE_INT);
    remove_event(SPECIAL_INT);

    var current = first;

    for (0..POOL_SIZE) |_| {
        if (current == NONE) {
            break;
        }

        node_count[current] = (node_count[current] -% r4300.cp0_regs[r4300.CP0_COUNT_REG]) +% base;
        current = node_next[current];
    }

    r4300.cp0_regs[r4300.CP0_COUNT_REG] = base;
    add_event_count(SPECIAL_INT, (r4300.cp0_regs[r4300.CP0_COUNT_REG] & 0x80000000) ^ 0x80000000);

    r4300.cp0_regs[r4300.CP0_COUNT_REG] = r4300.cp0_regs[r4300.CP0_COUNT_REG] +% r4300.count_per_op;
    r4300.cycle_count = r4300.cycle_count +% @as(i32, @intCast(r4300.count_per_op));
    add_event_count(COMPARE_INT, r4300.cp0_regs[r4300.CP0_COMPARE_REG]);
    r4300.cp0_regs[r4300.CP0_COUNT_REG] = r4300.cp0_regs[r4300.CP0_COUNT_REG] -% r4300.count_per_op;

    r4300.cycle_count = signed_difference(r4300.cp0_regs[r4300.CP0_COUNT_REG], node_count[first]);
}

pub fn init() void {
    clear_queue();
    add_event_count(SPECIAL_INT, 0x80000000);
    add_event_count(COMPARE_INT, 0);
}

pub fn check_interrupt(cause_ip: u32, set_cause: bool) void {
    if (set_cause) {
        r4300.cp0_regs[r4300.CP0_CAUSE_REG] = (r4300.cp0_regs[r4300.CP0_CAUSE_REG] | cause_ip) & ~r4300.CP0_CAUSE_EXCCODE_MASK;
    } else {
        r4300.cp0_regs[r4300.CP0_CAUSE_REG] = r4300.cp0_regs[r4300.CP0_CAUSE_REG] & ~cause_ip;
    }

    if ((r4300.cp0_regs[r4300.CP0_STATUS_REG] & (r4300.CP0_STATUS_IE | r4300.CP0_STATUS_EXL | r4300.CP0_STATUS_ERL)) != r4300.CP0_STATUS_IE) {
        return;
    }

    if ((r4300.cp0_regs[r4300.CP0_STATUS_REG] & r4300.cp0_regs[r4300.CP0_CAUSE_REG] & 0xFF00) == 0) {
        return;
    }

    if (get_event(CHECK_INT) != null) {
        r4300.next_interrupt = node_count[first];
        r4300.cycle_count = 0;
        return;
    }

    const event = alloc_node();

    if (event == NONE) {
        return;
    }

    node_count[event] = r4300.cp0_regs[r4300.CP0_COUNT_REG];
    r4300.next_interrupt = node_count[event];
    node_type[event] = CHECK_INT;
    r4300.cycle_count = 0;

    if (first == NONE) {
        first = event;
        node_next[event] = NONE;
    } else {
        node_next[event] = first;
        first = event;
    }
}

pub fn raise_maskable_interrupt(cause_ip: u32) void {
    r4300.cp0_regs[r4300.CP0_CAUSE_REG] = (r4300.cp0_regs[r4300.CP0_CAUSE_REG] | cause_ip) & ~r4300.CP0_CAUSE_EXCCODE_MASK;

    if ((r4300.cp0_regs[r4300.CP0_STATUS_REG] & r4300.cp0_regs[r4300.CP0_CAUSE_REG] & 0xFF00) == 0) {
        return;
    }

    if ((r4300.cp0_regs[r4300.CP0_STATUS_REG] & (r4300.CP0_STATUS_IE | r4300.CP0_STATUS_EXL | r4300.CP0_STATUS_ERL)) != r4300.CP0_STATUS_IE) {
        return;
    }

    r4300.exception_general();
}

fn compare_int_handler() void {
    r4300.cp0_regs[r4300.CP0_COUNT_REG] = r4300.cp0_regs[r4300.CP0_COUNT_REG] +% r4300.count_per_op;
    r4300.cycle_count = r4300.cycle_count +% @as(i32, @intCast(r4300.count_per_op));
    add_event_count(COMPARE_INT, r4300.cp0_regs[r4300.CP0_COMPARE_REG]);
    r4300.cp0_regs[r4300.CP0_COUNT_REG] = r4300.cp0_regs[r4300.CP0_COUNT_REG] -% r4300.count_per_op;
    r4300.cycle_count = signed_difference(r4300.cp0_regs[r4300.CP0_COUNT_REG], node_count[first]);
    raise_maskable_interrupt(r4300.CP0_CAUSE_IP7);
}

fn check_int_handler() void {
    if ((r4300.cp0_regs[r4300.CP0_STATUS_REG] & (r4300.CP0_STATUS_IE | r4300.CP0_STATUS_EXL | r4300.CP0_STATUS_ERL)) != r4300.CP0_STATUS_IE) {
        return;
    }

    if ((r4300.cp0_regs[r4300.CP0_STATUS_REG] & r4300.cp0_regs[r4300.CP0_CAUSE_REG] & 0xFF00) == 0) {
        return;
    }

    r4300.exception_general();
}

fn special_int_handler() void {
    remove_first_event();
    add_event_count(SPECIAL_INT, (r4300.cp0_regs[r4300.CP0_COUNT_REG] & 0x80000000) ^ 0x80000000);
}

fn call_handler(index: usize) void {
    handlers[index]();
}

pub fn gen_interrupt() void {
    if (r4300.skip_jump != 0) {
        const destination = r4300.skip_jump;
        r4300.skip_jump = 0;

        if (first != NONE) {
            r4300.next_interrupt = node_count[first];
            r4300.cycle_count = signed_difference(r4300.cp0_regs[r4300.CP0_COUNT_REG], node_count[first]);
        } else {
            r4300.next_interrupt = 0;
            r4300.cycle_count = 0;
        }

        r4300.last_addr = destination;
        r4300.generic_jump_to(destination);
        return;
    }

    const event_type = node_type[first];

    switch (event_type) {
        VI_INT => call_handler(HANDLER_VI),
        COMPARE_INT => {
            remove_first_event();
            call_handler(HANDLER_COMPARE);
        },
        CHECK_INT => {
            remove_first_event();
            call_handler(HANDLER_CHECK);
        },
        SI_INT => {
            remove_first_event();
            call_handler(HANDLER_SI);
        },
        PI_INT => {
            remove_first_event();
            call_handler(HANDLER_PI);
        },
        SPECIAL_INT => call_handler(HANDLER_SPECIAL),
        AI_INT => {
            remove_first_event();
            call_handler(HANDLER_AI);
        },
        SP_INT => {
            remove_first_event();
            call_handler(HANDLER_SP);
        },
        DP_INT => {
            remove_first_event();
            call_handler(HANDLER_DP);
        },
        HW2_INT => {
            remove_first_event();
            call_handler(HANDLER_HW2);
        },
        RSP_DMA_EVT => {
            remove_first_event();
            call_handler(HANDLER_RSP_DMA);
        },
        else => {
            remove_first_event();
            r4300.exception_general();
        },
    }
}
