// Port of video_core/buffer_cache/word_manager.h and memory_tracker_base.h: per-page CPU/GPU/cached/untracked/preflushable
// bits of the guest memory covered by buffers, with the device tracker notified when pages start or stop being watched.
const std = @import("std");

pub const DEVICE_PAGE_BITS: u6 = 12;
pub const BYTES_PER_PAGE: u64 = 1 << DEVICE_PAGE_BITS;
pub const PAGES_PER_WORD: u64 = 64;
pub const BYTES_PER_WORD: u64 = PAGES_PER_WORD * BYTES_PER_PAGE;

pub const Type = enum(u8) { cpu = 0, gpu = 1, cached_cpu = 2, untracked = 3, preflushable = 4 };
const TYPE_COUNT: usize = 5;

// MemoryTrackerBase constants.
const MAX_CPU_PAGE_BITS: u6 = 34;
const HIGHER_PAGE_BITS: u6 = 22;
const HIGHER_PAGE_SIZE: u64 = 1 << HIGHER_PAGE_BITS;
const HIGHER_PAGE_MASK: u64 = HIGHER_PAGE_SIZE - 1;
const NUM_HIGH_PAGES: usize = 1 << (MAX_CPU_PAGE_BITS - HIGHER_PAGE_BITS);
const NUM_WORDS: usize = HIGHER_PAGE_SIZE / BYTES_PER_WORD;

// DeviceTracker: UpdatePagesCachedCount (delta +1 starts watching a range, -1 releases it).
pub const DeviceTracker = struct {
    ctx: usize = 0,
    update_pages_cached: *const fn (ctx: usize, address: u64, size: u64, delta: i32) void,
};

const RangeList = struct {
    items: [2 * NUM_WORDS * 64 + 8][2]u64 = undefined,
    len: usize = 0,

    fn add(self: *RangeList, address: u64, size: u64) void {
        self.items[self.len] = .{ address, size };
        self.len += 1;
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
        // size_bytes is a whole number of words, so there are no trailing bits to clean up.
        return self;
    }

    fn span(self: *Manager, kind: Type) []u64 {
        return self.heap[NUM_WORDS * @intFromEnum(kind) ..][0..NUM_WORDS];
    }

    fn const_span(self: *const Manager, kind: Type) []const u64 {
        return self.heap[NUM_WORDS * @intFromEnum(kind) ..][0..NUM_WORDS];
    }

    // IterateWords: calls func(word_index, mask) for every word touched by [offset, offset + size); stops when func returns true.
    fn iterate_words(offset: u64, size: u64, ctx: anytype, comptime func: anytype) void {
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
        end_word += (end_page + PAGES_PER_WORD - 1) / PAGES_PER_WORD;
        end_word = @min(end_word, NUM_WORDS);
        end_page += diff * PAGES_PER_WORD;
        var word_index = start_word;
        while (word_index < end_word) : (word_index += 1) {
            const mask = extract_bits(~@as(u64, 0), start_page, end_page);
            start_page = 0;
            end_page = end_page -% PAGES_PER_WORD;
            if (func(ctx, word_index, mask)) {
                return;
            }
        }
    }

    fn iterate_pages(mask_in: u64, ctx: anytype, comptime func: anytype) void {
        var mask = mask_in;
        var offset: u64 = 0;
        while (mask != 0) {
            const empty_bits: u64 = @ctz(mask);
            offset += empty_bits;
            mask = mask >> @intCast(empty_bits);
            const continuous_bits: u64 = @ctz(~mask);
            func(ctx, offset, continuous_bits);
            mask = if (continuous_bits < PAGES_PER_WORD) mask >> @intCast(continuous_bits) else 0;
            offset += continuous_bits;
        }
    }

    const CollectContext = struct { out: *RangeList, address: u64 };

    fn collect_page_range(ctx: CollectContext, offset: u64, size: u64) void {
        ctx.out.add(ctx.address + offset * BYTES_PER_PAGE, size * BYTES_PER_PAGE);
    }

    // CollectChangedRanges
    fn collect_changed_ranges(self: *const Manager, add_to_tracker: bool, word_index: u64, current_bits: u64, new_bits: u64, out: *RangeList) void {
        const changed_bits = (if (add_to_tracker) current_bits else ~current_bits) & new_bits;
        iterate_pages(changed_bits, CollectContext{ .out = out, .address = self.cpu_addr + word_index * BYTES_PER_WORD }, collect_page_range);
    }

    fn less_than(_: void, a: [2]u64, b: [2]u64) bool {
        return a[0] < b[0];
    }

    // ApplyCollectedRanges: sort, coalesce contiguous ranges and notify the tracker.
    fn apply_collected_ranges(self: *const Manager, ranges: *RangeList, delta: i32) void {
        if (ranges.len == 0) {
            return;
        }
        std.mem.sort([2]u64, ranges.items[0..ranges.len], {}, less_than);
        var current_address = ranges.items[0][0];
        var current_size = ranges.items[0][1];
        for (1..ranges.len) |i| {
            if (current_address + current_size == ranges.items[i][0]) {
                current_size += ranges.items[i][1];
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

    fn change_word(ctx: ChangeContext, index: u64, mask: u64) bool {
        const self = ctx.self;
        const state_words = self.span(ctx.kind);
        const untracked_words = self.span(.untracked);
        const cached_words = self.span(.cached_cpu);
        const tracked_kind = ctx.kind == .cpu or ctx.kind == .cached_cpu;
        if (tracked_kind) {
            self.collect_changed_ranges(!ctx.enable or ctx.keep_tracking, index, untracked_words[index], mask, ctx.ranges);
        }
        if (ctx.enable) {
            state_words[index] |= mask;
            if (tracked_kind) {
                untracked_words[index] = (untracked_words[index] & ~mask) | (if (ctx.keep_tracking) @as(u64, 0) else mask);
            }
            if (ctx.kind == .cpu) {
                cached_words[index] &= ~mask;
            }
        } else {
            if (ctx.kind == .cpu) {
                cached_words[index] &= ~(state_words[index] & mask);
            }
            state_words[index] &= ~mask;
            if (tracked_kind) {
                untracked_words[index] &= ~mask;
            }
        }
        return false;
    }

    // ChangeRegionState
    pub fn change_region_state(self: *Manager, kind: Type, enable: bool, dirty_addr: u64, size: u64, keep_tracking: bool) void {
        var ranges: RangeList = .{};
        iterate_words(dirty_addr - self.cpu_addr, size, ChangeContext{ .self = self, .kind = kind, .enable = enable, .keep_tracking = keep_tracking, .ranges = &ranges }, change_word);
        if (ranges.len != 0) {
            self.apply_collected_ranges(&ranges, if (!enable or keep_tracking) 1 else -1);
        }
    }

    // ForEachModifiedRange: calls func(user, address, size) for every run of modified pages and optionally clears them.
    pub fn for_each_modified_range(self: *Manager, kind: Type, clear: bool, query_cpu_range: u64, size: u64, user: anytype, comptime func: anytype) void {
        const Context = struct {
            const Ctx = @This();
            self: *Manager,
            kind: Type,
            clear: bool,
            user: @TypeOf(user),
            ranges: *RangeList,
            pending: bool = false,
            pending_offset: u64 = 0,
            pending_pointer: u64 = 0,

            const Run = struct { owner: *Ctx, base_offset: u64 };

            fn run(r: Run, pages_offset: u64, pages_size: u64) void {
                const c = r.owner;
                if (!c.pending) {
                    c.pending_offset = r.base_offset + pages_offset;
                    c.pending_pointer = r.base_offset + pages_offset + pages_size;
                    c.pending = true;
                } else if (c.pending_pointer == r.base_offset + pages_offset) {
                    c.pending_pointer += pages_size;
                } else {
                    func(c.user, c.self.cpu_addr + c.pending_offset * BYTES_PER_PAGE, (c.pending_pointer - c.pending_offset) * BYTES_PER_PAGE);
                    c.pending_offset = r.base_offset + pages_offset;
                    c.pending_pointer = r.base_offset + pages_offset + pages_size;
                }
            }

            fn word(c: *@This(), index: u64, mask_in: u64) bool {
                var mask = mask_in;
                const s = c.self;
                const state_words = s.span(c.kind);
                const untracked_words = s.span(.untracked);
                const cached_words = s.span(.cached_cpu);
                if (c.kind == .gpu) {
                    mask &= ~untracked_words[index];
                }
                const word_bits = state_words[index] & mask;
                if (c.clear) {
                    if (c.kind == .cpu or c.kind == .cached_cpu) {
                        s.collect_changed_ranges(true, index, untracked_words[index], mask, c.ranges);
                    }
                    state_words[index] &= ~mask;
                    if (c.kind == .cpu or c.kind == .cached_cpu) {
                        untracked_words[index] &= ~mask;
                    }
                    if (c.kind == .cpu) {
                        cached_words[index] &= ~word_bits;
                    }
                }
                iterate_pages(word_bits, Run{ .owner = c, .base_offset = index * PAGES_PER_WORD }, run);
                return false;
            }
        };
        var ranges: RangeList = .{};
        var context: Context = .{ .self = self, .kind = kind, .clear = clear, .user = user, .ranges = &ranges };
        iterate_words(query_cpu_range - self.cpu_addr, size, &context, Context.word);
        if (context.pending) {
            func(user, self.cpu_addr + context.pending_offset * BYTES_PER_PAGE, (context.pending_pointer - context.pending_offset) * BYTES_PER_PAGE);
        }
        if (ranges.len != 0) {
            self.apply_collected_ranges(&ranges, 1);
        }
    }

    const QueryContext = struct { self: *const Manager, kind: Type, result: bool = false };

    fn query_word(ctx: *QueryContext, index: u64, mask_in: u64) bool {
        var mask = mask_in;
        if (ctx.kind == .gpu) {
            mask &= ~ctx.self.const_span(.untracked)[index];
        }
        if ((ctx.self.const_span(ctx.kind)[index] & mask) != 0) {
            ctx.result = true;
            return true;
        }
        return false;
    }

    // IsRegionModified
    pub fn is_region_modified(self: *const Manager, kind: Type, offset: u64, size: u64) bool {
        var context: QueryContext = .{ .self = self, .kind = kind };
        iterate_words(offset, size, &context, query_word);
        return context.result;
    }

    const RegionContext = struct { self: *const Manager, kind: Type, begin: u64 = std.math.maxInt(u64), end: u64 = 0 };

    fn region_word(ctx: *RegionContext, index: u64, mask_in: u64) bool {
        var mask = mask_in;
        if (ctx.kind == .gpu) {
            mask &= ~ctx.self.const_span(.untracked)[index];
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

    // ModifiedRegion: begin/end pair (in bytes from the manager base) of the modified pages.
    pub fn modified_region(self: *const Manager, kind: Type, offset: u64, size: u64) [2]u64 {
        var context: RegionContext = .{ .self = self, .kind = kind };
        iterate_words(offset, size, &context, region_word);
        if (context.begin < context.end) {
            return .{ context.begin * BYTES_PER_PAGE, context.end * BYTES_PER_PAGE };
        }
        return .{ 0, 0 };
    }

    // FlushCachedWrites
    pub fn flush_cached_writes(self: *Manager) void {
        const cached_words = self.span(.cached_cpu);
        const untracked_words = self.span(.untracked);
        const cpu_words = self.span(.cpu);
        var ranges: RangeList = .{};
        for (0..NUM_WORDS) |word_index| {
            const cached_bits = cached_words[word_index];
            self.collect_changed_ranges(false, word_index, untracked_words[word_index], cached_bits, &ranges);
            untracked_words[word_index] |= cached_bits;
            cpu_words[word_index] |= cached_bits;
            cached_words[word_index] = 0;
        }
        if (ranges.len != 0) {
            self.apply_collected_ranges(&ranges, -1);
        }
    }
};

// MemoryTrackerBase
pub const MemoryTracker = struct {
    top_tier: [NUM_HIGH_PAGES]?*Manager = @splat(null),
    cached_pages: std.AutoHashMap(u32, void),
    device_tracker: *const DeviceTracker,

    pub fn init(device_tracker: *const DeviceTracker) MemoryTracker {
        return .{ .cached_pages = std.AutoHashMap(u32, void).init(std.heap.page_allocator), .device_tracker = device_tracker };
    }

    fn create_region(self: *MemoryTracker, page_index: usize) *Manager {
        const manager = std.heap.page_allocator.create(Manager) catch @panic("memory tracker allocation error");
        manager.* = Manager.init(@as(u64, page_index) << HIGHER_PAGE_BITS, self.device_tracker);
        self.top_tier[page_index] = manager;
        return manager;
    }

    // IteratePages: func(user, manager, offset, size) returns true to stop. Regions are created on demand when requested.
    fn iterate_pages(self: *MemoryTracker, comptime create_region_on_fail: bool, cpu_address: u64, size: u64, user: anytype, comptime func: anytype) bool {
        var remaining_size = size;
        var page_index: usize = @intCast(cpu_address >> HIGHER_PAGE_BITS);
        var page_offset = cpu_address & HIGHER_PAGE_MASK;
        while (remaining_size > 0) {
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
            page_index += 1;
            page_offset = 0;
            remaining_size -= copy_amount;
        }
        return false;
    }

    fn iterate_pairs(self: *MemoryTracker, comptime create_region_on_fail: bool, cpu_address: u64, size: u64, kind: Type) [2]u64 {
        var remaining_size = size;
        var page_index: usize = @intCast(cpu_address >> HIGHER_PAGE_BITS);
        var page_offset = cpu_address & HIGHER_PAGE_MASK;
        var begin: u64 = std.math.maxInt(u64);
        var end: u64 = 0;
        while (remaining_size > 0) {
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
            page_index += 1;
            page_offset = 0;
            remaining_size -= copy_amount;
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

    fn query(kind: QueryKind, manager: *Manager, offset: u64, size: u64) bool {
        return manager.is_region_modified(kind.kind, offset, size);
    }

    pub fn is_region_cpu_modified(self: *MemoryTracker, address: u64, size: u64) bool {
        return self.iterate_pages(true, address, size, QueryKind{ .kind = .cpu }, query);
    }

    pub fn is_region_gpu_modified(self: *MemoryTracker, address: u64, size: u64) bool {
        return self.iterate_pages(false, address, size, QueryKind{ .kind = .gpu }, query);
    }

    pub fn is_region_preflushable(self: *MemoryTracker, address: u64, size: u64) bool {
        return self.iterate_pages(false, address, size, QueryKind{ .kind = .preflushable }, query);
    }

    const ChangeKind = struct { kind: Type, enable: bool, keep_tracking: bool = false };

    fn change(kind: ChangeKind, manager: *Manager, offset: u64, size: u64) bool {
        manager.change_region_state(kind.kind, kind.enable, manager.cpu_addr + offset, size, kind.keep_tracking);
        return false;
    }

    pub fn mark_region_as_cpu_modified(self: *MemoryTracker, address: u64, size: u64, keep_tracking: bool) void {
        _ = self.iterate_pages(true, address, size, ChangeKind{ .kind = .cpu, .enable = true, .keep_tracking = keep_tracking }, change);
    }

    pub fn unmark_region_as_cpu_modified(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(true, address, size, ChangeKind{ .kind = .cpu, .enable = false }, change);
    }

    pub fn mark_region_as_gpu_modified(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(true, address, size, ChangeKind{ .kind = .gpu, .enable = true }, change);
    }

    pub fn mark_region_as_preflushable(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(true, address, size, ChangeKind{ .kind = .preflushable, .enable = true }, change);
    }

    pub fn unmark_region_as_gpu_modified(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(true, address, size, ChangeKind{ .kind = .gpu, .enable = false }, change);
    }

    pub fn unmark_region_as_preflushable(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(true, address, size, ChangeKind{ .kind = .preflushable, .enable = false }, change);
    }

    const CachedWrite = struct { self: *MemoryTracker };

    fn cached_write(user: CachedWrite, manager: *Manager, offset: u64, size: u64) bool {
        const cpu_address = manager.cpu_addr + offset;
        manager.change_region_state(.cached_cpu, true, cpu_address, size, false);
        user.self.cached_pages.put(@intCast(cpu_address >> HIGHER_PAGE_BITS), {}) catch @panic("memory tracker allocation error");
        return false;
    }

    pub fn cached_cpu_write(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(true, address, size, CachedWrite{ .self = self }, cached_write);
    }

    fn flush_manager(_: void, manager: *Manager, _: u64, _: u64) bool {
        manager.flush_cached_writes();
        return false;
    }

    pub fn flush_cached_writes_range(self: *MemoryTracker, address: u64, size: u64) void {
        _ = self.iterate_pages(false, address, size, {}, flush_manager);
    }

    pub fn flush_cached_writes(self: *MemoryTracker) void {
        var iterator = self.cached_pages.keyIterator();
        while (iterator.next()) |id| {
            if (self.top_tier[id.*]) |manager| {
                manager.flush_cached_writes();
            }
        }
        self.cached_pages.clearRetainingCapacity();
    }

    fn UploadUser(comptime User: type, comptime func: anytype) type {
        return struct {
            user: User,
            kind: Type,
            clear: bool,

            fn call(self: @This(), manager: *Manager, offset: u64, size: u64) bool {
                manager.for_each_modified_range(self.kind, self.clear, manager.cpu_addr + offset, size, self.user, func);
                return false;
            }
        };
    }

    // ForEachUploadRange: every CPU modified range, which is unmarked.
    pub fn for_each_upload_range(self: *MemoryTracker, address: u64, size: u64, user: anytype, comptime func: anytype) void {
        const Wrapper = UploadUser(@TypeOf(user), func);
        _ = self.iterate_pages(true, address, size, Wrapper{ .user = user, .kind = .cpu, .clear = true }, Wrapper.call);
    }

    // ForEachDownloadRange: every GPU modified range, optionally unmarked.
    pub fn for_each_download_range(self: *MemoryTracker, address: u64, size: u64, clear: bool, user: anytype, comptime func: anytype) void {
        const Wrapper = UploadUser(@TypeOf(user), func);
        _ = self.iterate_pages(false, address, size, Wrapper{ .user = user, .kind = .gpu, .clear = clear }, Wrapper.call);
    }

    pub fn for_each_download_range_and_clear(self: *MemoryTracker, address: u64, size: u64, user: anytype, comptime func: anytype) void {
        self.for_each_download_range(address, size, true, user, func);
    }
};

const TestState = struct {
    var calls: i32 = 0;
    fn update(_: usize, _: u64, _: u64, delta: i32) void {
        calls += delta;
    }
    fn collect(list: *std.ArrayList(u64), address: u64, size: u64) void {
        list.append(std.heap.page_allocator, address) catch unreachable;
        list.append(std.heap.page_allocator, size) catch unreachable;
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
    tracker.for_each_upload_range(0x10000, 0x4000, &list, TestState.collect);
    try std.testing.expectEqual(@as(usize, 2), list.items.len);
    try std.testing.expectEqual(@as(u64, 0x11000), list.items[0]);
    try std.testing.expectEqual(@as(u64, 0x2000), list.items[1]);
    try std.testing.expect(!tracker.is_region_cpu_modified(0x10000, 0x4000));
}
