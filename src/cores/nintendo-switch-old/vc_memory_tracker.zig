const std = @import("std");

pub const DEVICE_PAGE_BITS: u6 = 12;
pub const BYTES_PER_PAGE: u64 = 1 << DEVICE_PAGE_BITS;
pub const PAGES_PER_WORD: u64 = 64;
pub const BYTES_PER_WORD: u64 = PAGES_PER_WORD * BYTES_PER_PAGE;

pub const Type = enum(u8) { cpu = 0, gpu = 1, cached_cpu = 2, untracked = 3, preflushable = 4 };
const TYPE_COUNT: usize = 5;

const MAX_CPU_PAGE_BITS: u6 = 40;
const HIGHER_PAGE_BITS: u6 = 22;
const HIGHER_PAGE_SIZE: u64 = 1 << HIGHER_PAGE_BITS;
const HIGHER_PAGE_MASK: u64 = HIGHER_PAGE_SIZE - 1;
const NUM_HIGH_PAGES: usize = 1 << (MAX_CPU_PAGE_BITS - HIGHER_PAGE_BITS);
const NUM_WORDS: usize = HIGHER_PAGE_SIZE / BYTES_PER_WORD;

pub const RangeFn = *const fn (user: usize, address: u64, size: u64) void;
const WordFn = *const fn (ctx: usize, index: u64, mask: u64) bool;
const PageFn = *const fn (ctx: usize, offset: u64, size: u64) void;
const ManagerFn = *const fn (user: usize, manager: *Manager, offset: u64, size: u64) bool;

pub const DeviceTracker = struct {
    ctx: usize = 0,
    update_pages_cached: *const fn (ctx: usize, address: u64, size: u64, delta: i32) void,
};

const RangeList = struct {
    items: [2 * NUM_WORDS * 64 + 8][2]u64 = undefined,
    len: usize = 0,

    fn add(self: *RangeList, address: u64, size: u64) void {
        self.items[self.len] = .{ address, size };
        self.len = self.len + 1;
    }
};

fn extract_bits(word: u64, page_start: u64, page_end: u64) u64 {
    const number_bits: u64 = 64;
    const limit_page_end: u6 = @intCast(number_bits - @min(page_end, number_bits));
    const start: u6 = @intCast(page_start);
    var bits = (word >> start) << start;
    bits = (bits << limit_page_end) >> limit_page_end;
    return bits;
}

pub const Manager = struct {
    heap: [TYPE_COUNT * NUM_WORDS]u64 = @splat(0),
    cpu_addr: u64 = 0,
    tracker: *const DeviceTracker,

    pub fn init(cpu_addr: u64, tracker: *const DeviceTracker) Manager {
        var self: Manager = .{ .cpu_addr = cpu_addr, .tracker = tracker };
        @memset(self.span(.cpu), ~@as(u64, 0));
        @memset(self.span(.untracked), ~@as(u64, 0));
        return self;
    }

    fn span(self: *Manager, kind: Type) []u64 {
        return self.heap[NUM_WORDS * @intFromEnum(kind) ..][0..NUM_WORDS];
    }

    fn const_span(self: *const Manager, kind: Type) []const u64 {
        return self.heap[NUM_WORDS * @intFromEnum(kind) ..][0..NUM_WORDS];
    }

    fn iterate_words(offset: u64, size: u64, ctx: usize, func: WordFn) void {
        const start = offset;
        const end = offset +% size;
        if (start >= HIGHER_PAGE_SIZE or end <= start) {
            return;
        }
        const end_up = end + BYTES_PER_PAGE - 1;
        var start_word: u64 = start / BYTES_PER_WORD;
        var start_page: u64 = (start % BYTES_PER_WORD) / BYTES_PER_PAGE;
        var end_word: u64 = end_up / BYTES_PER_WORD;
        var end_page: u64 = (end_up % BYTES_PER_WORD) / BYTES_PER_PAGE;
        start_word = @min(start_word, NUM_WORDS);
        end_word = @min(end_word, NUM_WORDS);
        const diff = end_word - start_word;
        end_word = end_word + ((end_page + PAGES_PER_WORD - 1) / PAGES_PER_WORD);
        end_word = @min(end_word, NUM_WORDS);
        end_page = end_page + (diff * PAGES_PER_WORD);
        for (start_word..end_word) |word_index| {
            const mask = extract_bits(~@as(u64, 0), start_page, end_page);
            start_page = 0;
            end_page = end_page -% PAGES_PER_WORD;
            if (func(ctx, @intCast(word_index), mask)) {
                return;
            }
        }
    }

    fn iterate_pages(mask_in: u64, ctx: usize, func: PageFn) void {
        var mask = mask_in;
        var offset: u64 = 0;
        for (0..64) |_| {
            if (mask == 0) {
                break;
            }
            const empty_bits: u64 = @ctz(mask);
            offset = offset + empty_bits;
            mask = mask >> @intCast(empty_bits);
            const continuous_bits: u64 = @ctz(~mask);
            func(ctx, offset, continuous_bits);
            mask = if (continuous_bits < PAGES_PER_WORD) mask >> @intCast(continuous_bits) else 0;
            offset = offset + continuous_bits;
        }
    }

    const CollectContext = struct { out: *RangeList, address: u64 };

    fn collect_page_range(user: usize, offset: u64, size: u64) void {
        const ctx: *const CollectContext = @ptrFromInt(user);
        ctx.out.add(ctx.address + offset * BYTES_PER_PAGE, size * BYTES_PER_PAGE);
    }

    fn collect_changed_ranges(self: *const Manager, add_to_tracker: bool, word_index: u64, current_bits: u64, new_bits: u64, out: *RangeList) void {
        const changed_bits = (if (add_to_tracker) current_bits else ~current_bits) & new_bits;
        const context: CollectContext = .{ .out = out, .address = self.cpu_addr + word_index * BYTES_PER_WORD };
        iterate_pages(changed_bits, @intFromPtr(&context), collect_page_range);
    }

    fn less_than(_: void, a: [2]u64, b: [2]u64) bool {
        return a[0] < b[0];
    }

    fn apply_collected_ranges(self: *const Manager, ranges: *RangeList, delta: i32) void {
        if (ranges.len == 0) {
            return;
        }
        std.mem.sort([2]u64, ranges.items[0..ranges.len], {}, less_than);
        var current_address = ranges.items[0][0];
        var current_size = ranges.items[0][1];
        for (1..ranges.len) |i| {
            if (current_address + current_size == ranges.items[i][0]) {
                current_size = current_size + ranges.items[i][1];
            } else {
                self.tracker.update_pages_cached(self.tracker.ctx, current_address, current_size, delta);
                current_address = ranges.items[i][0];
                current_size = ranges.items[i][1];
            }
        }
        self.tracker.update_pages_cached(self.tracker.ctx, current_address, current_size, delta);
        ranges.len = 0;
    }

    const ChangeContext = struct { self: *Manager, kind: Type, enable: bool, keep_tracking: bool, ranges: *RangeList };

    fn change_word(user: usize, index: u64, mask: u64) bool {
        const ctx: *const ChangeContext = @ptrFromInt(user);
        const self = ctx.self;
        const state_words = self.span(ctx.kind);
        const untracked_words = self.span(.untracked);
        const cached_words = self.span(.cached_cpu);
        const tracked_kind = ctx.kind == .cpu or ctx.kind == .cached_cpu;
        if (tracked_kind) {
            self.collect_changed_ranges(!ctx.enable or ctx.keep_tracking, index, untracked_words[index], mask, ctx.ranges);
        }
        if (ctx.enable) {
            state_words[index] = state_words[index] | mask;
            if (tracked_kind) {
                untracked_words[index] = (untracked_words[index] & ~mask) | (if (ctx.keep_tracking) @as(u64, 0) else mask);
            }
            if (ctx.kind == .cpu) {
                cached_words[index] = cached_words[index] & (~mask);
            }
        } else {
            if (ctx.kind == .cpu) {
                cached_words[index] = cached_words[index] & (~(state_words[index] & mask));
            }
            state_words[index] = state_words[index] & (~mask);
            if (tracked_kind) {
                untracked_words[index] = untracked_words[index] & (~mask);
            }
        }
        return false;
    }

    pub fn change_region_state(self: *Manager, kind: Type, enable: bool, dirty_addr: u64, size: u64, keep_tracking: bool) void {
        var ranges: RangeList = .{};
        const context: ChangeContext = .{ .self = self, .kind = kind, .enable = enable, .keep_tracking = keep_tracking, .ranges = &ranges };
        iterate_words(dirty_addr - self.cpu_addr, size, @intFromPtr(&context), change_word);
        if (ranges.len != 0) {
            self.apply_collected_ranges(&ranges, if (!enable or keep_tracking) 1 else -1);
        }
    }

    const ModifiedContext = struct {
        self: *Manager,
        kind: Type,
        clear: bool,
        user: usize,
        func: RangeFn,
        ranges: *RangeList,
        pending: bool = false,
        pending_offset: u64 = 0,
        pending_pointer: u64 = 0,
    };

    const RunContext = struct { owner: *ModifiedContext, base_offset: u64 };

    fn run_pages(user: usize, pages_offset: u64, pages_size: u64) void {
        const r: *const RunContext = @ptrFromInt(user);
        const c = r.owner;
        if (!c.pending) {
            c.pending_offset = r.base_offset + pages_offset;
            c.pending_pointer = r.base_offset + pages_offset + pages_size;
            c.pending = true;
        } else if (c.pending_pointer == r.base_offset + pages_offset) {
            c.pending_pointer = c.pending_pointer + pages_size;
        } else {
            c.func(c.user, c.self.cpu_addr + c.pending_offset * BYTES_PER_PAGE, (c.pending_pointer - c.pending_offset) * BYTES_PER_PAGE);
            c.pending_offset = r.base_offset + pages_offset;
            c.pending_pointer = r.base_offset + pages_offset + pages_size;
        }
    }

    fn modified_word(user: usize, index: u64, mask_in: u64) bool {
        const c: *ModifiedContext = @ptrFromInt(user);
        var mask = mask_in;
        const s = c.self;
        const state_words = s.span(c.kind);
        const untracked_words = s.span(.untracked);
        const cached_words = s.span(.cached_cpu);
        if (c.kind == .gpu) {
            mask = mask & (~untracked_words[index]);
        }
        const word_bits = state_words[index] & mask;
        if (c.clear) {
            if (c.kind == .cpu or c.kind == .cached_cpu) {
                s.collect_changed_ranges(true, index, untracked_words[index], mask, c.ranges);
            }
            state_words[index] = state_words[index] & (~mask);
            if (c.kind == .cpu or c.kind == .cached_cpu) {
                untracked_words[index] = untracked_words[index] & (~mask);
            }
            if (c.kind == .cpu) {
                cached_words[index] = cached_words[index] & (~word_bits);
            }
        }
        const run: RunContext = .{ .owner = c, .base_offset = index * PAGES_PER_WORD };
        iterate_pages(word_bits, @intFromPtr(&run), run_pages);
        return false;
    }

    pub fn for_each_modified_range(self: *Manager, kind: Type, clear: bool, query_cpu_range: u64, size: u64, user: usize, func: RangeFn) void {
        var ranges: RangeList = .{};
        var context: ModifiedContext = .{ .self = self, .kind = kind, .clear = clear, .user = user, .func = func, .ranges = &ranges };
        iterate_words(query_cpu_range - self.cpu_addr, size, @intFromPtr(&context), modified_word);
        if (context.pending) {
            func(user, self.cpu_addr + context.pending_offset * BYTES_PER_PAGE, (context.pending_pointer - context.pending_offset) * BYTES_PER_PAGE);
        }
        if (ranges.len != 0) {
            self.apply_collected_ranges(&ranges, 1);
        }
    }

    const QueryContext = struct { self: *const Manager, kind: Type, result: bool = false };

    fn query_word(user: usize, index: u64, mask_in: u64) bool {
        const ctx: *QueryContext = @ptrFromInt(user);
        var mask = mask_in;
        if (ctx.kind == .gpu) {
            mask = mask & (~ctx.self.const_span(.untracked)[index]);
        }
        if ((ctx.self.const_span(ctx.kind)[index] & mask) != 0) {
            ctx.result = true;
            return true;
        }
        return false;
    }

    pub fn is_region_modified(self: *const Manager, kind: Type, offset: u64, size: u64) bool {
        var context: QueryContext = .{ .self = self, .kind = kind };
        iterate_words(offset, size, @intFromPtr(&context), query_word);
        return context.result;
    }

    const RegionContext = struct { self: *const Manager, kind: Type, begin: u64 = std.math.maxInt(u64), end: u64 = 0 };

    fn region_word(user: usize, index: u64, mask_in: u64) bool {
        const ctx: *RegionContext = @ptrFromInt(user);
        var mask = mask_in;
        if (ctx.kind == .gpu) {
            mask = mask & (~ctx.self.const_span(.untracked)[index]);
        }
        const word = ctx.self.const_span(ctx.kind)[index] & mask;
        if (word != 0) {
            const local_page_begin: u64 = @ctz(word);
            const local_page_end: u64 = PAGES_PER_WORD - @clz(word);
            const page_index = index * PAGES_PER_WORD;
            ctx.begin = @min(ctx.begin, page_index + local_page_begin);
            ctx.end = page_index + local_page_end;
        }
        return false;
    }

    pub fn modified_region(self: *const Manager, kind: Type, offset: u64, size: u64) [2]u64 {
        var context: RegionContext = .{ .self = self, .kind = kind };
        iterate_words(offset, size, @intFromPtr(&context), region_word);
        if (context.begin < context.end) {
            return .{ context.begin * BYTES_PER_PAGE, context.end * BYTES_PER_PAGE };
        }
        return .{ 0, 0 };
    }

    pub fn flush_cached_writes(self: *Manager) void {
        const cached_words = self.span(.cached_cpu);
        const untracked_words = self.span(.untracked);
        const cpu_words = self.span(.cpu);
        var ranges: RangeList = .{};
        for (0..NUM_WORDS) |word_index| {
            const cached_bits = cached_words[word_index];
            self.collect_changed_ranges(false, word_index, untracked_words[word_index], cached_bits, &ranges);
            untracked_words[word_index] = untracked_words[word_index] | cached_bits;
            cpu_words[word_index] = cpu_words[word_index] | cached_bits;
            cached_words[word_index] = 0;
        }
        if (ranges.len != 0) {
            self.apply_collected_ranges(&ranges, -1);
        }
    }
};

pub const MemoryTracker = struct {
    top_tier: [NUM_HIGH_PAGES]?*Manager = @splat(null),
    cached_pages: std.AutoHashMap(u32, void),
    device_tracker: *const DeviceTracker,

    pub fn init(device_tracker: *const DeviceTracker) MemoryTracker {
        return .{ .cached_pages = std.AutoHashMap(u32, void).init(std.heap.page_allocator), .device_tracker = device_tracker };
    }

    fn create_region(self: *MemoryTracker, page_index: usize) *Manager {
        const manager = if (std.heap.page_allocator.create(Manager)) |value| value else |_| @panic("memory tracker allocation error");
        manager.* = Manager.init(@as(u64, page_index) << HIGHER_PAGE_BITS, self.device_tracker);
        self.top_tier[page_index] = manager;
        return manager;
    }

    fn iterate_pages(self: *MemoryTracker, create_region_on_fail: bool, cpu_address: u64, size: u64, user: usize, func: ManagerFn) bool {
        var remaining_size = size;
        var page_index: usize = @intCast(cpu_address >> HIGHER_PAGE_BITS);
        var page_offset = cpu_address & HIGHER_PAGE_MASK;
        for (0..NUM_HIGH_PAGES) |_| {
            if (remaining_size == 0) {
                break;
            }
            const copy_amount = @min(HIGHER_PAGE_SIZE - page_offset, remaining_size);
            if (page_index >= NUM_HIGH_PAGES) {
                return false;
            }
            var manager = self.top_tier[page_index];
            if (manager == null and create_region_on_fail) {
                manager = self.create_region(page_index);
            }
            if (manager) |found| {
                if (func(user, found, page_offset, copy_amount)) {
                    return true;
                }
            }
            page_index = page_index + 1;
            page_offset = 0;
            remaining_size = remaining_size - copy_amount;
        }
        return false;
    }

    fn iterate_pairs(self: *MemoryTracker, create_region_on_fail: bool, cpu_address: u64, size: u64, kind: Type) [2]u64 {
        var remaining_size = size;
        var page_index: usize = @intCast(cpu_address >> HIGHER_PAGE_BITS);
        var page_offset = cpu_address & HIGHER_PAGE_MASK;
        var begin: u64 = std.math.maxInt(u64);
        var end: u64 = 0;
        for (0..NUM_HIGH_PAGES) |_| {
            if (remaining_size == 0) {
                break;
            }
            const copy_amount = @min(HIGHER_PAGE_SIZE - page_offset, remaining_size);
            if (page_index >= NUM_HIGH_PAGES) {
                break;
            }
            var manager = self.top_tier[page_index];
            if (manager == null and create_region_on_fail) {
                manager = self.create_region(page_index);
            }
            if (manager) |found| {
                const result = found.modified_region(kind, page_offset, copy_amount);
                if (result[0] != 0 or result[1] != 0) {
                    const base_address = @as(u64, page_index) << HIGHER_PAGE_BITS;
                    begin = @min(result[0] + base_address, begin);
                    end = @max(result[1] + base_address, end);
                }
            }
            page_index = page_index + 1;
            page_offset = 0;
            remaining_size = remaining_size - copy_amount;
        }
        return if (begin < end) .{ begin, end } else .{ 0, 0 };
    }

    pub fn modified_cpu_region(self: *MemoryTracker, address: u64, size: u64) [2]u64 {
        return self.iterate_pairs(true, address, size, .cpu);
    }

    pub fn modified_gpu_region(self: *MemoryTracker, address: u64, size: u64) [2]u64 {
        return self.iterate_pairs(false, address, size, .gpu);
    }

    const QueryKind = struct { kind: Type };

    fn query(user: usize, manager: *Manager, offset: u64, size: u64) bool {
        const kind: *const QueryKind = @ptrFromInt(user);
        return manager.is_region_modified(kind.kind, offset, size);
    }

    fn is_region_kind_modified(self: *MemoryTracker, create_region_on_fail: bool, address: u64, size: u64, kind: Type) bool {
        const value: QueryKind = .{ .kind = kind };
        return self.iterate_pages(create_region_on_fail, address, size, @intFromPtr(&value), query);
    }

    pub fn is_region_cpu_modified(self: *MemoryTracker, address: u64, size: u64) bool {
        return self.is_region_kind_modified(true, address, size, .cpu);
    }

    pub fn is_region_gpu_modified(self: *MemoryTracker, address: u64, size: u64) bool {
        return self.is_region_kind_modified(false, address, size, .gpu);
    }

    pub fn is_region_preflushable(self: *MemoryTracker, address: u64, size: u64) bool {
        return self.is_region_kind_modified(false, address, size, .preflushable);
    }

    const ChangeKind = struct { kind: Type, enable: bool, keep_tracking: bool };

    fn change(user: usize, manager: *Manager, offset: u64, size: u64) bool {
        const kind: *const ChangeKind = @ptrFromInt(user);
        manager.change_region_state(kind.kind, kind.enable, manager.cpu_addr + offset, size, kind.keep_tracking);
        return false;
    }

    fn change_region(self: *MemoryTracker, address: u64, size: u64, kind: Type, enable: bool, keep_tracking: bool) void {
        const value: ChangeKind = .{ .kind = kind, .enable = enable, .keep_tracking = keep_tracking };
        _ = self.iterate_pages(true, address, size, @intFromPtr(&value), change);
    }

    pub fn mark_region_as_cpu_modified(self: *MemoryTracker, address: u64, size: u64, keep_tracking: bool) void {
        self.change_region(address, size, .cpu, true, keep_tracking);
    }

    pub fn unmark_region_as_cpu_modified(self: *MemoryTracker, address: u64, size: u64) void {
        self.change_region(address, size, .cpu, false, false);
    }

    pub fn mark_region_as_gpu_modified(self: *MemoryTracker, address: u64, size: u64) void {
        self.change_region(address, size, .gpu, true, false);
    }

    pub fn mark_region_as_preflushable(self: *MemoryTracker, address: u64, size: u64) void {
        self.change_region(address, size, .preflushable, true, false);
    }

    pub fn unmark_region_as_gpu_modified(self: *MemoryTracker, address: u64, size: u64) void {
        self.change_region(address, size, .gpu, false, false);
    }

    pub fn unmark_region_as_preflushable(self: *MemoryTracker, address: u64, size: u64) void {
        self.change_region(address, size, .preflushable, false, false);
    }

    fn cached_write(user: usize, manager: *Manager, offset: u64, size: u64) bool {
        const tracker: *MemoryTracker = @ptrFromInt(user);
        const cpu_address = manager.cpu_addr + offset;
        manager.change_region_state(.cached_cpu, true, cpu_address, size, false);
        if (tracker.cached_pages.put(@intCast(cpu_address >> HIGHER_PAGE_BITS), {})) |_| {} else |_| @panic("memory tracker allocation error");
        return false;
    }

    pub fn cached_cpu_write(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(true, address, size, @intFromPtr(self), cached_write);
    }

    fn flush_manager(_: usize, manager: *Manager, _: u64, _: u64) bool {
        manager.flush_cached_writes();
        return false;
    }

    pub fn flush_cached_writes_range(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(false, address, size, 0, flush_manager);
    }

    pub fn flush_cached_writes(self: *MemoryTracker) void {
        var iterator = self.cached_pages.keyIterator();
        for (0..self.cached_pages.count()) |_| {
            if (iterator.next()) |id| {
                if (self.top_tier[id.*]) |manager| {
                    manager.flush_cached_writes();
                }
            }
        }
        self.cached_pages.clearRetainingCapacity();
    }

    const RangeCall = struct { user: usize, func: RangeFn, kind: Type, clear: bool };

    fn range_call(user: usize, manager: *Manager, offset: u64, size: u64) bool {
        const call: *const RangeCall = @ptrFromInt(user);
        manager.for_each_modified_range(call.kind, call.clear, manager.cpu_addr + offset, size, call.user, call.func);
        return false;
    }

    pub fn for_each_upload_range(self: *MemoryTracker, address: u64, size: u64, user: usize, func: RangeFn) void {
        const call: RangeCall = .{ .user = user, .func = func, .kind = .cpu, .clear = true };
        _ = self.iterate_pages(true, address, size, @intFromPtr(&call), range_call);
    }

    pub fn for_each_download_range(self: *MemoryTracker, address: u64, size: u64, clear: bool, user: usize, func: RangeFn) void {
        const call: RangeCall = .{ .user = user, .func = func, .kind = .gpu, .clear = clear };
        _ = self.iterate_pages(false, address, size, @intFromPtr(&call), range_call);
    }

    pub fn for_each_download_range_and_clear(self: *MemoryTracker, address: u64, size: u64, user: usize, func: RangeFn) void {
        self.for_each_download_range(address, size, true, user, func);
    }
};

const TestState = struct {
    var calls: i32 = 0;
    fn update(_: usize, _: u64, _: u64, delta: i32) void {
        calls = calls + delta;
    }
    fn collect(user: usize, address: u64, size: u64) void {
        const list: *std.ArrayList(u64) = @ptrFromInt(user);
        if (list.append(std.heap.page_allocator, address)) |_| {} else |_| @panic("memory tracker test allocation error");
        if (list.append(std.heap.page_allocator, size)) |_| {} else |_| @panic("memory tracker test allocation error");
    }
};

test "memory tracker marks and finds CPU modified ranges" {
    const device: DeviceTracker = .{ .update_pages_cached = TestState.update };
    var tracker = MemoryTracker.init(&device);
    tracker.unmark_region_as_cpu_modified(0x10000, 0x4000);
    try std.testing.expect(!tracker.is_region_cpu_modified(0x10000, 0x4000));
    tracker.mark_region_as_cpu_modified(0x11000, 0x2000, false);
    try std.testing.expect(tracker.is_region_cpu_modified(0x10000, 0x4000));
    var list: std.ArrayList(u64) = .empty;
    tracker.for_each_upload_range(0x10000, 0x4000, @intFromPtr(&list), TestState.collect);
    try std.testing.expectEqual(@as(usize, 2), list.items.len);
    try std.testing.expectEqual(@as(u64, 0x11000), list.items[0]);
    try std.testing.expectEqual(@as(u64, 0x2000), list.items[1]);
    try std.testing.expect(!tracker.is_region_cpu_modified(0x10000, 0x4000));
}
