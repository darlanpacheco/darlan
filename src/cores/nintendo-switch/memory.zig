const std = @import("std");

pub const PAGE_SIZE: u64 = 0x1000;
pub const PAGE_BITS: u6 = 12;

pub const PERM_READ: u8 = 1;
pub const PERM_WRITE: u8 = 2;
pub const PERM_EXEC: u8 = 4;

pub const STATE_FREE: u8 = 0;
pub const STATE_IO: u8 = 1;
pub const STATE_STATIC: u8 = 2;
pub const STATE_CODE: u8 = 3;
pub const STATE_CODE_DATA: u8 = 4;
pub const STATE_NORMAL: u8 = 5;
pub const STATE_SHARED: u8 = 6;
pub const STATE_ALIAS: u8 = 7;
pub const STATE_ALIAS_CODE: u8 = 8;
pub const STATE_ALIAS_CODE_DATA: u8 = 9;
pub const STATE_IPC: u8 = 0xA;
pub const STATE_STACK: u8 = 0xB;
pub const STATE_THREAD_LOCAL: u8 = 0xC;
pub const STATE_TRANSFERRED: u8 = 0xD;
pub const STATE_SHARED_TRANSFERRED: u8 = 0xE;
pub const STATE_SHARED_CODE: u8 = 0xF;
pub const STATE_IO_MEMORY: u8 = 0x10;
pub const STATE_KERNEL: u8 = 0x13;
pub const STATE_GENERATED_CODE: u8 = 0x14;
pub const STATE_CODE_OUT: u8 = 0x15;

const L1_BITS: u6 = 15;
const L2_BITS: u6 = 12;
const L2_SIZE: usize = 1 << L2_BITS;
const ADDRESS_LIMIT: u64 = @as(u64, 1) << 39;

pub const Entry = struct {
    host: usize = 0,
    perm: u8 = 0,
    state: u8 = 0,
    attr: u8 = 0,
    watch: bool = false,
};

pub const Region = struct {
    base: u64,
    size: u64,
    state: u8,
    attr: u8,
    perm: u8,
};

pub var code_generation: u64 = 0;
pub var map_generation: u64 = 0;
pub var watch_hook: ?*const fn (u64) void = null;

pub const Memory = struct {
    l1: [1 << L1_BITS]?*[L2_SIZE]Entry = @splat(null),
    allocator: std.mem.Allocator,
    fault_address: u64 = 0,
    fault_write: bool = false,
    faulted: bool = false,
    read_page: u64 = ~@as(u64, 0),
    read_host: usize = 0,
    write_page: u64 = ~@as(u64, 0),
    write_host: usize = 0,

    pub fn init(allocator: std.mem.Allocator) Memory {
        return .{ .allocator = allocator };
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

    pub fn map_new(self: *Memory, address: u64, size: u64, perm: u8, state: u8) bool {
        map_generation = map_generation + 1;
        if ((perm & PERM_EXEC) != 0) {
            code_generation = code_generation + 1;
        }
        self.read_page = ~@as(u64, 0);
        self.write_page = ~@as(u64, 0);
        if ((address & (PAGE_SIZE - 1)) != 0 or (size & (PAGE_SIZE - 1)) != 0 or size == 0) {
            return false;
        }
        const bytes = if (self.allocator.alloc(u8, @intCast(size))) |found| found else |_| return false;
        @memset(bytes, 0);
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            const e = if (self.entry_for(address + i * PAGE_SIZE, true)) |found| found else return false;
            e.* = .{ .host = @intFromPtr(bytes.ptr) + i * PAGE_SIZE, .perm = perm, .state = state, .attr = 0 };
        }
        return true;
    }

    pub fn map_alias(self: *Memory, address: u64, source: u64, size: u64, perm: u8, state: u8) bool {
        map_generation = map_generation + 1;
        if ((perm & PERM_EXEC) != 0) {
            code_generation = code_generation + 1;
        }
        self.read_page = ~@as(u64, 0);
        self.write_page = ~@as(u64, 0);
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            const from = if (self.entry_for(source + i * PAGE_SIZE, false)) |found| found else return false;
            const host = from.host;
            const e = if (self.entry_for(address + i * PAGE_SIZE, true)) |found| found else return false;
            e.* = .{ .host = host, .perm = perm, .state = state, .attr = 0 };
        }
        return true;
    }

    pub fn unmap(self: *Memory, address: u64, size: u64) void {
        map_generation = map_generation + 1;
        self.read_page = ~@as(u64, 0);
        self.write_page = ~@as(u64, 0);
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            if (self.entry_for(address + i * PAGE_SIZE, false)) |e| {
                if ((e.perm & PERM_EXEC) != 0) {
                    code_generation = code_generation + 1;
                }
                e.* = .{};
            }
        }
    }

    pub fn protect(self: *Memory, address: u64, size: u64, perm: u8) bool {
        map_generation = map_generation + 1;
        self.read_page = ~@as(u64, 0);
        self.write_page = ~@as(u64, 0);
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
        return true;
    }

    pub fn set_state(self: *Memory, address: u64, size: u64, state: u8) void {
        map_generation = map_generation + 1;
        self.read_page = ~@as(u64, 0);
        self.write_page = ~@as(u64, 0);
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            if (self.entry_for(address + i * PAGE_SIZE, false)) |e| {
                e.state = state;
            }
        }
    }

    pub fn set_attr(self: *Memory, address: u64, size: u64, mask: u8, value: u8) void {
        const count: usize = @intCast(size >> PAGE_BITS);
        for (0..count) |i| {
            if (self.entry_for(address + i * PAGE_SIZE, false)) |e| {
                e.attr = (e.attr & ~mask) | value;
            }
        }
    }

    fn key_at(self: *Memory, address: u64) [3]u8 {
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
        return .{ .base = start, .size = end - start, .state = key[0], .attr = key[2], .perm = key[1] };
    }

    fn host_pointer(self: *Memory, address: u64, writing: bool) ?[*]u8 {
        const page = address >> PAGE_BITS;
        if (writing) {
            if (page == self.write_page) {
                return @ptrFromInt(self.write_host + @as(usize, @intCast(address & (PAGE_SIZE - 1))));
            }
        } else if (page == self.read_page) {
            return @ptrFromInt(self.read_host + @as(usize, @intCast(address & (PAGE_SIZE - 1))));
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
                if (watch_hook) |hook| {
                    hook(page << PAGE_BITS);
                }
            }
            self.write_page = page;
            self.write_host = e.host;
        } else {
            self.read_page = page;
            self.read_host = e.host;
        }
        return @ptrFromInt(e.host + @as(usize, @intCast(address & (PAGE_SIZE - 1))));
    }

    pub fn translate(self: *Memory, address: u64, writing: bool) usize {
        const e = if (self.entry_for(address, false)) |found| found else return 0;
        const needed: u8 = if (writing) PERM_WRITE else PERM_READ;
        if (e.state == STATE_FREE or (e.perm & needed) == 0 or (writing and e.watch)) {
            return 0;
        }
        return e.host -% (address & ~(PAGE_SIZE - 1));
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
        self.write_page = ~@as(u64, 0);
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
    }

    pub fn write_force(self: *Memory, address: u64, data: []const u8) bool {
        for (0..data.len) |i| {
            const e = if (self.entry_for(address + i, false)) |found| found else return false;
            if (e.state == STATE_FREE) {
                return false;
            }
            if (e.watch) {
                e.watch = false;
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
