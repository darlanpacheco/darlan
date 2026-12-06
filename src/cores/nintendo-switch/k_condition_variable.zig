const k = @import("k_thread.zig");
const sch = @import("k_scheduler.zig");
const results = @import("svc_results.zig");

pub const HANDLE_WAIT_MASK: u32 = 0x40000000;
pub const INVALID_HANDLE: u32 = 0;

pub const HandleLookup = struct {
    context: *anyopaque,
    lookup: *const fn (*anyopaque, u32) u32,
};

fn read_user(kernel: *k.Kernel, address: u64, out: *u32) bool {
    if (kernel.memory) |memory| {
        out.* = @truncate(memory.read(address, 4));
        return !memory.faulted;
    }
    return false;
}

fn write_user(kernel: *k.Kernel, address: u64, value: u32) bool {
    if (kernel.memory) |memory| {
        memory.write(address, 4, value);
        return !memory.faulted;
    }
    return false;
}

fn update_lock_atomic(kernel: *k.Kernel, out: *u32, address: u64, if_zero: u32, new_orr_mask: u32) bool {
    const memory = if (kernel.memory) |found| found else return false;
    var expected: u32 = 0;
    for (0..1 << 24) |_| {
        expected = @truncate(memory.read(address, 4));
        if (memory.faulted) {
            return false;
        }
        var value = expected | new_orr_mask;
        if (expected == 0) {
            value = if_zero;
        }
        if (memory.cas(address, 4, expected, value) == expected) {
            break;
        }
    }
    out.* = expected;
    return !memory.faulted;
}

pub fn signal_to_address(kernel: *k.Kernel, address: u64) u32 {
    const owner_thread = kernel.current_thread();
    var has_waiters = false;
    const next_owner_thread = kernel.remove_waiter_by_key(owner_thread, &has_waiters, address, false);
    var next_value: u32 = 0;
    if (next_owner_thread != k.NONE) {
        next_value = kernel.thread(next_owner_thread).address_key_value;
        if (has_waiters) {
            next_value = next_value | HANDLE_WAIT_MASK;
        }
    }
    var result: u32 = results.SUCCESS;
    if (!write_user(kernel, address, next_value)) {
        result = results.INVALID_CURRENT_MEMORY;
    }
    if (next_owner_thread != k.NONE) {
        kernel.end_wait(next_owner_thread, result);
    }
    return result;
}

pub fn wait_for_address(kernel: *k.Kernel, owner_thread: u32, handle: u32, address: u64, value: u32) u32 {
    const cur_thread = kernel.current_thread();
    if (kernel.is_termination_requested(cur_thread)) {
        return results.TERMINATION_REQUESTED;
    }
    var test_tag: u32 = 0;
    if (!read_user(kernel, address, &test_tag)) {
        return results.INVALID_CURRENT_MEMORY;
    }
    if (test_tag != (handle | HANDLE_WAIT_MASK)) {
        return results.SUCCESS;
    }
    if (owner_thread == k.NONE) {
        return results.INVALID_HANDLE;
    }
    const t = kernel.thread(cur_thread);
    t.address_key = address;
    t.address_key_value = value;
    t.is_kernel_address_key = false;
    kernel.add_waiter(owner_thread, cur_thread);
    kernel.begin_wait(cur_thread, sch.QUEUE_CV_WAIT_FOR_ADDRESS, false);
    return k.BLOCKED;
}

fn signal_impl(kernel: *k.Kernel, thread: u32, owner_of_handle: *const fn (*anyopaque, u32) u32, context: *anyopaque) void {
    const address = kernel.thread(thread).address_key;
    const own_tag = kernel.thread(thread).address_key_value;
    var prev_tag: u32 = 0;
    if (update_lock_atomic(kernel, &prev_tag, address, own_tag, HANDLE_WAIT_MASK)) {
        if (prev_tag == INVALID_HANDLE) {
            kernel.end_wait(thread, results.SUCCESS);
        } else {
            const owner_thread = owner_of_handle(context, prev_tag & ~HANDLE_WAIT_MASK);
            if (owner_thread != k.NONE) {
                kernel.add_waiter(owner_thread, thread);
            } else {
                kernel.end_wait(thread, results.INVALID_STATE);
            }
        }
    } else {
        kernel.end_wait(thread, results.INVALID_CURRENT_MEMORY);
    }
}

pub fn signal(kernel: *k.Kernel, cv_key: u64, count: i32, lookup: HandleLookup) void {
    const tree = &kernel.cv_trees[k.CV_TREE_CONDITION_VARIABLE];
    var num_waiters: i32 = 0;
    var first: usize = tree.count;
    for (0..tree.count) |i| {
        if (kernel.thread(tree.items[i]).condvar_key >= cv_key) {
            first = i;
            break;
        }
    }
    for (0..k.MAX_THREADS) |_| {
        if (first >= tree.count) {
            break;
        }
        if (!(count <= 0 or num_waiters < count)) {
            break;
        }
        const target = tree.items[first];
        if (kernel.thread(target).condvar_key != cv_key) {
            break;
        }
        kernel.cv_erase(k.CV_TREE_CONDITION_VARIABLE, target);
        kernel.thread(target).condvar_tree = k.NONE;
        signal_impl(kernel, target, lookup.lookup, lookup.context);
        num_waiters = num_waiters + 1;
    }
    if (first >= tree.count or kernel.thread(tree.items[first]).condvar_key != cv_key) {
        _ = write_user(kernel, cv_key, 0);
    }
}

pub fn wait(kernel: *k.Kernel, address: u64, key: u64, value: u32, timeout: i64) u32 {
    const cur_thread = kernel.current_thread();
    if (kernel.is_termination_requested(cur_thread)) {
        return results.TERMINATION_REQUESTED;
    }
    var has_waiters = false;
    const next_owner_thread = kernel.remove_waiter_by_key(cur_thread, &has_waiters, address, false);
    var next_value: u32 = 0;
    if (next_owner_thread != k.NONE) {
        next_value = kernel.thread(next_owner_thread).address_key_value;
        if (has_waiters) {
            next_value = next_value | HANDLE_WAIT_MASK;
        }
        kernel.end_wait(next_owner_thread, results.SUCCESS);
    }
    _ = write_user(kernel, key, 1);
    if (!write_user(kernel, address, next_value)) {
        return results.INVALID_CURRENT_MEMORY;
    }
    if (timeout == 0) {
        return results.TIMED_OUT;
    }
    const t = kernel.thread(cur_thread);
    t.condvar_tree = k.CV_TREE_CONDITION_VARIABLE;
    t.condvar_key = key;
    t.address_key = address;
    t.address_key_value = value;
    t.is_kernel_address_key = false;
    kernel.cv_insert(k.CV_TREE_CONDITION_VARIABLE, cur_thread);
    kernel.begin_wait(cur_thread, sch.QUEUE_CV_WAIT, timeout > 0);
    if (timeout > 0) {
        kernel.register_absolute_task(cur_thread, @intCast(timeout));
    }
    return k.BLOCKED;
}
