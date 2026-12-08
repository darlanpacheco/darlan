const std = @import("std");
const c = std.c;

pub const RwLockAttr = extern struct { data: [8]u8 align(8) = @splat(0) };
extern "c" fn pthread_rwlockattr_init(attr: *RwLockAttr) c_int;
extern "c" fn pthread_rwlockattr_setkind_np(attr: *RwLockAttr, kind: c_int) c_int;
extern "c" fn pthread_rwlock_init(lock: *c.pthread_rwlock_t, attr: ?*const RwLockAttr) c_int;
extern "c" fn pthread_detach(thread: c.pthread_t) c_int;

const PREFER_WRITER_NONRECURSIVE: c_int = 2;

pub const Mutex = struct {
    inner: c.pthread_mutex_t = .{},

    pub fn lock(self: *Mutex) void {
        _ = c.pthread_mutex_lock(&self.inner);
    }

    pub fn unlock(self: *Mutex) void {
        _ = c.pthread_mutex_unlock(&self.inner);
    }
};

pub const Condition = struct {
    inner: c.pthread_cond_t = .{},

    pub fn wait(self: *Condition, mutex: *Mutex) void {
        _ = c.pthread_cond_wait(&self.inner, &mutex.inner);
    }

    pub fn timed_wait(self: *Condition, mutex: *Mutex, nanoseconds: u64) void {
        var now: c.timespec = undefined;
        _ = c.clock_gettime(.REALTIME, &now);
        const total: u64 = @as(u64, @intCast(now.nsec)) + nanoseconds;
        const limit: c.timespec = .{ .sec = now.sec + @as(@TypeOf(now.sec), @intCast(total / 1000000000)), .nsec = @intCast(total % 1000000000) };
        _ = c.pthread_cond_timedwait(&self.inner, &mutex.inner, &limit);
    }

    pub fn signal(self: *Condition) void {
        _ = c.pthread_cond_signal(&self.inner);
    }

    pub fn broadcast(self: *Condition) void {
        _ = c.pthread_cond_broadcast(&self.inner);
    }
};

pub const RwLock = struct {
    inner: c.pthread_rwlock_t = .{},

    pub fn init(self: *RwLock) void {
        var attr: RwLockAttr = .{};
        _ = pthread_rwlockattr_init(&attr);
        _ = pthread_rwlockattr_setkind_np(&attr, PREFER_WRITER_NONRECURSIVE);
        _ = pthread_rwlock_init(&self.inner, &attr);
    }

    pub fn lock_shared(self: *RwLock) void {
        _ = c.pthread_rwlock_rdlock(&self.inner);
    }

    pub fn lock_exclusive(self: *RwLock) void {
        _ = c.pthread_rwlock_wrlock(&self.inner);
    }

    pub fn unlock(self: *RwLock) void {
        _ = c.pthread_rwlock_unlock(&self.inner);
    }
};

fn thread_entry(argument: ?*anyopaque) callconv(.c) ?*anyopaque {
    const index: usize = @intFromPtr(argument);
    entry_function(index);
    return null;
}

var entry_function: *const fn (usize) void = undefined;

pub fn spawn(function: *const fn (usize) void, index: usize) void {
    entry_function = function;
    var handle: c.pthread_t = undefined;
    if (c.pthread_create(&handle, null, &thread_entry, @ptrFromInt(index)) != .SUCCESS) {
        @panic("thread spawn error");
    }
    _ = pthread_detach(handle);
}
