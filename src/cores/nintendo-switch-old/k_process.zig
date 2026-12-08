const k = @import("k_thread.zig");
const sch = @import("k_scheduler.zig");
const results = @import("svc_results.zig");

pub const NONE: u32 = 0xFFFFFFFF;
pub const MAX_SHARED_MEMORIES: usize = 16;
pub const EXCEPTION_KEY: u64 = 1;
pub const SYNC_PROCESS: u32 = 448;

pub const STATE_CREATED: u32 = 0;
pub const STATE_CREATED_ATTACHED: u32 = 1;
pub const STATE_RUNNING: u32 = 2;
pub const STATE_CRASHED: u32 = 3;
pub const STATE_RUNNING_ATTACHED: u32 = 4;
pub const STATE_TERMINATING: u32 = 5;
pub const STATE_TERMINATED: u32 = 6;
pub const STATE_DEBUG_BREAK: u32 = 7;

pub const ACTIVITY_RUNNABLE: u32 = 0;
pub const ACTIVITY_PAUSED: u32 = 1;

pub const SharedMemoryInfo = struct {
    used: bool = false,
    object: u32 = 0,
    count: u32 = 0,
};

pub const Process = struct {
    state: u32 = STATE_RUNNING,
    is_signaled: bool = false,
    is_suspended: bool = false,
    exception_thread: u32 = NONE,
    shared_memories: [MAX_SHARED_MEMORIES]SharedMemoryInfo = @splat(.{}),
    running_thread_count: u32 = 0,

    pub fn change_state(self: *Process, kernel: *k.Kernel, new_state: u32) void {
        if (self.state != new_state) {
            self.state = new_state;
            self.is_signaled = true;
            kernel.sync_objects[SYNC_PROCESS].signaled = true;
            kernel.notify_available_object(SYNC_PROCESS);
        }
    }

    pub fn reset(self: *Process, kernel: *k.Kernel) u32 {
        if (self.state == STATE_TERMINATED) {
            return results.INVALID_STATE;
        }
        if (!self.is_signaled) {
            return results.INVALID_STATE;
        }
        self.is_signaled = false;
        kernel.sync_objects[SYNC_PROCESS].signaled = false;
        return results.SUCCESS;
    }

    pub fn terminate_children(self: *Process, kernel: *k.Kernel, thread_to_not_terminate: u32) void {
        _ = self;
        if (thread_to_not_terminate != NONE and kernel.scheduler.pinned[@intCast(kernel.scheduler.current_core)] == thread_to_not_terminate) {
            kernel.unpin(thread_to_not_terminate);
            kernel.scheduler.pinned[@intCast(kernel.scheduler.current_core)] = NONE;
            kernel.scheduler.set_scheduler_update_needed();
        }
        for (0..k.MAX_THREADS) |i| {
            const index: u32 = @intCast(i);
            if (index == thread_to_not_terminate) {
                continue;
            }
            const t = kernel.thread(index);
            if (t.used and kernel.get_state(index) != sch.STATE_TERMINATED) {
                _ = kernel.request_terminate(index);
            }
        }
    }

    pub fn start_termination(self: *Process, kernel: *k.Kernel, current_thread: u32) void {
        self.terminate_children(kernel, current_thread);
    }

    pub fn finish_termination(self: *Process, kernel: *k.Kernel) void {
        self.change_state(kernel, STATE_TERMINATED);
    }

    pub fn exit(self: *Process, kernel: *k.Kernel, current_thread: u32) bool {
        var needs_terminate = false;
        if (self.state == STATE_RUNNING or self.state == STATE_RUNNING_ATTACHED or self.state == STATE_DEBUG_BREAK) {
            self.change_state(kernel, STATE_TERMINATING);
            needs_terminate = true;
        }
        if (needs_terminate) {
            self.start_termination(kernel, current_thread);
            self.finish_termination(kernel);
        }
        kernel.exit_thread(current_thread);
        return needs_terminate;
    }

    pub fn terminate(self: *Process, kernel: *k.Kernel, current_thread: u32) u32 {
        if (self.state == STATE_CREATED or self.state == STATE_CREATED_ATTACHED) {
            return results.INVALID_STATE;
        }
        if (self.state == STATE_RUNNING or self.state == STATE_RUNNING_ATTACHED or self.state == STATE_CRASHED or self.state == STATE_DEBUG_BREAK) {
            self.change_state(kernel, STATE_TERMINATING);
            self.start_termination(kernel, current_thread);
            self.finish_termination(kernel);
        }
        return results.SUCCESS;
    }

    pub fn increment_running_thread_count(self: *Process) void {
        self.running_thread_count = self.running_thread_count + 1;
    }

    pub fn decrement_running_thread_count(self: *Process, kernel: *k.Kernel, current_thread: u32) void {
        if (self.running_thread_count > 0) {
            self.running_thread_count = self.running_thread_count - 1;
            if (self.running_thread_count == 0) {
                _ = self.terminate(kernel, current_thread);
            }
        }
    }

    pub fn enter_user_exception(self: *Process, kernel: *k.Kernel, current_thread: u32) bool {
        if (self.exception_thread == current_thread) {
            return false;
        }
        if (kernel.is_termination_requested(current_thread)) {
            return false;
        }
        if (self.exception_thread == NONE) {
            self.exception_thread = current_thread;
            kernel.scheduler.set_scheduler_update_needed();
            return true;
        }
        const t = kernel.thread(current_thread);
        t.address_key = EXCEPTION_KEY;
        t.is_kernel_address_key = true;
        kernel.add_waiter(self.exception_thread, current_thread);
        kernel.begin_wait(current_thread, sch.QUEUE_PROCESS_EXCEPTION, false);
        return true;
    }

    pub fn leave_user_exception(self: *Process, kernel: *k.Kernel, current_thread: u32) bool {
        return self.release_user_exception(kernel, current_thread);
    }

    pub fn release_user_exception(self: *Process, kernel: *k.Kernel, thread: u32) bool {
        if (self.exception_thread != thread) {
            return false;
        }
        self.exception_thread = NONE;
        var has_waiters = false;
        const next = kernel.remove_waiter_by_key(thread, &has_waiters, EXCEPTION_KEY, true);
        if (next != NONE) {
            kernel.end_wait(next, results.SUCCESS);
        }
        kernel.scheduler.set_scheduler_update_needed();
        return true;
    }

    pub fn add_shared_memory(self: *Process, object: u32) u32 {
        for (0..MAX_SHARED_MEMORIES) |i| {
            if (self.shared_memories[i].used and self.shared_memories[i].object == object) {
                self.shared_memories[i].count = self.shared_memories[i].count + 1;
                return results.SUCCESS;
            }
        }
        for (0..MAX_SHARED_MEMORIES) |i| {
            if (!self.shared_memories[i].used) {
                self.shared_memories[i] = .{ .used = true, .object = object, .count = 1 };
                return results.SUCCESS;
            }
        }
        return results.OUT_OF_RESOURCE;
    }

    pub fn remove_shared_memory(self: *Process, object: u32) void {
        for (0..MAX_SHARED_MEMORIES) |i| {
            if (self.shared_memories[i].used and self.shared_memories[i].object == object) {
                self.shared_memories[i].count = self.shared_memories[i].count - 1;
                if (self.shared_memories[i].count == 0) {
                    self.shared_memories[i] = .{};
                }
                return;
            }
        }
    }

    pub fn set_activity(self: *Process, kernel: *k.Kernel, activity: u32) u32 {
        if (self.state == STATE_TERMINATING or self.state == STATE_TERMINATED) {
            return results.INVALID_STATE;
        }
        if (activity == ACTIVITY_PAUSED) {
            if (self.is_suspended) {
                return results.INVALID_STATE;
            }
            for (0..k.MAX_THREADS) |i| {
                if (kernel.thread(@intCast(i)).used) {
                    kernel.request_suspend(@intCast(i), k.SUSPEND_PROCESS);
                }
            }
            self.is_suspended = true;
        } else {
            if (!self.is_suspended) {
                return results.INVALID_STATE;
            }
            for (0..k.MAX_THREADS) |i| {
                if (kernel.thread(@intCast(i)).used) {
                    kernel.resume_thread(@intCast(i), k.SUSPEND_PROCESS);
                }
            }
            self.is_suspended = false;
        }
        return results.SUCCESS;
    }

    pub fn pin_current_thread(self: *Process, kernel: *k.Kernel, current_thread: u32) void {
        _ = self;
        const core_id = kernel.scheduler.current_core;
        if (!kernel.is_termination_requested(current_thread)) {
            kernel.scheduler.pinned[@intCast(core_id)] = current_thread;
            kernel.pin(current_thread, core_id);
            kernel.scheduler.set_scheduler_update_needed();
        }
    }

    pub fn unpin_current_thread(self: *Process, kernel: *k.Kernel, current_thread: u32) void {
        _ = self;
        const core_id = kernel.scheduler.current_core;
        kernel.unpin(current_thread);
        kernel.scheduler.pinned[@intCast(core_id)] = NONE;
        kernel.scheduler.set_scheduler_update_needed();
    }

    pub fn unpin_thread(self: *Process, kernel: *k.Kernel, thread: u32) void {
        _ = self;
        const core_id = kernel.get_active_core(thread);
        kernel.scheduler.pinned[@intCast(core_id)] = NONE;
        kernel.unpin(thread);
        kernel.scheduler.set_scheduler_update_needed();
    }
};
