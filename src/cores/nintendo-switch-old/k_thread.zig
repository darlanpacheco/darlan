const sch = @import("k_scheduler.zig");
const pq = @import("k_priority_queue.zig");
const results = @import("svc_results.zig");
const mem = @import("memory.zig");

pub const NONE: u32 = pq.NONE;
pub const BLOCKED: u32 = 0xFFFFFFFF;
pub const MAX_THREADS: usize = pq.MAX_THREADS;
pub const MAX_LOCKS: usize = MAX_THREADS * 2;
pub const SYSTEM_THREAD_PRIORITY_HIGHEST: i32 = 16;
pub const TERMINATING_THREAD_PRIORITY: i32 = SYSTEM_THREAD_PRIORITY_HIGHEST - 1;
pub const HIGHEST_THREAD_PRIORITY: i32 = 0;
pub const LOWEST_THREAD_PRIORITY: i32 = 63;
pub const IDEAL_CORE_NO_UPDATE: i32 = -3;

pub const SUSPEND_PROCESS: u32 = 0;
pub const SUSPEND_THREAD: u32 = 1;
pub const SUSPEND_DEBUG: u32 = 2;
pub const SUSPEND_BACKTRACE: u32 = 3;
pub const SUSPEND_INIT: u32 = 4;
pub const SUSPEND_SYSTEM: u32 = 5;

pub const ACTIVITY_RUNNABLE: u32 = 0;
pub const ACTIVITY_PAUSED: u32 = 1;

pub const DPC_TERMINATING: u32 = 1 << 0;
pub const DPC_TERMINATED: u32 = 1 << 1;

pub const LockInfo = struct {
    used: bool = false,
    owner: u32 = NONE,
    next: u32 = NONE,
    address_key: u64 = 0,
    is_kernel_address_key: bool = false,
    waiter_count: u32 = 0,
    waiters: [MAX_THREADS]u32 = @splat(NONE),
};

pub const CvTree = struct {
    items: [MAX_THREADS]u32 = @splat(NONE),
    count: usize = 0,
};

pub const MAX_CV_TREES: usize = 4;
pub const CV_TREE_CONDITION_VARIABLE: u32 = 0;
pub const CV_TREE_ADDRESS_ARBITER: u32 = 1;
pub const SYNC_EVENT_BASE: u32 = 64;
pub const MAX_SYNC_OBJECTS: usize = 640;

pub const SyncObject = struct {
    used: bool = false,
    signaled: bool = false,
    waiter_count: u32 = 0,
    waiters: [MAX_THREADS]u32 = @splat(NONE),
};

pub const Kernel = struct {
    scheduler: sch.Scheduler = .{},
    locks: [MAX_LOCKS]LockInfo = @splat(.{}),
    cv_trees: [MAX_CV_TREES]CvTree = @splat(.{}),
    sync_objects: [MAX_SYNC_OBJECTS]SyncObject = @splat(.{}),
    memory: ?*mem.Memory = null,
    running_thread_count: u32 = 0,
    timer_items: [MAX_THREADS]u32 = @splat(NONE),
    timer_count: usize = 0,
    timer_wakeup_time: u64 = 0xFFFFFFFFFFFFFFFF,

    pub fn thread(self: *Kernel, index: u32) *sch.Thread {
        return &self.scheduler.threads[index];
    }

    pub fn get_priority(self: *Kernel, index: u32) i32 {
        return self.scheduler.queue.members[index].priority;
    }

    pub fn set_priority(self: *Kernel, index: u32, value: i32) void {
        self.scheduler.queue.members[index].priority = value;
    }

    pub fn get_active_core(self: *Kernel, index: u32) i32 {
        return self.scheduler.queue.members[index].active_core;
    }

    pub fn set_active_core(self: *Kernel, index: u32, value: i32) void {
        self.scheduler.queue.members[index].active_core = value;
    }

    pub fn get_physical_affinity_mask(self: *Kernel, index: u32) u64 {
        return self.scheduler.queue.members[index].affinity_mask;
    }

    pub fn get_state(self: *Kernel, index: u32) u16 {
        return self.thread(index).state & sch.STATE_MASK;
    }

    pub fn get_raw_state(self: *Kernel, index: u32) u16 {
        return self.thread(index).state;
    }

    pub fn get_suspend_flags(self: *Kernel, index: u32) u32 {
        const t = self.thread(index);
        return t.suspend_allowed_flags & t.suspend_request_flags;
    }

    pub fn is_suspended(self: *Kernel, index: u32) bool {
        return self.get_suspend_flags(index) != 0;
    }

    pub fn is_suspend_requested_type(self: *Kernel, index: u32, suspend_type: u32) bool {
        const flag: u32 = @as(u32, 1) << @intCast(suspend_type + sch.SUSPEND_SHIFT);
        return (self.thread(index).suspend_request_flags & flag) != 0;
    }

    pub fn is_suspend_requested(self: *Kernel, index: u32) bool {
        return self.thread(index).suspend_request_flags != 0;
    }

    pub fn is_termination_requested(self: *Kernel, index: u32) bool {
        return self.thread(index).termination_requested or self.get_raw_state(index) == sch.STATE_TERMINATED;
    }

    pub fn current_thread(self: *Kernel) u32 {
        return self.scheduler.get_current_thread();
    }

    pub fn initialize_thread(self: *Kernel, index: u32, priority: i32, core: i32, user: bool) void {
        const t = self.thread(index);
        t.* = .{};
        t.used = true;
        t.is_user_thread = user;
        t.base_priority = priority;
        t.suspend_request_flags = 0;
        t.suspend_allowed_flags = sch.STATE_SUSPEND_FLAG_MASK;
        t.virtual_ideal_core_id = core;
        t.virtual_affinity_mask = @as(u64, 1) << @intCast(core);
        t.physical_ideal_core_id = core;
        t.original_physical_ideal_core_id = core;
        t.current_core = core;
        self.scheduler.queue.members[index] = .{ .priority = priority, .active_core = core, .affinity_mask = @as(u64, 1) << @intCast(core), .dummy = false };
    }

    pub fn set_state(self: *Kernel, index: u32, new_state: u16) void {
        const t = self.thread(index);
        const old_state = t.state;
        t.state = (old_state & ~sch.STATE_MASK) | (new_state & sch.STATE_MASK);
        if (t.state != old_state) {
            self.scheduler.on_thread_state_changed(index, old_state);
        }
    }

    pub fn update_state(self: *Kernel, index: u32) void {
        const t = self.thread(index);
        const old_state = t.state;
        const new_state: u16 = @as(u16, @truncate(self.get_suspend_flags(index))) | (old_state & sch.STATE_MASK);
        t.state = new_state;
        if (new_state != old_state) {
            self.scheduler.on_thread_state_changed(index, old_state);
        }
    }

    pub fn continue_thread(self: *Kernel, index: u32) void {
        const t = self.thread(index);
        const old_state = t.state;
        t.state = old_state & sch.STATE_MASK;
        self.scheduler.on_thread_state_changed(index, old_state);
    }

    pub fn request_suspend(self: *Kernel, index: u32, suspend_type: u32) void {
        const flag: u32 = @as(u32, 1) << @intCast(suspend_type + sch.SUSPEND_SHIFT);
        self.thread(index).suspend_request_flags = self.thread(index).suspend_request_flags | flag;
        self.try_suspend(index);
    }

    pub fn resume_thread(self: *Kernel, index: u32, suspend_type: u32) void {
        const flag: u32 = @as(u32, 1) << @intCast(suspend_type + sch.SUSPEND_SHIFT);
        self.thread(index).suspend_request_flags = self.thread(index).suspend_request_flags & ~flag;
        self.update_state(index);
    }

    pub fn try_suspend(self: *Kernel, index: u32) void {
        if (self.thread(index).num_kernel_waiters > 0) {
            return;
        }
        self.update_state(index);
    }

    pub fn set_base_priority(self: *Kernel, index: u32, value: i32) void {
        self.thread(index).base_priority = value;
        self.restore_priority(index);
    }

    pub fn increase_base_priority(self: *Kernel, index: u32, priority: i32) void {
        if (self.thread(index).base_priority > priority) {
            self.thread(index).base_priority = priority;
            self.restore_priority(index);
        }
    }

    pub fn get_lock_owner(self: *Kernel, index: u32) u32 {
        const lock = self.thread(index).waiting_lock_info;
        if (lock != NONE) {
            return self.locks[lock].owner;
        }
        return NONE;
    }

    fn lock_alloc(self: *Kernel, address_key: u64, is_kernel_address_key: bool) u32 {
        for (0..MAX_LOCKS) |i| {
            if (!self.locks[i].used) {
                self.locks[i] = .{ .used = true, .address_key = address_key, .is_kernel_address_key = is_kernel_address_key };
                return @intCast(i);
            }
        }
        @panic("lock info error");
    }

    fn lock_add_waiter(self: *Kernel, lock_index: u32, waiter: u32) void {
        const lock = &self.locks[lock_index];
        const priority = self.get_priority(waiter);
        var position: usize = lock.waiter_count;
        for (0..lock.waiter_count) |i| {
            if (priority < self.get_priority(lock.waiters[i])) {
                position = i;
                break;
            }
        }
        var i: usize = lock.waiter_count;
        for (0..MAX_THREADS) |_| {
            if (i <= position) {
                break;
            }
            lock.waiters[i] = lock.waiters[i - 1];
            i = i - 1;
        }
        lock.waiters[position] = waiter;
        lock.waiter_count = lock.waiter_count + 1;
        self.thread(waiter).waiting_lock_info = lock_index;
    }

    fn lock_remove_waiter(self: *Kernel, lock_index: u32, waiter: u32) bool {
        const lock = &self.locks[lock_index];
        var position: usize = lock.waiter_count;
        for (0..lock.waiter_count) |i| {
            if (lock.waiters[i] == waiter) {
                position = i;
                break;
            }
        }
        var i = position;
        for (0..MAX_THREADS) |_| {
            if (i + 1 >= lock.waiter_count) {
                break;
            }
            lock.waiters[i] = lock.waiters[i + 1];
            i = i + 1;
        }
        self.thread(waiter).waiting_lock_info = NONE;
        lock.waiter_count = lock.waiter_count - 1;
        return lock.waiter_count == 0;
    }

    fn lock_highest_priority_waiter(self: *Kernel, lock_index: u32) u32 {
        return self.locks[lock_index].waiters[0];
    }

    fn add_held_lock(self: *Kernel, index: u32, lock_index: u32) void {
        self.locks[lock_index].owner = index;
        self.locks[lock_index].next = self.thread(index).held_lock_head;
        self.thread(index).held_lock_head = lock_index;
    }

    fn erase_held_lock(self: *Kernel, index: u32, lock_index: u32) void {
        var current = self.thread(index).held_lock_head;
        var previous: u32 = NONE;
        for (0..MAX_LOCKS) |_| {
            if (current == NONE) {
                break;
            }
            if (current == lock_index) {
                if (previous == NONE) {
                    self.thread(index).held_lock_head = self.locks[current].next;
                } else {
                    self.locks[previous].next = self.locks[current].next;
                }
                break;
            }
            previous = current;
            current = self.locks[current].next;
        }
    }

    fn find_held_lock(self: *Kernel, index: u32, address_key: u64, is_kernel_address_key: bool) u32 {
        var current = self.thread(index).held_lock_head;
        for (0..MAX_LOCKS) |_| {
            if (current == NONE) {
                break;
            }
            if (self.locks[current].address_key == address_key and self.locks[current].is_kernel_address_key == is_kernel_address_key) {
                return current;
            }
            current = self.locks[current].next;
        }
        return NONE;
    }

    fn add_waiter_impl(self: *Kernel, index: u32, waiter: u32) void {
        const address_key = self.thread(waiter).address_key;
        const is_kernel_address_key = self.thread(waiter).is_kernel_address_key;
        if (is_kernel_address_key) {
            self.thread(index).num_kernel_waiters = self.thread(index).num_kernel_waiters + 1;
            self.scheduler.set_scheduler_update_needed();
        }
        var lock_index = self.find_held_lock(index, address_key, is_kernel_address_key);
        if (lock_index == NONE) {
            lock_index = self.lock_alloc(address_key, is_kernel_address_key);
            self.add_held_lock(index, lock_index);
        }
        self.lock_add_waiter(lock_index, waiter);
    }

    fn remove_waiter_impl(self: *Kernel, index: u32, waiter: u32) void {
        if (self.thread(waiter).is_kernel_address_key) {
            self.thread(index).num_kernel_waiters = self.thread(index).num_kernel_waiters - 1;
            self.scheduler.set_scheduler_update_needed();
        }
        const lock_index = self.thread(waiter).waiting_lock_info;
        if (self.lock_remove_waiter(lock_index, waiter)) {
            self.erase_held_lock(index, lock_index);
            self.locks[lock_index].used = false;
        }
    }

    pub fn cv_erase(self: *Kernel, tree_index: u32, index: u32) void {
        const tree = &self.cv_trees[tree_index];
        var position: usize = tree.count;
        for (0..tree.count) |i| {
            if (tree.items[i] == index) {
                position = i;
                break;
            }
        }
        var i = position;
        for (0..MAX_THREADS) |_| {
            if (i + 1 >= tree.count) {
                break;
            }
            tree.items[i] = tree.items[i + 1];
            i = i + 1;
        }
        tree.count = tree.count - 1;
    }

    pub fn cv_insert(self: *Kernel, tree_index: u32, index: u32) void {
        const tree = &self.cv_trees[tree_index];
        const key = self.thread(index).condvar_key;
        const priority = self.get_priority(index);
        var position: usize = tree.count;
        for (0..tree.count) |i| {
            const other = tree.items[i];
            const other_key = self.thread(other).condvar_key;
            if (key < other_key or (key == other_key and priority < self.get_priority(other))) {
                position = i;
                break;
            }
        }
        var i: usize = tree.count;
        for (0..MAX_THREADS) |_| {
            if (i <= position) {
                break;
            }
            tree.items[i] = tree.items[i - 1];
            i = i - 1;
        }
        tree.items[position] = index;
        tree.count = tree.count + 1;
    }

    pub fn restore_priority(self: *Kernel, start: u32) void {
        var current = start;
        for (0..MAX_THREADS) |_| {
            if (current == NONE) {
                break;
            }
            var new_priority = self.thread(current).base_priority;
            var held = self.thread(current).held_lock_head;
            for (0..MAX_LOCKS) |_| {
                if (held == NONE) {
                    break;
                }
                const waiter = self.lock_highest_priority_waiter(held);
                new_priority = @min(new_priority, self.get_priority(waiter));
                held = self.locks[held].next;
            }
            if (new_priority == self.get_priority(current)) {
                return;
            }
            const lock_owner = self.get_lock_owner(current);
            if (lock_owner != NONE) {
                self.remove_waiter_impl(lock_owner, current);
            }
            const cv_tree = self.thread(current).condvar_tree;
            if (cv_tree != NONE) {
                self.cv_erase(cv_tree, current);
            }
            const old_priority = self.get_priority(current);
            self.set_priority(current, new_priority);
            if (cv_tree != NONE) {
                self.cv_insert(cv_tree, current);
            }
            if (lock_owner != NONE) {
                self.add_waiter_impl(lock_owner, current);
            }
            self.scheduler.on_thread_priority_changed(current, old_priority);
            current = lock_owner;
        }
    }

    pub fn add_waiter(self: *Kernel, index: u32, waiter: u32) void {
        self.add_waiter_impl(index, waiter);
        if (self.get_priority(waiter) < self.get_priority(index)) {
            self.restore_priority(index);
        }
    }

    pub fn remove_waiter(self: *Kernel, index: u32, waiter: u32) void {
        self.remove_waiter_impl(index, waiter);
        if (self.get_priority(index) == self.get_priority(waiter) and self.get_priority(index) < self.thread(index).base_priority) {
            self.restore_priority(index);
        }
    }

    pub fn remove_waiter_by_key(self: *Kernel, index: u32, out_has_waiters: *bool, key: u64, is_kernel_address_key: bool) u32 {
        const lock_index = self.find_held_lock(index, key, is_kernel_address_key);
        if (lock_index == NONE) {
            out_has_waiters.* = false;
            return NONE;
        }
        self.erase_held_lock(index, lock_index);
        const lock = &self.locks[lock_index];
        if (lock.is_kernel_address_key) {
            self.thread(index).num_kernel_waiters = self.thread(index).num_kernel_waiters - lock.waiter_count;
            self.scheduler.set_scheduler_update_needed();
        }
        const next_lock_owner = self.lock_highest_priority_waiter(lock_index);
        if (self.lock_remove_waiter(lock_index, next_lock_owner)) {
            out_has_waiters.* = false;
            lock.used = false;
        } else {
            out_has_waiters.* = true;
            self.add_held_lock(next_lock_owner, lock_index);
            if (lock.is_kernel_address_key) {
                self.thread(next_lock_owner).num_kernel_waiters = self.thread(next_lock_owner).num_kernel_waiters + lock.waiter_count;
            }
        }
        if (self.get_priority(index) == self.get_priority(next_lock_owner) and self.get_priority(index) < self.thread(index).base_priority) {
            self.restore_priority(index);
        }
        return next_lock_owner;
    }

    pub fn get_core_mask(self: *Kernel, index: u32, out_ideal_core: *i32, out_affinity_mask: *u64) u32 {
        out_ideal_core.* = self.thread(index).virtual_ideal_core_id;
        out_affinity_mask.* = self.thread(index).virtual_affinity_mask;
        return results.SUCCESS;
    }

    pub fn get_physical_core_mask(self: *Kernel, index: u32, out_ideal_core: *i32, out_affinity_mask: *u64) u32 {
        const t = self.thread(index);
        if (t.num_core_migration_disables == 0) {
            out_ideal_core.* = t.physical_ideal_core_id;
            out_affinity_mask.* = self.get_physical_affinity_mask(index);
        } else {
            out_ideal_core.* = t.original_physical_ideal_core_id;
            out_affinity_mask.* = t.original_physical_affinity_mask;
        }
        return results.SUCCESS;
    }

    pub fn set_core_mask(self: *Kernel, index: u32, core_id_in: i32, v_affinity_mask: u64) u32 {
        var core_id = core_id_in;
        const t = self.thread(index);
        if (core_id != IDEAL_CORE_NO_UPDATE) {
            t.virtual_ideal_core_id = core_id;
        } else {
            core_id = t.virtual_ideal_core_id;
            if (((@as(u64, 1) << @intCast(core_id)) & v_affinity_mask) == 0) {
                return results.INVALID_COMBINATION;
            }
        }
        t.virtual_affinity_mask = v_affinity_mask;
        const p_affinity_mask = v_affinity_mask;
        if (t.num_core_migration_disables == 0) {
            const old_mask = self.get_physical_affinity_mask(index);
            t.physical_ideal_core_id = core_id;
            self.scheduler.queue.members[index].affinity_mask = p_affinity_mask;
            if (p_affinity_mask != old_mask) {
                const active_core = self.get_active_core(index);
                if (active_core >= 0 and ((p_affinity_mask >> @intCast(active_core)) & 1) == 0) {
                    const new_core: i32 = if (t.physical_ideal_core_id >= 0) t.physical_ideal_core_id else @as(i32, 63) - @as(i32, @intCast(@clz(p_affinity_mask)));
                    self.set_active_core(index, new_core);
                }
                self.scheduler.on_thread_affinity_mask_changed(index, old_mask, active_core);
            }
        } else {
            t.original_physical_ideal_core_id = core_id;
            t.original_physical_affinity_mask = p_affinity_mask;
        }
        return results.SUCCESS;
    }

    pub fn pin(self: *Kernel, index: u32, current_core: i32) void {
        const t = self.thread(index);
        t.is_pinned = true;
        t.num_core_migration_disables = t.num_core_migration_disables + 1;
        t.original_physical_ideal_core_id = t.physical_ideal_core_id;
        const original_mask = self.get_physical_affinity_mask(index);
        t.original_physical_affinity_mask = original_mask;
        const active_core = self.get_active_core(index);
        self.set_active_core(index, current_core);
        t.physical_ideal_core_id = current_core;
        const pinned_mask = @as(u64, 1) << @intCast(current_core);
        self.scheduler.queue.members[index].affinity_mask = pinned_mask;
        if (active_core != current_core or pinned_mask != original_mask) {
            self.scheduler.on_thread_affinity_mask_changed(index, original_mask, active_core);
        }
        t.suspend_allowed_flags = t.suspend_allowed_flags & ~(@as(u32, 1) << @intCast(SUSPEND_THREAD + sch.SUSPEND_SHIFT));
        self.update_state(index);
    }

    pub fn unpin(self: *Kernel, index: u32) void {
        const t = self.thread(index);
        t.is_pinned = false;
        t.num_core_migration_disables = t.num_core_migration_disables - 1;
        const old_mask = self.get_physical_affinity_mask(index);
        t.physical_ideal_core_id = t.original_physical_ideal_core_id;
        self.scheduler.queue.members[index].affinity_mask = t.original_physical_affinity_mask;
        const new_mask = t.original_physical_affinity_mask;
        if (new_mask != old_mask) {
            const active_core = self.get_active_core(index);
            if (((new_mask >> @intCast(active_core)) & 1) == 0) {
                if (t.physical_ideal_core_id >= 0) {
                    self.set_active_core(index, t.physical_ideal_core_id);
                } else {
                    self.set_active_core(index, @as(i32, 63) - @as(i32, @intCast(@clz(new_mask))));
                }
            }
            self.scheduler.on_thread_affinity_mask_changed(index, old_mask, active_core);
        }
        if (!self.is_termination_requested(index)) {
            t.suspend_allowed_flags = t.suspend_allowed_flags | (@as(u32, 1) << @intCast(SUSPEND_THREAD + sch.SUSPEND_SHIFT));
            self.update_state(index);
        }
        var waiter = t.pinned_waiter_head;
        t.pinned_waiter_head = NONE;
        for (0..MAX_THREADS) |_| {
            if (waiter == NONE) {
                break;
            }
            const next = self.thread(waiter).pinned_waiter_next;
            self.thread(waiter).pinned_waiter_next = NONE;
            self.end_wait(waiter, results.SUCCESS);
            waiter = next;
        }
    }

    pub fn set_activity(self: *Kernel, index: u32, activity: u32) u32 {
        const cur_state = self.get_state(index);
        if (cur_state != sch.STATE_WAITING and cur_state != sch.STATE_RUNNABLE) {
            return results.INVALID_STATE;
        }
        if (activity == ACTIVITY_PAUSED) {
            if (self.is_suspend_requested_type(index, SUSPEND_THREAD)) {
                return results.INVALID_STATE;
            }
            self.request_suspend(index, SUSPEND_THREAD);
        } else {
            if (!self.is_suspend_requested_type(index, SUSPEND_THREAD)) {
                return results.INVALID_STATE;
            }
            self.resume_thread(index, SUSPEND_THREAD);
        }
        return results.SUCCESS;
    }

    pub fn run(self: *Kernel, index: u32) u32 {
        const current = self.current_thread();
        if (self.is_termination_requested(index)) {
            return results.TERMINATION_REQUESTED;
        }
        if (current != NONE and self.is_termination_requested(current)) {
            return results.TERMINATION_REQUESTED;
        }
        if (self.get_state(index) != sch.STATE_INITIALIZED) {
            return results.INVALID_STATE;
        }
        if (current != NONE and self.is_suspended(current)) {
            self.update_state(current);
        }
        if (self.thread(index).is_user_thread and self.is_suspended(index)) {
            self.update_state(index);
        }
        self.running_thread_count = self.running_thread_count + 1;
        self.set_state(index, sch.STATE_RUNNABLE);
        return results.SUCCESS;
    }

    pub fn start_termination(self: *Kernel, index: u32) void {
        self.set_state(index, sch.STATE_TERMINATED);
        self.scheduler.clear_previous_thread(index);
        self.thread(index).dpc_flags = self.thread(index).dpc_flags | DPC_TERMINATED;
    }

    pub fn finish_termination(self: *Kernel, index: u32) void {
        self.thread(index).signaled = true;
        self.notify_available_object(index);
    }

    pub fn exit_thread(self: *Kernel, index: u32) void {
        if (self.running_thread_count > 0) {
            self.running_thread_count = self.running_thread_count - 1;
        }
        self.thread(index).suspend_allowed_flags = 0;
        self.update_state(index);
        self.thread(index).suspend_allowed_flags = 0;
        self.start_termination(index);
        self.finish_termination(index);
    }

    pub fn request_terminate(self: *Kernel, index: u32) u16 {
        const t = self.thread(index);
        const first_request = !t.termination_requested;
        t.termination_requested = true;
        if (first_request) {
            if (self.get_state(index) == sch.STATE_INITIALIZED) {
                t.state = sch.STATE_TERMINATED;
                return sch.STATE_TERMINATED;
            }
            t.dpc_flags = t.dpc_flags | DPC_TERMINATING;
            if (t.is_pinned) {
                self.unpin(index);
            }
            if (self.is_suspended(index)) {
                t.suspend_allowed_flags = 0;
                self.update_state(index);
            }
            self.increase_base_priority(index, TERMINATING_THREAD_PRIORITY);
            if (self.get_state(index) == sch.STATE_WAITING) {
                self.cancel_wait_queue(index, results.TERMINATION_REQUESTED, true);
            }
        }
        return self.get_state(index);
    }

    pub fn begin_wait(self: *Kernel, index: u32, queue: u8, with_timer: bool) void {
        self.set_state(index, sch.STATE_WAITING);
        self.thread(index).wait_queue = queue;
        self.thread(index).wait_queue_timer = with_timer;
    }

    fn queue_end_wait_base(self: *Kernel, index: u32, wait_result: u32) void {
        const t = self.thread(index);
        t.wait_result = wait_result;
        self.set_state(index, sch.STATE_RUNNABLE);
        t.wait_queue = sch.QUEUE_NONE;
        if (t.wait_queue_timer) {
            self.cancel_task(index);
        }
    }

    fn queue_cancel_wait_base(self: *Kernel, index: u32, wait_result: u32, cancel_timer_task: bool) void {
        const t = self.thread(index);
        t.wait_result = wait_result;
        self.set_state(index, sch.STATE_RUNNABLE);
        t.wait_queue = sch.QUEUE_NONE;
        if (cancel_timer_task and t.wait_queue_timer) {
            self.cancel_task(index);
        }
    }

    pub fn sync_link(self: *Kernel, object: u32, thread_index: u32) void {
        const o = &self.sync_objects[object];
        o.waiters[o.waiter_count] = thread_index;
        o.waiter_count = o.waiter_count + 1;
    }

    pub fn sync_unlink(self: *Kernel, object: u32, thread_index: u32) void {
        const o = &self.sync_objects[object];
        var position: usize = o.waiter_count;
        for (0..o.waiter_count) |i| {
            if (o.waiters[i] == thread_index) {
                position = i;
                break;
            }
        }
        if (position == o.waiter_count) {
            return;
        }
        var i = position;
        for (0..MAX_THREADS) |_| {
            if (i + 1 >= o.waiter_count) {
                break;
            }
            o.waiters[i] = o.waiters[i + 1];
            i = i + 1;
        }
        o.waiter_count = o.waiter_count - 1;
    }

    fn sync_unlink_all(self: *Kernel, index: u32) void {
        const t = self.thread(index);
        for (0..t.wait_object_count) |i| {
            self.sync_unlink(t.wait_objects[i], index);
        }
    }

    pub fn is_signaled(self: *Kernel, object: u32) bool {
        if (object < MAX_THREADS) {
            return self.thread(object).signaled;
        }
        return self.sync_objects[object].signaled;
    }

    pub fn notify_available_object(self: *Kernel, object: u32) void {
        if (!self.is_signaled(object)) {
            return;
        }
        const o = &self.sync_objects[object];
        const snapshot: [MAX_THREADS]u32 = o.waiters;
        const count = o.waiter_count;
        for (0..count) |i| {
            self.notify_available(snapshot[i], object);
        }
    }

    pub fn notify_available(self: *Kernel, index: u32, signaled_object: u32) void {
        if (self.get_state(index) != sch.STATE_WAITING) {
            return;
        }
        if (self.thread(index).wait_queue != sch.QUEUE_SYNC) {
            @panic("wait queue error");
        }
        const t = self.thread(index);
        var sync_index: i32 = -1;
        for (0..t.wait_object_count) |i| {
            if (t.wait_objects[i] == signaled_object and sync_index == -1) {
                sync_index = @intCast(i);
            }
            self.sync_unlink(t.wait_objects[i], index);
        }
        t.synced_index = sync_index;
        t.cancellable = false;
        self.queue_end_wait_base(index, results.SUCCESS);
    }

    fn cancel_wait_queue(self: *Kernel, index: u32, wait_result: u32, cancel_timer_task: bool) void {
        const t = self.thread(index);
        const queue = t.wait_queue;
        if (queue == sch.QUEUE_NONE) {
            @panic("wait queue error");
        }
        if (queue == sch.QUEUE_SYNC) {
            self.sync_unlink_all(index);
            t.cancellable = false;
        } else if (queue == sch.QUEUE_ARBITER) {
            if (t.condvar_tree != NONE) {
                self.cv_erase(t.condvar_tree, index);
                t.condvar_tree = NONE;
            }
        } else if (queue == sch.QUEUE_CV_WAIT_FOR_ADDRESS) {
            self.remove_waiter(self.get_lock_owner(index), index);
        } else if (queue == sch.QUEUE_PROCESS_EXCEPTION) {
            self.remove_waiter(self.get_lock_owner(index), index);
        } else if (queue == sch.QUEUE_CV_WAIT) {
            const owner = self.get_lock_owner(index);
            if (owner != NONE) {
                self.remove_waiter(owner, index);
            }
            if (t.condvar_tree != NONE) {
                self.cv_erase(t.condvar_tree, index);
                t.condvar_tree = NONE;
            }
        }
        self.queue_cancel_wait_base(index, wait_result, cancel_timer_task);
    }

    pub fn end_wait(self: *Kernel, index: u32, wait_result: u32) void {
        if (self.get_state(index) == sch.STATE_WAITING) {
            const queue = self.thread(index).wait_queue;
            if (queue == sch.QUEUE_NONE or queue == sch.QUEUE_WITHOUT_END_WAIT or queue == sch.QUEUE_SYNC) {
                @panic("wait queue error");
            }
            self.queue_end_wait_base(index, wait_result);
        }
    }

    pub fn cancel_wait(self: *Kernel, index: u32, wait_result: u32, cancel_timer_task: bool) void {
        if (self.get_state(index) == sch.STATE_WAITING) {
            self.cancel_wait_queue(index, wait_result, cancel_timer_task);
        }
    }

    pub fn wait_cancel(self: *Kernel, index: u32) void {
        const t = self.thread(index);
        if (self.get_state(index) == sch.STATE_WAITING and t.cancellable) {
            t.wait_cancelled = false;
            self.cancel_wait_queue(index, results.CANCELLED, true);
        } else {
            t.wait_cancelled = true;
        }
    }

    pub fn on_timer(self: *Kernel, index: u32) void {
        if (self.get_state(index) == sch.STATE_WAITING) {
            self.cancel_wait_queue(index, results.TIMED_OUT, false);
        }
    }

    pub fn sleep(self: *Kernel, index: u32, timeout_tick: u64) u32 {
        if (self.is_termination_requested(index)) {
            return results.TERMINATION_REQUESTED;
        }
        self.begin_wait(index, sch.QUEUE_BASE, true);
        self.register_absolute_task(index, timeout_tick);
        return results.SUCCESS;
    }

    fn remove_task_from_tree(self: *Kernel, index: u32) void {
        var position: usize = self.timer_count;
        for (0..self.timer_count) |i| {
            if (self.timer_items[i] == index) {
                position = i;
                break;
            }
        }
        var i = position;
        for (0..MAX_THREADS) |_| {
            if (i + 1 >= self.timer_count) {
                break;
            }
            self.timer_items[i] = self.timer_items[i + 1];
            i = i + 1;
        }
        self.timer_count = self.timer_count - 1;
        self.thread(index).wake_time = 0;
        self.thread(index).timer_active = false;
    }

    pub fn cancel_task(self: *Kernel, index: u32) void {
        if (self.thread(index).wake_time > 0) {
            self.remove_task_from_tree(index);
        }
    }

    pub fn register_absolute_task(self: *Kernel, index: u32, task_time: u64) void {
        if (task_time == 0) {
            return;
        }
        self.thread(index).wake_time = task_time;
        self.thread(index).timer_active = true;
        var position: usize = self.timer_count;
        for (0..self.timer_count) |i| {
            if (task_time < self.thread(self.timer_items[i]).wake_time) {
                position = i;
                break;
            }
        }
        var i: usize = self.timer_count;
        for (0..MAX_THREADS) |_| {
            if (i <= position) {
                break;
            }
            self.timer_items[i] = self.timer_items[i - 1];
            i = i - 1;
        }
        self.timer_items[position] = index;
        self.timer_count = self.timer_count + 1;
        if (position == 0 and task_time < self.timer_wakeup_time) {
            self.timer_wakeup_time = task_time;
        }
    }

    pub fn do_interrupt_task(self: *Kernel, cur_time: u64) u64 {
        for (0..MAX_THREADS + 1) |_| {
            if (self.timer_count == 0) {
                return 0;
            }
            const task = self.timer_items[0];
            const task_time = self.thread(task).wake_time;
            if (task_time > cur_time) {
                return task_time;
            }
            self.remove_task_from_tree(task);
            self.on_timer(task);
        }
        return 0;
    }

    pub fn do_timer_task(self: *Kernel, cur_time: u64) void {
        self.timer_wakeup_time = 0xFFFFFFFFFFFFFFFF;
        const next_time = self.do_interrupt_task(cur_time);
        if (next_time > 0 and next_time <= self.timer_wakeup_time) {
            self.timer_wakeup_time = next_time;
        }
    }
};
