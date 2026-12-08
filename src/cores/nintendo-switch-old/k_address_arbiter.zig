const k = @import("k_thread.zig");
const sch = @import("k_scheduler.zig");
const results = @import("svc_results.zig");

fn read_user(kernel: *k.Kernel, out: *i32, address: u64) bool {
    if (kernel.memory) |memory| {
        out.* = @bitCast(@as(u32, @truncate(memory.read(address, 4))));
        return !memory.faulted;
    }
    return false;
}

fn write_user(kernel: *k.Kernel, address: u64, value: i32) bool {
    if (kernel.memory) |memory| {
        memory.write(address, 4, @as(u32, @bitCast(value)));
        return !memory.faulted;
    }
    return false;
}

fn decrement_if_less_than(kernel: *k.Kernel, out: *i32, address: u64, value: i32) bool {
    const memory = if (kernel.memory) |found| found else return false;
    var current: i32 = 0;
    for (0..1 << 24) |_| {
        if (!read_user(kernel, &current, address)) {
            return false;
        }
        if (!(current < value)) {
            break;
        }
        const wanted: u32 = @bitCast(current - 1);
        if (memory.cas(address, 4, @as(u32, @bitCast(current)), wanted) == @as(u32, @bitCast(current))) {
            break;
        }
    }
    out.* = current;
    return !memory.faulted;
}

fn update_if_equal(kernel: *k.Kernel, out: *i32, address: u64, value: i32, new_value: i32) bool {
    const memory = if (kernel.memory) |found| found else return false;
    var current: i32 = 0;
    for (0..1 << 24) |_| {
        if (!read_user(kernel, &current, address)) {
            return false;
        }
        if (current != value) {
            break;
        }
        if (memory.cas(address, 4, @as(u32, @bitCast(current)), @as(u32, @bitCast(new_value))) == @as(u32, @bitCast(current))) {
            break;
        }
    }
    out.* = current;
    return !memory.faulted;
}

fn tree_first(kernel: *k.Kernel, address: u64) usize {
    const tree = &kernel.cv_trees[k.CV_TREE_ADDRESS_ARBITER];
    for (0..tree.count) |i| {
        if (kernel.thread(tree.items[i]).condvar_key >= address) {
            return i;
        }
    }
    return tree.count;
}

fn signal_waiters(kernel: *k.Kernel, address: u64, count: i32, start: usize) i32 {
    const tree = &kernel.cv_trees[k.CV_TREE_ADDRESS_ARBITER];
    var num_waiters: i32 = 0;
    const position = start;
    for (0..k.MAX_THREADS) |_| {
        if (position >= tree.count) {
            break;
        }
        if (!(count <= 0 or num_waiters < count)) {
            break;
        }
        const target = tree.items[position];
        if (kernel.thread(target).condvar_key != address) {
            break;
        }
        kernel.end_wait(target, results.SUCCESS);
        kernel.thread(target).condvar_tree = k.NONE;
        kernel.cv_erase(k.CV_TREE_ADDRESS_ARBITER, target);
        num_waiters = num_waiters + 1;
    }
    return num_waiters;
}

pub fn signal(kernel: *k.Kernel, address: u64, count: i32) u32 {
    _ = signal_waiters(kernel, address, count, tree_first(kernel, address));
    return results.SUCCESS;
}

pub fn signal_and_increment_if_equal(kernel: *k.Kernel, address: u64, value: i32, count: i32) u32 {
    var user_value: i32 = 0;
    if (!update_if_equal(kernel, &user_value, address, value, value + 1)) {
        return results.INVALID_CURRENT_MEMORY;
    }
    if (user_value != value) {
        return results.INVALID_STATE;
    }
    _ = signal_waiters(kernel, address, count, tree_first(kernel, address));
    return results.SUCCESS;
}

pub fn signal_and_modify_by_waiting_count_if_equal(kernel: *k.Kernel, address: u64, value: i32, count: i32) u32 {
    const tree = &kernel.cv_trees[k.CV_TREE_ADDRESS_ARBITER];
    const start = tree_first(kernel, address);
    const has_waiter = start < tree.count and kernel.thread(tree.items[start]).condvar_key == address;
    var new_value: i32 = 0;
    if (count <= 0) {
        if (has_waiter) {
            new_value = value - 2;
        } else {
            new_value = value + 1;
        }
    } else {
        if (has_waiter) {
            var tmp = start + 1;
            var tmp_num_waiters: i32 = 0;
            for (0..k.MAX_THREADS) |_| {
                if (tmp >= tree.count or kernel.thread(tree.items[tmp]).condvar_key != address) {
                    break;
                }
                const previous = tmp_num_waiters;
                tmp_num_waiters = tmp_num_waiters + 1;
                if (previous >= count) {
                    break;
                }
                tmp = tmp + 1;
            }
            if (tmp_num_waiters < count) {
                new_value = value - 1;
            } else {
                new_value = value;
            }
        } else {
            new_value = value + 1;
        }
    }
    var user_value: i32 = 0;
    var succeeded = false;
    if (value != new_value) {
        succeeded = update_if_equal(kernel, &user_value, address, value, new_value);
    } else {
        succeeded = read_user(kernel, &user_value, address);
    }
    if (!succeeded) {
        return results.INVALID_CURRENT_MEMORY;
    }
    if (user_value != value) {
        return results.INVALID_STATE;
    }
    _ = signal_waiters(kernel, address, count, start);
    return results.SUCCESS;
}

fn enqueue(kernel: *k.Kernel, thread: u32, address: u64, timeout: i64) u32 {
    const t = kernel.thread(thread);
    t.condvar_tree = k.CV_TREE_ADDRESS_ARBITER;
    t.condvar_key = address;
    kernel.cv_insert(k.CV_TREE_ADDRESS_ARBITER, thread);
    kernel.begin_wait(thread, sch.QUEUE_ARBITER, timeout > 0);
    if (timeout > 0) {
        kernel.register_absolute_task(thread, @intCast(timeout));
    }
    return k.BLOCKED;
}

pub fn wait_if_less_than(kernel: *k.Kernel, address: u64, value: i32, decrement: bool, timeout: i64) u32 {
    const thread = kernel.current_thread();
    if (kernel.is_termination_requested(thread)) {
        return results.TERMINATION_REQUESTED;
    }
    var user_value: i32 = 0;
    var succeeded = false;
    if (decrement) {
        succeeded = decrement_if_less_than(kernel, &user_value, address, value);
    } else {
        succeeded = read_user(kernel, &user_value, address);
    }
    if (!succeeded) {
        return results.INVALID_CURRENT_MEMORY;
    }
    if (user_value >= value) {
        return results.INVALID_STATE;
    }
    if (timeout == 0) {
        return results.TIMED_OUT;
    }
    return enqueue(kernel, thread, address, timeout);
}

pub fn wait_if_equal(kernel: *k.Kernel, address: u64, value: i32, timeout: i64) u32 {
    const thread = kernel.current_thread();
    if (kernel.is_termination_requested(thread)) {
        return results.TERMINATION_REQUESTED;
    }
    var user_value: i32 = 0;
    if (!read_user(kernel, &user_value, address)) {
        return results.INVALID_CURRENT_MEMORY;
    }
    if (value != user_value) {
        return results.INVALID_STATE;
    }
    if (timeout == 0) {
        return results.TIMED_OUT;
    }
    return enqueue(kernel, thread, address, timeout);
}
