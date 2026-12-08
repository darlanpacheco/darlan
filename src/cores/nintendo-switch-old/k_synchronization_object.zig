const k = @import("k_thread.zig");
const sch = @import("k_scheduler.zig");
const results = @import("svc_results.zig");

pub const ARGUMENT_HANDLE_COUNT_MAX: usize = 0x40;

pub fn wait(kernel: *k.Kernel, out_index: *i32, objects: []const u32, timeout: i64) u32 {
    const thread = kernel.current_thread();
    if (kernel.is_termination_requested(thread)) {
        return results.TERMINATION_REQUESTED;
    }
    for (0..objects.len) |i| {
        if (kernel.is_signaled(objects[i])) {
            out_index.* = @intCast(i);
            return results.SUCCESS;
        }
    }
    if (timeout == 0) {
        return results.TIMED_OUT;
    }
    const t = kernel.thread(thread);
    if (t.wait_cancelled) {
        t.wait_cancelled = false;
        return results.CANCELLED;
    }
    for (0..objects.len) |i| {
        t.wait_objects[i] = objects[i];
        kernel.sync_link(objects[i], thread);
    }
    t.wait_object_count = @intCast(objects.len);
    t.cancellable = true;
    t.synced_index = -1;
    kernel.begin_wait(thread, sch.QUEUE_SYNC, timeout > 0);
    if (timeout > 0) {
        kernel.register_absolute_task(thread, @intCast(timeout));
    }
    return k.BLOCKED;
}

pub fn wait_result(kernel: *k.Kernel, thread: u32, out_index: *i32) u32 {
    out_index.* = kernel.thread(thread).synced_index;
    return kernel.thread(thread).wait_result;
}
