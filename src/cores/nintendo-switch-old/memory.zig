const std = @import("std");
const builtin = @import("builtin");

extern "c" fn mmap(address: ?*anyopaque, length: usize, protection: c_int, flags: c_int, descriptor: c_int, offset: i64) ?*anyopaque;
extern "c" fn mprotect(address: *anyopaque, length: usize, protection: c_int) c_int;
extern "c" fn memfd_create(name: [*:0]const u8, flags: c_uint) c_int;
extern "c" fn ftruncate(descriptor: c_int, length: i64) c_int;
extern "c" fn munmap(address: *anyopaque, length: usize) c_int;
extern "c" fn close(descriptor: c_int) c_int;

const ARENA_SIZE: usize = (1 << 39) + 0x10000;
const BACKING_SIZE: usize = 1 << 36;
const MAP_PRIVATE_ANONYMOUS_FIXED_NORESERVE: c_int = 0x4032;
const MAP_SHARED_FIXED: c_int = 0x11;
const MAP_SHARED_NORESERVE: c_int = 0x4001;

pub var arena: usize = 0;
var backing_fd: c_int = -1;
var backing_base: usize = 0;

const kb = @import("k_memory_block.zig");

pub const PAGE_SIZE: u64 = 0x1000;
pub const PAGE_BITS: u6 = 12;

pub const PERM_READ: u8 = 1;
pub const PERM_WRITE: u8 = 2;
pub const PERM_EXEC: u8 = 4;

pub const STATE_FREE: u32 = kb.STATE_FREE;
pub const STATE_IO: u32 = kb.STATE_IO_MEMORY;
pub const STATE_STATIC: u32 = kb.STATE_STATIC;
pub const STATE_CODE: u32 = kb.STATE_CODE;
pub const STATE_CODE_DATA: u32 = kb.STATE_CODE_DATA;
pub const STATE_NORMAL: u32 = kb.STATE_NORMAL;
pub const STATE_SHARED: u32 = kb.STATE_SHARED;
pub const STATE_ALIAS: u32 = kb.STATE_NORMAL;
pub const STATE_ALIAS_CODE: u32 = kb.STATE_ALIAS_CODE;
pub const STATE_ALIAS_CODE_DATA: u32 = kb.STATE_ALIAS_CODE_DATA;
pub const STATE_IPC: u32 = kb.STATE_IPC;
pub const STATE_STACK: u32 = kb.STATE_STACK;
pub const STATE_THREAD_LOCAL: u32 = kb.STATE_THREAD_LOCAL;
pub const STATE_TRANSFERRED: u32 = kb.STATE_TRANSFERRED;
pub const STATE_SHARED_TRANSFERRED: u32 = kb.STATE_SHARED_TRANSFERRED;
pub const STATE_SHARED_CODE: u32 = kb.STATE_SHARED_CODE;
pub const STATE_IO_MEMORY: u32 = kb.STATE_IO_MEMORY;
pub const STATE_KERNEL: u32 = kb.STATE_KERNEL;
pub const STATE_GENERATED_CODE: u32 = kb.STATE_GENERATED_CODE;
pub const STATE_CODE_OUT: u32 = kb.STATE_CODE_OUT;

const L1_BITS: u6 = 15;
const L2_BITS: u6 = 12;
const L2_SIZE: usize = 1 << L2_BITS;
const ADDRESS_LIMIT: u64 = @as(u64, 1) << 39;

pub const Entry = struct {
    host: usize = 0,
    perm: u8 = 0,
    state: u32 = 0,
    attr: u8 = 0,
    watch: bool = false,
};

pub const Region = struct {
    base: u64,
    size: u64,
    state: u32,
    attr: u8,
    perm: u8,
};

pub var code_generation: u64 = 0;
pub var map_generation: u64 = 0;
pub var watch_hook: ?*const fn (u64) void = null;

threadlocal var cache_generation: u64 = ~@as(u64, 0);
threadlocal var read_page: u64 = ~@as(u64, 0);
threadlocal var read_host: usize = 0;
threadlocal var write_page: u64 = ~@as(u64, 0);
threadlocal var write_host: usize = 0;

pub const Memory = struct {
    l1: [1 << L1_BITS]?*[L2_SIZE]Entry = @splat(null),
    allocator: std.mem.Allocator,
    fault_address: u64 = 0,
    fault_write: bool = false,
    faulted: bool = false,

    backing_used: usize = 0,

    pub fn init(allocator: std.mem.Allocator) Memory {
        if (builtin.os.tag == .linux) {
            if (arena != 0) {
                _ = mmap(@ptrFromInt(arena), ARENA_SIZE, 0, MAP_PRIVATE_ANONYMOUS_FIXED_NORESERVE, -1, 0);
                _ = munmap(@ptrFromInt(backing_base), BACKING_SIZE);
                _ = close(backing_fd);
            } else {
                const found = mmap(null, ARENA_SIZE, 0, MAP_PRIVATE_ANONYMOUS_FIXED_NORESERVE & ~@as(c_int, 0x10), -1, 0);
                arena = if (found != null and @intFromPtr(found.?) != ~@as(usize, 0)) @intFromPtr(found.?) else 0;
            }
            backing_fd = memfd_create("switch", 0);
            _ = ftruncate(backing_fd, BACKING_SIZE);
            const mapped = mmap(null, BACKING_SIZE, 3, MAP_SHARED_NORESERVE, backing_fd, 0);
            backing_base = if (mapped != null and @intFromPtr(mapped.?) != ~@as(usize, 0)) @intFromPtr(mapped.?) else 0;
        }
        return .{ .allocator = allocator };
    }

    fn backing_alloc(self: *Memory, size: usize) usize {
        if (backing_base == 0) {
            const bytes = if (self.allocator.alloc(u8, size)) |found| found else |_| return 0;
            @memset(bytes, 0);
            return @intFromPtr(bytes.ptr);
        }
        if (self.backing_used + size > BACKING_SIZE) {
            return 0;
        }
        const base = backing_base + self.backing_used;
        self.backing_used = self.backing_used + size;
        return base;
    }

    fn arena_protection(e: *const Entry) c_int {
        if (e.state == STATE_FREE or e.host == 0 or e.perm == 0) {
            return 0;
        }
        return if ((e.perm & PERM_WRITE) != 0 and !e.watch) 3 else 1;
    }

    fn arena_run(self: *Memory, address: u64, from: usize, to: usize, host: usize, protection: c_int, remap: bool) void {
        _ = self;
        const where: *anyopaque = @ptrFromInt(arena + @as(usize, @intCast(address)) + from * PAGE_SIZE);
        const length = (to - from) * PAGE_SIZE;
        if (!remap) {
            _ = mprotect(where, length, protection);
        } else if (host == 0) {
            _ = mmap(where, length, 0, MAP_PRIVATE_ANONYMOUS_FIXED_NORESERVE, -1, 0);
        } else {
            _ = mmap(where, length, protection, MAP_SHARED_FIXED, backing_fd, @intCast(host - backing_base));
        }
    }

    fn apply(self: *Memory, address: u64, size: u64, remap: bool) void {
        if (arena == 0) {
            return;
        }
        const count: usize = @intCast(size >> PAGE_BITS);
        var from: usize = 0;
        var run_host: usize = 0;
        var run_protection: c_int = 0;
        for (0..count + 1) |i| {
            var host: usize = 0;
            var protection: c_int = 0;
            if (i < count) {
                if (self.entry_for(address + i * PAGE_SIZE, false)) |e| {
                    host = e.host;
                    protection = arena_protection(e);
                }
            }
            const joins = i < count and i > from and protection == run_protection and (!remap or (host == 0 and run_host == 0) or (host != 0 and run_host != 0 and host == run_host + (i - from) * PAGE_SIZE));
            if (i > from and !joins) {
                self.arena_run(address, from, i, run_host, run_protection, remap);
            }
            if (i < count and (i == from or !joins)) {
                from = i;
                run_host = host;
                run_protection = protection;
            }
        }
    }

    fn entry_for(self: *Memory, address: u64, create: bool) ?*Entry {
        if (address >= ADDRESS_LIMIT) {
            return null;
        }
        const page = address >> PAGE_BITS;
        const top: usize = @intCast(page >> L2_BITS);
        const low: usize = @intCast(page & (L2_SIZE - 1));
        if (self.l1[top] == null) {
            if (!create) {
                return null;
            }
            const table = if (self.allocator.create([L2_SIZE]Entry)) |found| found else |_| return null;
            table.* = @splat(.{});
            self.l1[top] = table;
        }
        return &self.l1[top].?[low];
    }

    pub fn lookup(self: *Memory, address: u64) ?*const Entry {
        const e = if (self.entry_for(address, false)) |found| found else return null;
        if (e.state == STATE_FREE) {
            return null;
        }
        return e;
    }

    pub fn map_new(self: *Memory, address: u64, size: u64, perm: u8, state: u32) bool {
        map_generation = map_generation + 1;
        if ((perm & PERM_EXEC) != 0) {
            code_generation = code_generation + 1;
        }
        if ((address & (PAGE_SIZE - 1)) != 0 or (size & (PAGE_SIZE - 1)) != 0 or size == 0) {
            return false;
        }
        const base = self.backing_alloc(@intCast(size));
        if (base == 0) {
            return false;
        }
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            const e = if (self.entry_for(address + i * PAGE_SIZE, true)) |found| found else return false;
            e.* = .{ .host = base + i * PAGE_SIZE, .perm = perm, .state = state, .attr = 0 };
        }
        self.apply(address, size, true);
        return true;
    }

    pub fn map_alias(self: *Memory, address: u64, source: u64, size: u64, perm: u8, state: u32) bool {
        map_generation = map_generation + 1;
        if ((perm & PERM_EXEC) != 0) {
            code_generation = code_generation + 1;
        }
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            const from = if (self.entry_for(source + i * PAGE_SIZE, false)) |found| found else return false;
            const host = from.host;
            const e = if (self.entry_for(address + i * PAGE_SIZE, true)) |found| found else return false;
            e.* = .{ .host = host, .perm = perm, .state = state, .attr = 0 };
        }
        self.apply(address, size, true);
        return true;
    }

    pub fn unmap(self: *Memory, address: u64, size: u64) void {
        map_generation = map_generation + 1;
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            if (self.entry_for(address + i * PAGE_SIZE, false)) |e| {
                if ((e.perm & PERM_EXEC) != 0) {
                    code_generation = code_generation + 1;
                }
                e.* = .{};
            }
        }
        self.apply(address, size, true);
    }

    pub fn protect(self: *Memory, address: u64, size: u64, perm: u8) bool {
        map_generation = map_generation + 1;
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            const e = if (self.entry_for(address + i * PAGE_SIZE, false)) |found| found else return false;
            if (e.state == STATE_FREE) {
                return false;
            }
            if (((e.perm | perm) & PERM_EXEC) != 0 and e.perm != perm) {
                code_generation = code_generation + 1;
            }
            e.perm = perm;
        }
        self.apply(address, size, false);
        return true;
    }

    pub fn set_state(self: *Memory, address: u64, size: u64, state: u32) void {
        map_generation = map_generation + 1;
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            if (self.entry_for(address + i * PAGE_SIZE, false)) |e| {
                e.state = state;
            }
        }
        self.apply(address, size, false);
    }

    pub fn set_attr(self: *Memory, address: u64, size: u64, mask: u8, value: u8) void {
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            if (self.entry_for(address + i * PAGE_SIZE, false)) |e| {
                e.attr = (e.attr & ~mask) | value;
            }
        }
    }

    fn key_at(self: *Memory, address: u64) [3]u32 {
        if (self.entry_for(address, false)) |e| {
            return .{ e.state, e.perm, e.attr };
        }
        return .{ STATE_FREE, 0, 0 };
    }

    fn chunk_is_empty(self: *Memory, address: u64) bool {
        const top: usize = @intCast((address >> PAGE_BITS) >> L2_BITS);
        return self.l1[top] == null;
    }

    pub fn query(self: *Memory, address: u64) Region {
        const base = address & ~(PAGE_SIZE - 1);
        const key = self.key_at(base);
        const chunk: u64 = PAGE_SIZE << L2_BITS;
        var start = base;
        for (0..1 << 20) |_| {
            if (start == 0) {
                break;
            }
            if (key[0] == STATE_FREE and (start & (chunk - 1)) == 0 and self.chunk_is_empty(start - PAGE_SIZE)) {
                start = start - chunk;
                continue;
            }
            const before = self.key_at(start - PAGE_SIZE);
            if (before[0] != key[0] or before[1] != key[1] or before[2] != key[2]) {
                break;
            }
            start = start - PAGE_SIZE;
        }
        var end = base + PAGE_SIZE;
        for (0..1 << 20) |_| {
            if (end >= ADDRESS_LIMIT) {
                break;
            }
            if (key[0] == STATE_FREE and (end & (chunk - 1)) == 0 and self.chunk_is_empty(end)) {
                end = end + chunk;
                continue;
            }
            const after = self.key_at(end);
            if (after[0] != key[0] or after[1] != key[1] or after[2] != key[2]) {
                break;
            }
            end = end + PAGE_SIZE;
        }
        return .{ .base = start, .size = end - start, .state = key[0], .attr = @truncate(key[2]), .perm = @truncate(key[1]) };
    }

    fn host_pointer(self: *Memory, address: u64, writing: bool) ?[*]u8 {
        const page = address >> PAGE_BITS;
        const generation = @atomicLoad(u64, &map_generation, .acquire);
        if (cache_generation != generation) {
            cache_generation = generation;
            read_page = ~@as(u64, 0);
            write_page = ~@as(u64, 0);
        }
        if (writing) {
            if (page == write_page) {
                return @ptrFromInt(write_host + @as(usize, @intCast(address & (PAGE_SIZE - 1))));
            }
        } else if (page == read_page) {
            return @ptrFromInt(read_host + @as(usize, @intCast(address & (PAGE_SIZE - 1))));
        }
        const e = if (self.entry_for(address, false)) |found| found else {
            self.faulted = true;
            self.fault_address = address;
            self.fault_write = writing;
            return null;
        };
        const needed: u8 = if (writing) PERM_WRITE else PERM_READ;
        if (e.state == STATE_FREE or (e.perm & needed) == 0) {
            self.faulted = true;
            self.fault_address = address;
            self.fault_write = writing;
            return null;
        }
        if (writing) {
            if (e.watch) {
                e.watch = false;
                self.apply(page << PAGE_BITS, PAGE_SIZE, false);
                if (watch_hook) |hook| {
                    hook(page << PAGE_BITS);
                }
            }
            write_page = page;
            write_host = e.host;
        } else {
            read_page = page;
            read_host = e.host;
        }
        return @ptrFromInt(e.host + @as(usize, @intCast(address & (PAGE_SIZE - 1))));
    }

    pub fn read(self: *Memory, address: u64, size: u32) u64 {
        const offset = address & (PAGE_SIZE - 1);
        if (offset + size <= PAGE_SIZE) {
            const p = if (self.host_pointer(address, false)) |found| found else return 0;
            switch (size) {
                1 => return p[0],
                2 => return std.mem.readInt(u16, p[0..2], .little),
                4 => return std.mem.readInt(u32, p[0..4], .little),
                8 => return std.mem.readInt(u64, p[0..8], .little),
                else => {},
            }
            var value: u64 = 0;
            for (0..size) |i| {
                value = value | (@as(u64, p[i]) << @as(u6, @intCast(i * 8)));
            }
            return value;
        }
        var value: u64 = 0;
        for (0..size) |i| {
            const p = if (self.host_pointer(address + i, false)) |found| found else return 0;
            value = value | (@as(u64, p[0]) << @as(u6, @intCast(i * 8)));
        }
        return value;
    }

    pub fn write(self: *Memory, address: u64, size: u32, value: u64) void {
        const offset = address & (PAGE_SIZE - 1);
        if (offset + size <= PAGE_SIZE) {
            const p = if (self.host_pointer(address, true)) |found| found else return;
            switch (size) {
                1 => p[0] = @truncate(value),
                2 => std.mem.writeInt(u16, p[0..2], @truncate(value), .little),
                4 => std.mem.writeInt(u32, p[0..4], @truncate(value), .little),
                8 => std.mem.writeInt(u64, p[0..8], value, .little),
                else => {
                    for (0..size) |i| {
                        p[i] = @truncate(value >> @as(u6, @intCast(i * 8)));
                    }
                },
            }
            return;
        }
        for (0..size) |i| {
            const p = if (self.host_pointer(address + i, true)) |found| found else return;
            p[0] = @truncate(value >> @as(u6, @intCast(i * 8)));
        }
    }

    pub fn cas(self: *Memory, address: u64, size: u32, expected: u64, new: u64) u64 {
        if ((address & (size - 1)) != 0 or size > 8) {
            const old = self.read(address, size);
            if (old == expected) {
                self.write(address, size, new);
            }
            return old;
        }
        const p = if (self.host_pointer(address, true)) |found| found else return 0;
        switch (size) {
            1 => {
                const found: *u8 = @ptrCast(p);
                if (@cmpxchgStrong(u8, found, @truncate(expected), @truncate(new), .seq_cst, .seq_cst)) |old| {
                    return old;
                }
                return @as(u8, @truncate(expected));
            },
            2 => {
                const found: *u16 = @ptrCast(@alignCast(p));
                if (@cmpxchgStrong(u16, found, @truncate(expected), @truncate(new), .seq_cst, .seq_cst)) |old| {
                    return old;
                }
                return @as(u16, @truncate(expected));
            },
            4 => {
                const found: *u32 = @ptrCast(@alignCast(p));
                if (@cmpxchgStrong(u32, found, @truncate(expected), @truncate(new), .seq_cst, .seq_cst)) |old| {
                    return old;
                }
                return @as(u32, @truncate(expected));
            },
            else => {
                const found: *u64 = @ptrCast(@alignCast(p));
                if (@cmpxchgStrong(u64, found, expected, new, .seq_cst, .seq_cst)) |old| {
                    return old;
                }
                return expected;
            },
        }
    }

    pub fn cas_pair(self: *Memory, address: u64, expected: *const [2]u64, new: *const [2]u64, old: *[2]u64) void {
        if ((address & 15) != 0 or (address & (PAGE_SIZE - 1)) + 16 > PAGE_SIZE) {
            old[0] = self.read(address, 8);
            old[1] = self.read(address + 8, 8);
            if (old[0] == expected[0] and old[1] == expected[1]) {
                self.write(address, 8, new[0]);
                self.write(address + 8, 8, new[1]);
            }
            return;
        }
        const p = if (self.host_pointer(address, true)) |found| found else return;
        var low: u64 = expected[0];
        var high: u64 = expected[1];
        asm volatile (
            \\xchgq %%rsi, %%rbx
            \\lock cmpxchg16b (%[pointer])
            \\xchgq %%rsi, %%rbx
            : [low] "+{rax}" (low),
              [high] "+{rdx}" (high),
            : [pointer] "r" (p),
              [new_high] "{rcx}" (new[1]),
              [new_low] "{rsi}" (new[0]),
            : .{ .memory = true, .cc = true });
        old[0] = low;
        old[1] = high;
    }

    pub fn read128(self: *Memory, address: u64) u128 {
        const low = self.read(address, 8);
        const high = self.read(address + 8, 8);
        return @as(u128, low) | (@as(u128, high) << 64);
    }

    pub fn write128(self: *Memory, address: u64, value: u128) void {
        self.write(address, 8, @truncate(value));
        self.write(address + 8, 8, @truncate(value >> 64));
    }

    pub fn read_bytes(self: *Memory, address: u64, out: []u8) bool {
        var done: usize = 0;
        for (0..out.len / PAGE_SIZE + 2) |_| {
            if (done >= out.len) {
                break;
            }
            const current = address + done;
            const room: usize = @intCast(PAGE_SIZE - (current & (PAGE_SIZE - 1)));
            const part = @min(room, out.len - done);
            const p = if (self.host_pointer(current, false)) |found| found else return false;
            @memcpy(out[done .. done + part], p[0..part]);
            done = done + part;
        }
        return true;
    }

    pub fn write_bytes(self: *Memory, address: u64, data: []const u8) bool {
        var done: usize = 0;
        for (0..data.len / PAGE_SIZE + 2) |_| {
            if (done >= data.len) {
                break;
            }
            const current = address + done;
            const room: usize = @intCast(PAGE_SIZE - (current & (PAGE_SIZE - 1)));
            const part = @min(room, data.len - done);
            const p = if (self.host_pointer(current, true)) |found| found else return false;
            @memcpy(p[0..part], data[done .. done + part]);
            done = done + part;
        }
        return true;
    }

    pub fn watch_range(self: *Memory, address: u64, size: u64) void {
        map_generation = map_generation + 1;
        var page = address & ~(PAGE_SIZE - 1);
        for (0..size / PAGE_SIZE + 2) |_| {
            if (page >= address + size) {
                break;
            }
            if (self.entry_for(page, false)) |e| {
                if (e.state != STATE_FREE) {
                    e.watch = true;
                }
            }
            page = page + PAGE_SIZE;
        }
        const first = address & ~(PAGE_SIZE - 1);
        self.apply(first, ((address + size + PAGE_SIZE - 1) & ~(PAGE_SIZE - 1)) - first, false);
    }

    pub fn write_force(self: *Memory, address: u64, data: []const u8) bool {
        for (0..data.len) |i| {
            const e = if (self.entry_for(address + i, false)) |found| found else return false;
            if (e.state == STATE_FREE) {
                return false;
            }
            if (e.watch) {
                e.watch = false;
                self.apply((address + i) & ~(PAGE_SIZE - 1), PAGE_SIZE, false);
                if (watch_hook) |hook| {
                    hook((address + i) & ~(PAGE_SIZE - 1));
                }
            }
            const p: [*]u8 = @ptrFromInt(e.host + @as(usize, @intCast((address + i) & (PAGE_SIZE - 1))));
            p[0] = data[i];
        }
        return true;
    }
};
