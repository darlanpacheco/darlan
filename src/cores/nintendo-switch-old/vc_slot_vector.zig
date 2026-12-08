const std = @import("std");
const list = @import("vc_list.zig");

pub const INVALID_INDEX: u32 = 0xFFFFFFFF;

pub fn SlotVector(T: type) type {
    return struct {
        const Self = @This();

        values: []T = &.{},
        stored_bitset: list.List(u64) = .{},
        free_list: list.List(u32) = .{},

        fn capacity(self: *const Self) usize {
            return self.values.len;
        }

        pub fn get(self: *Self, id: u32) *T {
            return &self.values[id];
        }

        pub fn is_valid(self: *const Self, id: u32) bool {
            if (id == INVALID_INDEX or id / 64 >= self.stored_bitset.len) {
                return false;
            }
            return ((self.stored_bitset.items[id / 64] >> @intCast(id % 64)) & 1) != 0;
        }

        pub fn insert(self: *Self, value: T) u32 {
            if (self.free_list.len == 0) {
                self.reserve(if (self.capacity() != 0) self.capacity() * 2 else 1);
            }
            const index = self.free_list.items[self.free_list.len - 1];
            self.free_list.len = self.free_list.len - 1;
            self.values[index] = value;
            self.stored_bitset.items[index / 64] = self.stored_bitset.items[index / 64] | (@as(u64, 1) << @intCast(index % 64));
            return index;
        }

        pub fn erase(self: *Self, id: u32) void {
            self.free_list.push(id);
            self.stored_bitset.items[id / 64] = self.stored_bitset.items[id / 64] & ~(@as(u64, 1) << @intCast(id % 64));
        }

        pub fn size(self: *const Self) usize {
            return self.capacity() - self.free_list.len;
        }

        pub fn first(self: *const Self) u32 {
            return self.next_after_index(0);
        }

        pub fn next(self: *const Self, id: u32) u32 {
            return self.next_after_index(id + 1);
        }

        fn next_after_index(self: *const Self, start: u32) u32 {
            const limit: u32 = @intCast(self.stored_bitset.len * 64);
            var index = start;
            for (0..limit) |_| {
                if (index >= limit) {
                    break;
                }
                if (self.is_valid(index)) {
                    return index;
                }
                index = index + 1;
            }
            return INVALID_INDEX;
        }

        fn reserve(self: *Self, new_capacity: usize) void {
            const grown = if (std.heap.page_allocator.alloc(T, new_capacity)) |found| found else |_| @panic("slot vector allocation error");
            const old_capacity = self.capacity();
            if (old_capacity > 0) {
                @memcpy(grown[0..old_capacity], self.values);
                std.heap.page_allocator.free(self.values);
            }
            const words = (new_capacity + 63) / 64;
            for (self.stored_bitset.len..words) |_| {
                self.stored_bitset.push(0);
            }
            for (old_capacity..new_capacity) |i| {
                self.free_list.push(@intCast(i));
            }
            self.values = grown;
        }
    };
}
