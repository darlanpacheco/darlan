const std = @import("std");

const allocator = std.heap.page_allocator;

pub const RangeFn = *const fn (user: usize, lower: u64, upper: u64) void;
pub const CountFn = *const fn (user: usize, lower: u64, upper: u64, count: i32) void;

pub const RangeSet = struct {
    const Interval = struct { lower: u64, upper: u64 };
    items: std.ArrayList(Interval) = .empty,

    pub fn add(self: *RangeSet, base_address: u64, size: u64) void {
        var lower = base_address;
        var upper = base_address + size;
        if (upper <= lower) {
            return;
        }
        var i: usize = 0;
        for (self.items.items) |item| {
            if (item.upper >= lower) {
                break;
            }
            i = i + 1;
        }
        var j = i;
        for (self.items.items[i..]) |item| {
            if (item.lower > upper) {
                break;
            }
            lower = @min(lower, item.lower);
            upper = @max(upper, item.upper);
            j = j + 1;
        }
        if (self.items.replaceRange(allocator, i, j - i, &.{.{ .lower = lower, .upper = upper }})) |_| {} else |_| @panic("range set allocation error");
    }

    pub fn subtract(self: *RangeSet, base_address: u64, size: u64) void {
        const lower = base_address;
        const upper = base_address + size;
        if (upper <= lower) {
            return;
        }
        var result: std.ArrayList(Interval) = .empty;
        for (self.items.items) |item| {
            if (item.upper <= lower or item.lower >= upper) {
                if (result.append(allocator, item)) |_| {} else |_| @panic("range set allocation error");
                continue;
            }
            if (item.lower < lower) {
                if (result.append(allocator, .{ .lower = item.lower, .upper = lower })) |_| {} else |_| @panic("range set allocation error");
            }
            if (item.upper > upper) {
                if (result.append(allocator, .{ .lower = upper, .upper = item.upper })) |_| {} else |_| @panic("range set allocation error");
            }
        }
        self.items.deinit(allocator);
        self.items = result;
    }

    pub fn clear(self: *RangeSet) void {
        self.items.clearRetainingCapacity();
    }

    pub fn empty(self: *const RangeSet) bool {
        return self.items.items.len == 0;
    }

    pub fn for_each(self: *const RangeSet, user: usize, func: RangeFn) void {
        for (self.items.items) |item| {
            func(user, item.lower, item.upper);
        }
    }

    pub fn for_each_in_range(self: *const RangeSet, base_address: u64, size: u64, user: usize, func: RangeFn) void {
        const start_address = base_address;
        const end_address = start_address + size;
        for (self.items.items) |item| {
            if (item.upper <= start_address or item.lower >= end_address) {
                continue;
            }
            func(user, @max(item.lower, start_address), @min(item.upper, end_address));
        }
    }
};

pub const OverlapRangeSet = struct {
    const Piece = struct { lower: u64, upper: u64, count: i32 };
    items: std.ArrayList(Piece) = .empty,

    fn split_at(self: *OverlapRangeSet, point: u64) void {
        for (self.items.items, 0..) |piece, i| {
            if (piece.lower < point and point < piece.upper) {
                self.items.items[i].upper = point;
                if (self.items.insert(allocator, i + 1, .{ .lower = point, .upper = piece.upper, .count = piece.count })) |_| {} else |_| @panic("range set allocation error");
                return;
            }
        }
    }

    fn add_amount(self: *OverlapRangeSet, base_address: u64, size: u64, amount: i32) void {
        const lower = base_address;
        const upper = base_address + size;
        if (upper <= lower) {
            return;
        }
        self.split_at(lower);
        self.split_at(upper);
        var result: std.ArrayList(Piece) = .empty;
        var cursor = lower;
        var inserted = false;
        for (self.items.items) |piece| {
            if (piece.upper <= lower or piece.lower >= upper) {
                if (piece.lower >= upper and !inserted) {
                    if (cursor < upper) {
                        if (result.append(allocator, .{ .lower = cursor, .upper = upper, .count = amount })) |_| {} else |_| @panic("range set allocation error");
                    }
                    inserted = true;
                }
                if (result.append(allocator, piece)) |_| {} else |_| @panic("range set allocation error");
                continue;
            }
            if (piece.lower > cursor) {
                if (result.append(allocator, .{ .lower = cursor, .upper = piece.lower, .count = amount })) |_| {} else |_| @panic("range set allocation error");
            }
            const total = piece.count + amount;
            if (total != 0 or amount < 0) {
                if (result.append(allocator, .{ .lower = piece.lower, .upper = piece.upper, .count = total })) |_| {} else |_| @panic("range set allocation error");
            }
            cursor = piece.upper;
        }
        if (!inserted and cursor < upper) {
            if (result.append(allocator, .{ .lower = cursor, .upper = upper, .count = amount })) |_| {} else |_| @panic("range set allocation error");
        }
        self.items.deinit(allocator);
        self.items = result;
        std.mem.sort(Piece, self.items.items, {}, piece_less);
    }

    fn piece_less(_: void, a: Piece, b: Piece) bool {
        return a.lower < b.lower;
    }

    pub fn add(self: *OverlapRangeSet, base_address: u64, size: u64) void {
        self.add_amount(base_address, size, 1);
    }

    fn subtract_impl(self: *OverlapRangeSet, base_address: u64, size: u64, amount: i32, user: usize, on_delete: RangeFn) void {
        if (self.items.items.len == 0) {
            return;
        }
        const lower = base_address;
        const upper = base_address + size;
        self.add_amount(lower, size, -amount);
        var kept: std.ArrayList(Piece) = .empty;
        for (self.items.items) |piece| {
            if (piece.upper > lower and piece.lower < upper and piece.count <= 0) {
                if (piece.count == 0) {
                    on_delete(user, piece.lower, piece.upper);
                }
                continue;
            }
            if (kept.append(allocator, piece)) |_| {} else |_| @panic("range set allocation error");
        }
        self.items.deinit(allocator);
        self.items = kept;
    }

    fn no_delete(_: usize, _: u64, _: u64) void {}

    pub fn subtract(self: *OverlapRangeSet, base_address: u64, size: u64) void {
        self.subtract_impl(base_address, size, 1, 0, no_delete);
    }

    pub fn subtract_with(self: *OverlapRangeSet, base_address: u64, size: u64, user: usize, on_delete: RangeFn) void {
        self.subtract_impl(base_address, size, 1, user, on_delete);
    }

    pub fn delete_all(self: *OverlapRangeSet, base_address: u64, size: u64) void {
        self.subtract_impl(base_address, size, std.math.maxInt(i32), 0, no_delete);
    }

    pub fn clear(self: *OverlapRangeSet) void {
        self.items.clearRetainingCapacity();
    }

    pub fn empty(self: *const OverlapRangeSet) bool {
        return self.items.items.len == 0;
    }

    pub fn for_each(self: *const OverlapRangeSet, user: usize, func: CountFn) void {
        for (self.items.items) |piece| {
            func(user, piece.lower, piece.upper, piece.count);
        }
    }

    pub fn for_each_in_range(self: *const OverlapRangeSet, base_address: u64, size: u64, user: usize, func: CountFn) void {
        const start_address = base_address;
        const end_address = start_address + size;
        for (self.items.items) |piece| {
            if (piece.upper <= start_address or piece.lower >= end_address) {
                continue;
            }
            func(user, @max(piece.lower, start_address), @min(piece.upper, end_address), piece.count);
        }
    }
};

const Collect = struct {
    var begin: u64 = 0;
    var end: u64 = 0;
    var count: usize = 0;
    fn each(_: usize, b: u64, e: u64) void {
        begin = b;
        end = e;
        count = count + 1;
    }
    fn deleted(_: usize, _: u64, _: u64) void {
        count = count + 100;
    }
};

test "range set joins touching intervals and subtracts" {
    var set: RangeSet = .{};
    set.add(0x1000, 0x1000);
    set.add(0x2000, 0x1000);
    Collect.count = 0;
    set.for_each(0, Collect.each);
    try std.testing.expectEqual(@as(usize, 1), Collect.count);
    try std.testing.expectEqual(@as(u64, 0x1000), Collect.begin);
    try std.testing.expectEqual(@as(u64, 0x3000), Collect.end);
    set.subtract(0x1800, 0x400);
    Collect.count = 0;
    set.for_each(0, Collect.each);
    try std.testing.expectEqual(@as(usize, 2), Collect.count);
}

test "overlap range set counts and deletes" {
    var set: OverlapRangeSet = .{};
    set.add(0x1000, 0x2000);
    set.add(0x2000, 0x2000);
    Collect.count = 0;
    set.subtract_with(0x1000, 0x1000, 0, Collect.deleted);
    try std.testing.expectEqual(@as(usize, 100), Collect.count);
    try std.testing.expect(!set.empty());
    set.delete_all(0, 0x10000);
    try std.testing.expect(set.empty());
}
