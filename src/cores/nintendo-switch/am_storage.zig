const std = @import("std");
const kernel = @import("kernel.zig");
const Event = @import("service_event.zig").Event;

pub const RESULT_NO_DATA_IN_CHANNEL: u32 = 128 | (2 << 9);
pub const RESULT_NO_MESSAGES: u32 = 128 | (3 << 9);
pub const RESULT_LIBRARY_APPLET_TERMINATED: u32 = 128 | (22 << 9);
pub const RESULT_APPLICATION_RECORD_NOT_FOUND: u32 = 128 | (37 << 9);
pub const RESULT_INVALID_OFFSET: u32 = 128 | (503 << 9);
pub const RESULT_INVALID_STORAGE_TYPE: u32 = 128 | (511 << 9);
pub const RESULT_FATAL_SECTION_COUNT_IMBALANCE: u32 = 128 | (512 << 9);
pub const RESULT_UNKNOWN: u32 = 0xFFFFFFFF;

pub const KIND_BUFFER: u32 = 0;
pub const KIND_TRANSFER_MEMORY: u32 = 1;
pub const KIND_HANDLE: u32 = 2;

pub const MAX_STORAGES: usize = 128;
pub const MAX_BROKERS: usize = 16;
pub const CHANNEL_CAPACITY: usize = 16;

pub const Storage = struct {
    used: bool = false,
    refs: u32 = 0,
    kind: u32 = KIND_BUFFER,
    data: []u8 = &.{},
    size: i64 = 0,
    writable: bool = true,
    address: u64 = 0,
    transfer_index: u32 = 0,
};

pub var storages: [MAX_STORAGES]Storage = @splat(.{});

fn free_slot() ?u32 {
    for (0..MAX_STORAGES) |i| {
        if (!storages[i].used) {
            return @intCast(i);
        }
    }
    return null;
}

pub fn create_buffer(size: usize) ?u32 {
    const slot = if (free_slot()) |found| found else return null;
    var data: []u8 = &.{};
    if (size != 0) {
        data = if (std.heap.page_allocator.alloc(u8, size)) |bytes| bytes else |_| return null;
        @memset(data, 0);
    }
    storages[slot] = .{ .used = true, .refs = 1, .kind = KIND_BUFFER, .data = data, .size = @intCast(size) };
    return slot;
}

pub fn create_from(bytes: []const u8) ?u32 {
    const slot = if (create_buffer(bytes.len)) |found| found else return null;
    for (0..bytes.len) |i| {
        storages[slot].data[i] = bytes[i];
    }
    return slot;
}

pub fn create_transfer_memory(kind: u32, address: u64, size: i64, writable: bool, transfer_index: u32) ?u32 {
    const slot = if (free_slot()) |found| found else return null;
    storages[slot] = .{ .used = true, .refs = 1, .kind = kind, .size = size, .writable = writable, .address = address, .transfer_index = transfer_index };
    return slot;
}

pub fn ref(slot: u32) void {
    if (slot < MAX_STORAGES and storages[slot].used) {
        storages[slot].refs = storages[slot].refs + 1;
    }
}

pub fn unref(slot: u32) void {
    if (slot >= MAX_STORAGES or !storages[slot].used) {
        return;
    }
    storages[slot].refs = storages[slot].refs - 1;
    if (storages[slot].refs == 0) {
        if (storages[slot].kind == KIND_BUFFER and storages[slot].data.len != 0) {
            std.heap.page_allocator.free(storages[slot].data);
        }
        storages[slot] = .{};
    }
}

fn validate_offset(offset: i64, size: usize, data_size: i64) u32 {
    if (offset < 0) {
        return RESULT_INVALID_OFFSET;
    }
    const begin: u64 = @intCast(offset);
    const end: u64 = begin +% size;
    if (begin > end or end > @as(u64, @intCast(data_size))) {
        return RESULT_INVALID_OFFSET;
    }
    return 0;
}

pub fn read(slot: u32, offset: i64, out: []u8) u32 {
    const storage = &storages[slot];
    const result = validate_offset(offset, out.len, storage.size);
    if (result != 0) {
        return result;
    }
    const begin: usize = @intCast(offset);
    if (storage.kind == KIND_BUFFER) {
        for (0..out.len) |i| {
            out[i] = storage.data[begin + i];
        }
    } else {
        _ = kernel.memory.read_bytes(storage.address + begin, out);
    }
    return 0;
}

pub fn write(slot: u32, offset: i64, bytes: []const u8) u32 {
    const storage = &storages[slot];
    if (storage.kind != KIND_BUFFER and !storage.writable) {
        return RESULT_UNKNOWN;
    }
    const result = validate_offset(offset, bytes.len, storage.size);
    if (result != 0) {
        return result;
    }
    const begin: usize = @intCast(offset);
    if (storage.kind == KIND_BUFFER) {
        for (0..bytes.len) |i| {
            storage.data[begin + i] = bytes[i];
        }
    } else {
        _ = kernel.memory.write_bytes(storage.address + begin, bytes);
    }
    return 0;
}

pub fn get_handle(slot: u32) u32 {
    const storage = &storages[slot];
    if (storage.kind != KIND_HANDLE) {
        return 0;
    }
    if (storage.transfer_index >= kernel.MAX_TRANSFER_MEMORIES or !kernel.transfer_memories[storage.transfer_index].used) {
        return 0;
    }
    return kernel.handle_add(.transfer_memory, storage.transfer_index);
}

pub const Channel = struct {
    items: [CHANNEL_CAPACITY]u32 = @splat(0),
    count: usize = 0,
    event: Event = .{},

    pub fn push(self: *Channel, slot: u32) void {
        if (self.count >= CHANNEL_CAPACITY) {
            return;
        }
        ref(slot);
        self.items[self.count] = slot;
        self.count = self.count + 1;
        self.event.signal();
    }

    pub fn unpop(self: *Channel, slot: u32) void {
        if (self.count >= CHANNEL_CAPACITY) {
            return;
        }
        ref(slot);
        var i: usize = self.count;
        for (0..self.count) |_| {
            self.items[i] = self.items[i - 1];
            i = i - 1;
        }
        self.items[0] = slot;
        self.count = self.count + 1;
        self.event.signal();
    }

    pub fn pop(self: *Channel, out: *u32) u32 {
        if (self.count == 0) {
            self.event.clear();
            return RESULT_NO_DATA_IN_CHANNEL;
        }
        out.* = self.items[0];
        for (1..self.count) |i| {
            self.items[i - 1] = self.items[i];
        }
        self.count = self.count - 1;
        if (self.count == 0) {
            self.event.clear();
        }
        return 0;
    }
};

pub const Broker = struct {
    used: bool = false,
    in_data: Channel = .{},
    interactive_in_data: Channel = .{},
    out_data: Channel = .{},
    interactive_out_data: Channel = .{},
};

pub var brokers: [MAX_BROKERS]Broker = @splat(.{});

pub fn broker_create() ?u32 {
    for (0..MAX_BROKERS) |i| {
        if (!brokers[i].used) {
            brokers[i] = .{ .used = true };
            return @intCast(i);
        }
    }
    return null;
}
