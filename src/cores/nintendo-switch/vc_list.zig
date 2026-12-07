const std = @import("std");

pub fn List(T: type) type {
    return struct {
        const Self = @This();

        items: []T = &.{},
        len: usize = 0,

        pub fn push(self: *Self, value: T) void {
            if (self.len == self.items.len) {
                const new_capacity = if (self.items.len == 0) 4 else self.items.len * 2;
                const grown = if (std.heap.page_allocator.alloc(T, new_capacity)) |found| found else |_| @panic("list allocation error");
                if (self.len > 0) {
                    @memcpy(grown[0..self.len], self.items[0..self.len]);
                }
                if (self.items.len > 0) {
                    std.heap.page_allocator.free(self.items);
                }
                self.items = grown;
            }
            self.items[self.len] = value;
            self.len = self.len + 1;
        }

        pub fn slice(self: *const Self) []T {
            return self.items[0..self.len];
        }

        pub fn clear(self: *Self) void {
            self.len = 0;
        }

        pub fn remove_at(self: *Self, index: usize) void {
            for (index..self.len - 1) |i| {
                self.items[i] = self.items[i + 1];
            }
            self.len = self.len - 1;
        }

        pub fn swap_remove(self: *Self, index: usize) void {
            self.items[index] = self.items[self.len - 1];
            self.len = self.len - 1;
        }

        pub fn deinit(self: *Self) void {
            if (self.items.len > 0) {
                std.heap.page_allocator.free(self.items);
            }
            self.items = &.{};
            self.len = 0;
        }
    };
}
