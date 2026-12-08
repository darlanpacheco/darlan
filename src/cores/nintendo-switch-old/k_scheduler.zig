const pq = @import("k_priority_queue.zig");

pub const NUM_CORES: usize = pq.NUM_CORES;
pub const NONE: u32 = pq.NONE;
pub const HIGHEST_CORE_MIGRATION_ALLOWED_PRIORITY: i32 = 2;

pub const STATE_INITIALIZED: u16 = 0;
pub const STATE_WAITING: u16 = 1;
pub const STATE_RUNNABLE: u16 = 2;
pub const STATE_TERMINATED: u16 = 3;
pub const SUSPEND_SHIFT: u16 = 4;
pub const STATE_MASK: u16 = (1 << SUSPEND_SHIFT) - 1;
pub const STATE_PROCESS_SUSPENDED: u16 = 1 << (0 + SUSPEND_SHIFT);
pub const STATE_THREAD_SUSPENDED: u16 = 1 << (1 + SUSPEND_SHIFT);
pub const STATE_DEBUG_SUSPENDED: u16 = 1 << (2 + SUSPEND_SHIFT);
pub const STATE_BACKTRACE_SUSPENDED: u16 = 1 << (3 + SUSPEND_SHIFT);
pub const STATE_INIT_SUSPENDED: u16 = 1 << (4 + SUSPEND_SHIFT);
pub const STATE_SYSTEM_SUSPENDED: u16 = 1 << (5 + SUSPEND_SHIFT);
pub const STATE_SUSPEND_FLAG_MASK: u16 = ((1 << 6) - 1) << SUSPEND_SHIFT;

pub const QUEUE_NONE: u8 = 0;
pub const QUEUE_BASE: u8 = 1;
pub const QUEUE_WITHOUT_END_WAIT: u8 = 2;
pub const QUEUE_SYNC: u8 = 3;
pub const QUEUE_ARBITER: u8 = 4;
pub const QUEUE_CV_WAIT_FOR_ADDRESS: u8 = 5;
pub const QUEUE_CV_WAIT: u8 = 6;
pub const QUEUE_PROCESS_EXCEPTION: u8 = 7;

pub const Thread = struct {
    used: bool = false,
    state: u16 = STATE_INITIALIZED,
    last_scheduled_tick: u64 = 0,
    yield_schedule_count: u64 = 0xFFFFFFFFFFFFFFFF,
    num_kernel_waiters: u32 = 0,
    current_core: i32 = 0,
    termination_requested: bool = false,
    base_priority: i32 = 0,
    suspend_request_flags: u32 = 0,
    suspend_allowed_flags: u32 = 0,
    wait_result: u32 = 0,
    wait_queue: u8 = QUEUE_NONE,
    wait_queue_timer: bool = false,
    cancellable: bool = false,
    wait_cancelled: bool = false,
    num_core_migration_disables: i32 = 0,
    virtual_ideal_core_id: i32 = 0,
    virtual_affinity_mask: u64 = 0,
    physical_ideal_core_id: i32 = 0,
    original_physical_ideal_core_id: i32 = 0,
    original_physical_affinity_mask: u64 = 0,
    address_key: u64 = 0,
    is_kernel_address_key: bool = false,
    waiting_lock_info: u32 = NONE,
    held_lock_head: u32 = NONE,
    condvar_tree: u32 = NONE,
    condvar_key: u64 = 0,
    is_pinned: bool = false,
    is_user_thread: bool = true,
    dpc_flags: u32 = 0,
    timer_active: bool = false,
    wake_time: u64 = 0,
    signaled: bool = false,
    address_key_value: u32 = 0,
    synced_index: i32 = -1,
    wait_object_count: u32 = 0,
    wait_objects: [64]u32 = @splat(NONE),
    pinned_waiter_head: u32 = NONE,
    pinned_waiter_next: u32 = NONE,
    running_thread_count_owner: bool = false,
};

pub const CoreState = struct {
    needs_scheduling: bool = true,
    interrupt_task_runnable: bool = false,
    should_count_idle: bool = false,
    idle_count: u64 = 0,
    highest_priority_thread: u32 = NONE,
    prev_thread: u32 = NONE,
    current_thread: u32 = NONE,
    idle_thread: u32 = NONE,
    is_active: bool = false,
    last_context_switch_time: u64 = 0,
};

pub const Scheduler = struct {
    queue: pq.Queue = .{},
    threads: [pq.MAX_THREADS]Thread = @splat(.{}),
    cores: [NUM_CORES]CoreState = @splat(.{}),
    pinned: [NUM_CORES]u32 = @splat(NONE),
    scheduled_count: u64 = 0,
    update_needed: bool = false,
    lock_count: u32 = 0,
    ticks: u64 = 0,
    disable_dispatch_count: u32 = 0,
    current_core: i32 = 0,
    running_thread: [NUM_CORES]u32 = @splat(NONE),
    in_host_event: bool = false,

    fn increment_scheduled_count(self: *Scheduler, thread: u32) void {
        if (thread != NONE) {
            self.scheduled_count = self.scheduled_count + 1;
        }
    }

    pub fn get_current_thread(self: *const Scheduler) u32 {
        if (self.in_host_event) {
            return NONE;
        }
        return self.cores[@intCast(self.current_core)].current_thread;
    }

    pub fn set_scheduler_update_needed(self: *Scheduler) void {
        self.update_needed = true;
    }

    pub fn clear_scheduler_update_needed(self: *Scheduler) void {
        self.update_needed = false;
    }

    pub fn is_scheduler_update_needed(self: *const Scheduler) bool {
        return self.update_needed;
    }

    pub fn can_schedule(self: *const Scheduler) bool {
        return self.disable_dispatch_count == 0;
    }

    pub fn initialize_core(self: *Scheduler, core_id: usize, main_thread: u32, idle_thread: u32) void {
        self.cores[core_id].idle_thread = idle_thread;
        self.cores[core_id].current_thread = main_thread;
        self.cores[core_id].needs_scheduling = true;
    }

    pub fn activate(self: *Scheduler, core_id: usize) void {
        self.cores[core_id].is_active = true;
    }

    pub fn set_interrupt_task_runnable(self: *Scheduler, core_id: usize) void {
        self.cores[core_id].interrupt_task_runnable = true;
        self.cores[core_id].needs_scheduling = true;
    }

    fn update_highest_priority_thread(self: *Scheduler, core_id: usize, highest_thread: u32) u64 {
        const core = &self.cores[core_id];
        const prev_highest_thread = core.highest_priority_thread;
        if (prev_highest_thread != highest_thread) {
            if (prev_highest_thread != NONE) {
                self.increment_scheduled_count(prev_highest_thread);
                self.threads[prev_highest_thread].last_scheduled_tick = self.ticks;
            }
            if (core.should_count_idle) {
                if (highest_thread != NONE) {
                    self.running_thread[core_id] = highest_thread;
                } else {
                    core.idle_count = core.idle_count + 1;
                }
            }
            core.highest_priority_thread = highest_thread;
            core.needs_scheduling = true;
            return @as(u64, 1) << @intCast(core_id);
        }
        return 0;
    }

    fn active_core_of(self: *const Scheduler, thread: u32) i32 {
        return self.queue.members[thread].active_core;
    }

    fn priority_of(self: *const Scheduler, thread: u32) i32 {
        return self.queue.members[thread].priority;
    }

    fn set_active_core(self: *Scheduler, thread: u32, core: i32) void {
        self.queue.members[thread].active_core = core;
    }

    pub fn update_highest_priority_threads(self: *Scheduler) u64 {
        if (self.is_scheduler_update_needed()) {
            return self.update_highest_priority_threads_impl();
        }
        return 0;
    }

    fn update_highest_priority_threads_impl(self: *Scheduler) u64 {
        self.clear_scheduler_update_needed();
        var cores_needing_scheduling: u64 = 0;
        var idle_cores: u64 = 0;
        var top_threads: [NUM_CORES]u32 = @splat(NONE);
        for (0..NUM_CORES) |core_index| {
            const core_id: i32 = @intCast(core_index);
            var top_thread = self.queue.get_scheduled_front(core_id);
            if (top_thread != NONE) {
                const pinned = self.pinned[core_index];
                if (pinned != NONE and pinned != top_thread) {
                    if (self.threads[top_thread].num_kernel_waiters == 0) {
                        if (self.threads[pinned].state == STATE_RUNNABLE) {
                            top_thread = pinned;
                        } else {
                            top_thread = NONE;
                        }
                    }
                }
            } else {
                idle_cores = idle_cores | (@as(u64, 1) << @intCast(core_index));
            }
            top_threads[core_index] = top_thread;
            cores_needing_scheduling = cores_needing_scheduling | self.update_highest_priority_thread(core_index, top_threads[core_index]);
        }

        for (0..NUM_CORES) |_| {
            if (idle_cores == 0) {
                break;
            }
            const core_id: i32 = @intCast(@ctz(idle_cores));
            const core_index: usize = @intCast(core_id);
            var suggested = self.queue.get_suggested_front(core_id);
            if (suggested != NONE) {
                var migration_candidates: [NUM_CORES]i32 = @splat(0);
                var num_candidates: usize = 0;
                for (0..pq.MAX_THREADS) |_| {
                    if (suggested == NONE) {
                        break;
                    }
                    const suggested_core = self.active_core_of(suggested);
                    const top_thread = if (suggested_core >= 0) top_threads[@intCast(suggested_core)] else NONE;
                    if (top_thread != suggested) {
                        if (top_thread != NONE and self.priority_of(top_thread) < HIGHEST_CORE_MIGRATION_ALLOWED_PRIORITY) {
                            break;
                        }
                        self.set_active_core(suggested, core_id);
                        self.queue.change_core(suggested_core, suggested, false);
                        top_threads[core_index] = suggested;
                        cores_needing_scheduling = cores_needing_scheduling | self.update_highest_priority_thread(core_index, top_threads[core_index]);
                        break;
                    }
                    migration_candidates[num_candidates] = suggested_core;
                    num_candidates = num_candidates + 1;
                    suggested = self.queue.get_suggested_next(core_id, suggested);
                }
                if (suggested == NONE) {
                    for (0..num_candidates) |i| {
                        const candidate_core = migration_candidates[i];
                        const candidate_index: usize = @intCast(candidate_core);
                        suggested = top_threads[candidate_index];
                        const next_on_candidate_core = self.queue.get_scheduled_next(candidate_core, suggested);
                        if (next_on_candidate_core != NONE) {
                            top_threads[candidate_index] = next_on_candidate_core;
                            cores_needing_scheduling = cores_needing_scheduling | self.update_highest_priority_thread(candidate_index, top_threads[candidate_index]);
                            self.set_active_core(suggested, core_id);
                            self.queue.change_core(candidate_core, suggested, false);
                            top_threads[core_index] = suggested;
                            cores_needing_scheduling = cores_needing_scheduling | self.update_highest_priority_thread(core_index, top_threads[core_index]);
                            break;
                        }
                    }
                }
            }
            idle_cores = idle_cores & ~(@as(u64, 1) << @intCast(core_index));
        }
        return cores_needing_scheduling;
    }

    pub fn switch_thread(self: *Scheduler, core_id: usize, next_thread_in: u32) void {
        const core = &self.cores[core_id];
        var next_thread = next_thread_in;
        if (next_thread == NONE) {
            next_thread = core.idle_thread;
        }
        if (next_thread == NONE) {
            core.current_thread = NONE;
            return;
        }
        self.threads[next_thread].current_core = @intCast(core_id);
        if (next_thread == core.current_thread) {
            return;
        }
        const cur_thread = core.current_thread;
        core.last_context_switch_time = self.ticks;
        if (cur_thread != NONE and !self.threads[cur_thread].termination_requested and self.active_core_of(cur_thread) == @as(i32, @intCast(core_id))) {
            core.prev_thread = cur_thread;
        } else {
            core.prev_thread = NONE;
        }
        core.current_thread = next_thread;
    }

    pub fn schedule_core(self: *Scheduler, core_id: usize) u32 {
        const core = &self.cores[core_id];
        core.needs_scheduling = false;
        var highest = core.highest_priority_thread;
        if (core.interrupt_task_runnable) {
            highest = NONE;
        }
        if (highest != NONE and highest == core.current_thread) {
            return highest;
        }
        self.switch_thread(core_id, highest);
        return core.current_thread;
    }

    pub fn clear_previous_thread(self: *Scheduler, thread: u32) void {
        for (0..NUM_CORES) |i| {
            if (self.cores[i].prev_thread == thread) {
                self.cores[i].prev_thread = NONE;
            }
        }
    }

    pub fn on_thread_state_changed(self: *Scheduler, thread: u32, old_state: u16) void {
        const cur_state = self.threads[thread].state;
        if (cur_state != old_state) {
            if (old_state == STATE_RUNNABLE) {
                self.queue.remove(thread);
                self.increment_scheduled_count(thread);
                self.set_scheduler_update_needed();
            } else if (cur_state == STATE_RUNNABLE) {
                self.queue.push_back(thread);
                self.increment_scheduled_count(thread);
                self.set_scheduler_update_needed();
            }
        }
    }

    pub fn on_thread_priority_changed(self: *Scheduler, thread: u32, old_priority: i32) void {
        if (self.threads[thread].state == STATE_RUNNABLE) {
            const is_current = thread == self.get_current_thread();
            self.queue.change_priority(old_priority, is_current, thread);
            self.increment_scheduled_count(thread);
            self.set_scheduler_update_needed();
        }
    }

    pub fn on_thread_affinity_mask_changed(self: *Scheduler, thread: u32, old_affinity: u64, old_core: i32) void {
        if (self.threads[thread].state == STATE_RUNNABLE) {
            self.queue.change_affinity_mask(old_core, old_affinity, thread);
            self.increment_scheduled_count(thread);
            self.set_scheduler_update_needed();
        }
    }

    pub fn rotate_scheduled_queue(self: *Scheduler, core_id: i32, priority: i32) void {
        const top_thread = self.queue.get_scheduled_front_priority(core_id, priority);
        var next_thread: u32 = NONE;
        if (top_thread != NONE) {
            next_thread = self.queue.move_to_scheduled_back(top_thread);
            if (next_thread != top_thread) {
                self.increment_scheduled_count(top_thread);
                self.increment_scheduled_count(next_thread);
            }
        }

        var suggested = self.queue.get_suggested_front_priority(core_id, priority);
        for (0..pq.MAX_THREADS) |_| {
            if (suggested == NONE) {
                break;
            }
            const suggested_core = self.active_core_of(suggested);
            const top_on_suggested_core = if (suggested_core >= 0) self.queue.get_scheduled_front(suggested_core) else NONE;
            if (top_on_suggested_core != suggested) {
                if (top_thread != next_thread and next_thread != NONE and self.threads[next_thread].last_scheduled_tick < self.threads[suggested].last_scheduled_tick) {
                    suggested = NONE;
                    break;
                }
                if (top_on_suggested_core == NONE or self.priority_of(top_on_suggested_core) >= HIGHEST_CORE_MIGRATION_ALLOWED_PRIORITY) {
                    self.set_active_core(suggested, core_id);
                    self.queue.change_core(suggested_core, suggested, true);
                    self.increment_scheduled_count(suggested);
                    break;
                }
            }
            suggested = self.queue.get_same_priority_next(core_id, suggested);
        }

        var best_thread = self.queue.get_scheduled_front(core_id);
        if (best_thread != NONE and best_thread == self.get_current_thread()) {
            best_thread = self.queue.get_scheduled_next(core_id, best_thread);
        }
        if (best_thread != NONE and self.priority_of(best_thread) >= priority) {
            var suggested_front = self.queue.get_suggested_front(core_id);
            for (0..pq.MAX_THREADS) |_| {
                if (suggested_front == NONE) {
                    break;
                }
                if (self.priority_of(suggested_front) >= self.priority_of(best_thread)) {
                    break;
                }
                const suggested_core = self.active_core_of(suggested_front);
                const top_on_suggested_core = if (suggested_core >= 0) self.queue.get_scheduled_front(suggested_core) else NONE;
                if (top_on_suggested_core != suggested_front) {
                    if (top_on_suggested_core == NONE or self.priority_of(top_on_suggested_core) >= HIGHEST_CORE_MIGRATION_ALLOWED_PRIORITY) {
                        self.set_active_core(suggested_front, core_id);
                        self.queue.change_core(suggested_core, suggested_front, true);
                        self.increment_scheduled_count(suggested_front);
                        break;
                    }
                }
                suggested_front = self.queue.get_suggested_next(core_id, suggested_front);
            }
        }
        self.set_scheduler_update_needed();
    }

    pub fn yield_without_core_migration(self: *Scheduler) void {
        const cur_thread = self.get_current_thread();
        if (self.threads[cur_thread].yield_schedule_count == self.scheduled_count) {
            return;
        }
        if (self.threads[cur_thread].state == STATE_RUNNABLE) {
            const next_thread = self.queue.move_to_scheduled_back(cur_thread);
            self.increment_scheduled_count(cur_thread);
            if (next_thread != cur_thread) {
                self.set_scheduler_update_needed();
            } else {
                self.threads[cur_thread].yield_schedule_count = self.scheduled_count;
            }
        }
    }

    pub fn yield_with_core_migration(self: *Scheduler) void {
        const cur_thread = self.get_current_thread();
        if (self.threads[cur_thread].yield_schedule_count == self.scheduled_count) {
            return;
        }
        if (self.threads[cur_thread].state == STATE_RUNNABLE) {
            const core_id = self.active_core_of(cur_thread);
            const next_thread = self.queue.move_to_scheduled_back(cur_thread);
            self.increment_scheduled_count(cur_thread);
            var recheck = false;
            var suggested = self.queue.get_suggested_front(core_id);
            for (0..pq.MAX_THREADS) |_| {
                if (suggested == NONE) {
                    break;
                }
                const suggested_core = self.active_core_of(suggested);
                const running_on_suggested_core = if (suggested_core >= 0) self.cores[@intCast(suggested_core)].highest_priority_thread else NONE;
                if (running_on_suggested_core != suggested) {
                    if (self.priority_of(suggested) > self.priority_of(cur_thread) or
                        (self.priority_of(suggested) == self.priority_of(cur_thread) and next_thread != cur_thread and
                            self.threads[next_thread].last_scheduled_tick < self.threads[suggested].last_scheduled_tick))
                    {
                        suggested = NONE;
                        break;
                    }
                    if (running_on_suggested_core == NONE or self.priority_of(running_on_suggested_core) >= HIGHEST_CORE_MIGRATION_ALLOWED_PRIORITY) {
                        self.set_active_core(suggested, core_id);
                        self.queue.change_core(suggested_core, suggested, true);
                        self.increment_scheduled_count(suggested);
                        break;
                    } else {
                        recheck = true;
                    }
                }
                suggested = self.queue.get_suggested_next(core_id, suggested);
            }
            if (suggested != NONE or next_thread != cur_thread) {
                self.set_scheduler_update_needed();
            } else if (!recheck) {
                self.threads[cur_thread].yield_schedule_count = self.scheduled_count;
            }
        }
    }

    pub fn yield_to_any_thread(self: *Scheduler) void {
        const cur_thread = self.get_current_thread();
        if (self.threads[cur_thread].yield_schedule_count == self.scheduled_count) {
            return;
        }
        if (self.threads[cur_thread].state == STATE_RUNNABLE) {
            const core_id = self.active_core_of(cur_thread);
            self.set_active_core(cur_thread, -1);
            self.queue.change_core(core_id, cur_thread, false);
            self.increment_scheduled_count(cur_thread);
            if (self.queue.get_scheduled_front(core_id) == NONE) {
                var suggested = self.queue.get_suggested_front(core_id);
                for (0..pq.MAX_THREADS) |_| {
                    if (suggested == NONE) {
                        break;
                    }
                    const suggested_core = self.active_core_of(suggested);
                    const top_on_suggested_core = if (suggested_core >= 0) self.queue.get_scheduled_front(suggested_core) else NONE;
                    if (top_on_suggested_core != suggested) {
                        if (top_on_suggested_core == NONE or self.priority_of(top_on_suggested_core) >= HIGHEST_CORE_MIGRATION_ALLOWED_PRIORITY) {
                            self.set_active_core(suggested, core_id);
                            self.queue.change_core(suggested_core, suggested, false);
                            self.increment_scheduled_count(suggested);
                        }
                        break;
                    }
                    suggested = self.queue.get_suggested_next(core_id, suggested);
                }
                if (suggested != cur_thread) {
                    self.set_scheduler_update_needed();
                } else {
                    self.threads[cur_thread].yield_schedule_count = self.scheduled_count;
                }
            } else {
                self.set_scheduler_update_needed();
            }
        }
    }
};
