const std = @import("std");
const slot_vector = @import("vc_slot_vector.zig");
const lru = @import("vc_lru.zig");
const ring_module = @import("vc_delayed_ring.zig");
const base = @import("vc_buffer_base.zig");
const tracker_module = @import("vc_memory_tracker.zig");
const range_sets = @import("vc_range_sets.zig");

pub const BufferId = u32;
pub const INVALID_BUFFER: BufferId = slot_vector.INVALID_INDEX;
pub const NULL_BUFFER_ID: BufferId = 0;

pub const CACHING_PAGEBITS: u6 = 16;
pub const CACHING_PAGESIZE: u64 = @as(u64, 1) << CACHING_PAGEBITS;
pub const DEVICE_PAGESIZE: u64 = 4096;

const TARGET_THRESHOLD: i64 = 4 << 30;
const DEFAULT_EXPECTED_MEMORY: i64 = 512 << 20;
const DEFAULT_CRITICAL_MEMORY: i64 = 1 << 30;
const TICKS_TO_DESTROY: usize = 8;

pub const NUM_VERTEX_BUFFERS: u32 = 32;
pub const NUM_TRANSFORM_FEEDBACK_BUFFERS: u32 = 4;
pub const NUM_GRAPHICS_UNIFORM_BUFFERS: u32 = 18;
pub const NUM_COMPUTE_UNIFORM_BUFFERS: u32 = 8;
pub const NUM_STORAGE_BUFFERS: u32 = 16;
pub const NUM_TEXTURE_BUFFERS: u32 = 32;
pub const NUM_STAGES: u32 = 5;
pub const DEFAULT_SKIP_CACHE_SIZE: u32 = 4096;
const MAX_STREAMED_UNIFORM_BYTES: u32 = 16 * 1024;

pub const ObtainBufferSynchronize = enum(u32) { no_synchronize = 0, full_synchronize = 1, synchronize_no_dirty = 2 };
pub const ObtainBufferOperation = enum(u32) { do_nothing = 0, mark_as_written = 1, discard_write = 2, mark_query = 3 };

pub const BufferCopy = struct { src_offset: u64 = 0, dst_offset: u64 = 0, size: u64 = 0 };

pub const Binding = struct {
    device_addr: u64 = 0,
    gpu_addr: u64 = 0,
    size: u32 = 0,
    buffer_id: BufferId = NULL_BUFFER_ID,
    format: u32 = 0,
};

pub const NULL_BINDING: Binding = .{};

pub const Staging = struct { handle: usize = 0, offset: u64 = 0, mapped: [*]u8 = undefined, size: u64 = 0 };

pub const HostBindings = struct {
    buffers: [NUM_VERTEX_BUFFERS]usize = undefined,
    offsets: [NUM_VERTEX_BUFFERS]u64 = undefined,
    sizes: [NUM_VERTEX_BUFFERS]u64 = undefined,
    strides: [NUM_VERTEX_BUFFERS]u64 = undefined,
    count: u32 = 0,
    min_index: u32 = NUM_VERTEX_BUFFERS,
    max_index: u32 = 0,
};

pub const VertexStream = struct { address: u64 = 0, limit_address: u64 = 0, enable: bool = false, stride: u32 = 0 };
pub const IndexState = struct { start_address: u64 = 0, end_address: u64 = 0, count: u32 = 0, first: u32 = 0, format_size: u32 = 2, format: u32 = 0, topology: u32 = 0, inline_indexes: []const u8 = &.{} };
pub const TransformFeedbackState = struct { enabled: bool = false, address: u64 = 0, start_offset: u32 = 0, size: u32 = 0, enable: bool = false, varying_count: u32 = 0, stride: u32 = 0 };
pub const DrawIndirect = struct { include_count: bool = false, count_start_address: u64 = 0, indirect_start_address: u64 = 0, buffer_size: u64 = 0 };

pub const ComputeCbuf = struct { address: u64, size: u32 };

pub const Hooks = struct {
    ctx: usize = 0,
    read_block: *const fn (ctx: usize, address: u64, out: []u8) void,
    write_block: *const fn (ctx: usize, address: u64, data: []const u8) void,
    gpu_to_cpu: *const fn (ctx: usize, gpu_addr: u64) ?u64,
    read_gpu_u64: *const fn (ctx: usize, gpu_addr: u64) u64,
    memory_layout_size: *const fn (ctx: usize, gpu_addr: u64) u64,
    is_within_gpu_address_range: *const fn (ctx: usize, gpu_addr: u64) bool,
    max_continuous_range: *const fn (ctx: usize, gpu_addr: u64, size: u64) u64,
    vertex_stream: *const fn (ctx: usize, index: u32) VertexStream,
    index_state: *const fn (ctx: usize) IndexState,
    transform_feedback: *const fn (ctx: usize, index: u32) TransformFeedbackState,
    transform_feedback_enabled: *const fn (ctx: usize) bool,
    create_buffer: *const fn (ctx: usize, cpu_addr: u64, size: u64) usize,
    destroy_buffer: *const fn (ctx: usize, handle: usize) void,
    tick_frame: *const fn (ctx: usize) void,
    current_tick: *const fn (ctx: usize) u64,
    is_free: *const fn (ctx: usize, tick: u64) bool,
    wait: *const fn (ctx: usize, tick: u64) void,
    finish: *const fn (ctx: usize) void,
    can_report_memory_usage: *const fn (ctx: usize) bool,
    device_local_memory: *const fn (ctx: usize) u64,
    device_memory_usage: *const fn (ctx: usize) u64,
    uniform_buffer_alignment: *const fn (ctx: usize) u32,
    storage_buffer_alignment: *const fn (ctx: usize) u32,
    upload_staging: *const fn (ctx: usize, size: u64) Staging,
    download_staging: *const fn (ctx: usize, size: u64, deferred: bool) Staging,
    free_deferred_staging: *const fn (ctx: usize, staging: Staging) void,
    can_reorder_upload: *const fn (ctx: usize, handle: usize, copies: []const BufferCopy) bool,
    pre_copy_barrier: *const fn (ctx: usize) void,
    post_copy_barrier: *const fn (ctx: usize) void,
    copy_buffer: *const fn (ctx: usize, dst: usize, src: usize, copies: []const BufferCopy, barrier: bool, can_reorder: bool) void,
    clear_buffer: *const fn (ctx: usize, handle: usize, offset: u64, size: u64, value: u32) void,
    bind_index_buffer: *const fn (ctx: usize, index: IndexState, handle: usize, offset: u32, size: u32) void,
    bind_quad_index_buffer: *const fn (ctx: usize, topology: u32, first: u32, count: u32) void,
    bind_vertex_buffers: *const fn (ctx: usize, bindings: *const HostBindings) void,
    bind_transform_feedback_buffers: *const fn (ctx: usize, bindings: *const HostBindings) void,
    bind_mapped_uniform_buffer: *const fn (ctx: usize, stage: u32, binding_index: u32, size: u32) []u8,
    bind_uniform_buffer: *const fn (ctx: usize, handle: usize, offset: u32, size: u32) void,
    bind_storage_buffer: *const fn (ctx: usize, handle: usize, offset: u32, size: u32, is_written: bool) void,
    bind_texture_buffer: *const fn (ctx: usize, handle: usize, offset: u32, size: u32, format: u32) void,
    graphics_cbuf_address: *const fn (ctx: usize, stage: u32, index: u32) u64,
    compute_cbuf: *const fn (ctx: usize, index: u32) ?ComputeCbuf,
    current_draw_indirect: *const fn (ctx: usize) ?DrawIndirect,
};

pub const Buffer = struct {
    base: base.BufferBase = .{},
    handle: usize = 0,
    last_usage_tick: u64 = 0,

    pub fn destroy(self: *Buffer) void {
        destroy_hook(self);
    }

    pub fn size_bytes(self: *const Buffer) u64 {
        return self.base.size_bytes;
    }

    pub fn cpu_addr(self: *const Buffer) u64 {
        return self.base.cpu_addr;
    }

    pub fn offset(self: *const Buffer, address: u64) u32 {
        return self.base.offset(address);
    }
};

var destroy_hooks: ?*const Hooks = null;

fn destroy_hook(buffer: *Buffer) void {
    if (destroy_hooks) |hooks| {
        if (buffer.handle != 0) {
            hooks.destroy_buffer(hooks.ctx, buffer.handle);
            buffer.handle = 0;
        }
    }
}

const Download = struct { copy: BufferCopy, id: BufferId };

const Collect = struct {
    cache: *BufferCache,
    downloads: *std.ArrayList(Download),
    total: *u64,

    const Inner = struct {
        outer: *Collect,
        buffer_id: BufferId,
        buffer_addr: u64,
        fn add(user: usize, start: u64, end: u64) void {
            const inner: *Inner = @ptrFromInt(user);
            const new_offset = start - inner.buffer_addr;
            const new_size = end - start;
            if (inner.outer.downloads.append(std.heap.page_allocator, .{ .copy = .{ .src_offset = new_offset, .dst_offset = inner.outer.total.*, .size = new_size }, .id = inner.buffer_id })) |_| {} else |_| @panic("buffer cache allocation error");
            inner.outer.total.* = inner.outer.total.* + ((new_size + 63) & ~@as(u64, 63));
        }
        fn range(user: usize, device_addr_out: u64, range_size: u64) void {
            const inner: *Inner = @ptrFromInt(user);
            inner.outer.cache.gpu_modified_ranges.for_each_in_range(device_addr_out, range_size, @intFromPtr(inner), add);
        }
    };

    fn each_buffer(user: usize, interval_lower: u64, interval_upper: u64) void {
        const c: *Collect = @ptrFromInt(user);
        const size = interval_upper - interval_lower;
        const device_addr = interval_lower;
        const page_end = BufferCache.div_ceil(device_addr + size, CACHING_PAGESIZE);
        var page = device_addr >> CACHING_PAGEBITS;
        for (0..@as(usize, @intCast(page_end -| page)) + 1) |_| {
            if (page >= page_end) {
                break;
            }
            const buffer_id = c.cache.page_lookup(page);
            if (buffer_id == INVALID_BUFFER) {
                page = page + 1;
                continue;
            }
            const found = c.cache.buffer(buffer_id);
            const buffer_start = found.cpu_addr();
            const buffer_end = buffer_start + found.size_bytes();
            const new_start = @max(buffer_start, device_addr);
            const new_end = @min(buffer_end, device_addr + size);
            var inner: Inner = .{ .outer = c, .buffer_id = buffer_id, .buffer_addr = buffer_start };
            c.cache.memory_tracker.for_each_download_range(new_start, new_end - new_start, false, @intFromPtr(&inner), Inner.range);
            page = BufferCache.div_ceil(buffer_end, CACHING_PAGESIZE);
        }
    }
};

const OverlapResult = struct {
    ids: [64]BufferId = undefined,
    count: usize = 0,
    begin: u64 = 0,
    end: u64 = 0,
    has_stream_leap: bool = false,
};

pub const BufferCache = struct {
    hooks: Hooks,
    slot_buffers: slot_vector.SlotVector(Buffer) = .{},
    delayed_destruction_ring: ring_module.DelayedDestructionRing(Buffer, TICKS_TO_DESTROY) = .{},
    memory_tracker: tracker_module.MemoryTracker,
    device_tracker: tracker_module.DeviceTracker,
    uncommitted_gpu_modified_ranges: range_sets.RangeSet = .{},
    gpu_modified_ranges: range_sets.RangeSet = .{},
    committed_gpu_modified_ranges: std.ArrayList(range_sets.RangeSet) = .empty,
    async_downloads: range_sets.OverlapRangeSet = .{},
    async_buffers: std.ArrayList(?Staging) = .empty,
    pending_downloads: std.ArrayList(std.ArrayList(BufferCopy)) = .empty,
    async_buffers_death_ring: std.ArrayList(Staging) = .empty,
    lru_cache: lru.LeastRecentlyUsedCache = .{},
    page_table: std.AutoHashMap(u64, BufferId),
    upload_copies: std.ArrayList(BufferCopy) = .empty,
    tmp_buffer: std.ArrayList(u8) = .empty,

    index_buffer: Binding = .{},
    vertex_buffers: [NUM_VERTEX_BUFFERS]Binding = @splat(.{}),
    uniform_buffers: [NUM_STAGES][NUM_GRAPHICS_UNIFORM_BUFFERS]Binding = @splat(@splat(.{})),
    storage_buffers: [NUM_STAGES][NUM_STORAGE_BUFFERS]Binding = @splat(@splat(.{})),
    texture_buffers: [NUM_STAGES][NUM_TEXTURE_BUFFERS]Binding = @splat(@splat(.{})),
    transform_feedback_buffers: [NUM_TRANSFORM_FEEDBACK_BUFFERS]Binding = @splat(.{}),
    count_buffer_binding: Binding = .{},
    indirect_buffer_binding: Binding = .{},
    compute_uniform_buffers: [NUM_COMPUTE_UNIFORM_BUFFERS]Binding = @splat(.{}),
    compute_storage_buffers: [NUM_STORAGE_BUFFERS]Binding = @splat(.{}),
    compute_texture_buffers: [NUM_TEXTURE_BUFFERS]Binding = @splat(.{}),
    enabled_uniform_buffer_masks: [NUM_STAGES]u32 = @splat(0),
    enabled_compute_uniform_buffer_mask: u32 = 0,
    uniform_buffer_sizes: *const [NUM_STAGES][NUM_GRAPHICS_UNIFORM_BUFFERS]u32 = &default_uniform_sizes,
    compute_uniform_buffer_sizes: *const [NUM_COMPUTE_UNIFORM_BUFFERS]u32 = &default_compute_sizes,
    enabled_storage_buffers: [NUM_STAGES]u32 = @splat(0),
    written_storage_buffers: [NUM_STAGES]u32 = @splat(0),
    enabled_compute_storage_buffers: u32 = 0,
    written_compute_storage_buffers: u32 = 0,
    enabled_texture_buffers: [NUM_STAGES]u32 = @splat(0),
    written_texture_buffers: [NUM_STAGES]u32 = @splat(0),
    enabled_compute_texture_buffers: u32 = 0,
    written_compute_texture_buffers: u32 = 0,
    uniform_cache_hits: [NUM_GRAPHICS_UNIFORM_BUFFERS]u32 = @splat(0),
    uniform_cache_shots: [NUM_GRAPHICS_UNIFORM_BUFFERS]u32 = @splat(0),
    uniform_buffer_skip_cache_size: u32 = DEFAULT_SKIP_CACHE_SIZE,
    has_deleted_buffers: bool = false,
    fast_bound_uniform_buffers: [NUM_STAGES]u32 = @splat(0),
    uniform_buffer_binding_sizes: [NUM_STAGES][NUM_GRAPHICS_UNIFORM_BUFFERS]u32 = @splat(@splat(0)),

    enabled_vertex_buffers_mask: u32 = 0,
    vertex_buffers_serial: u64 = 0,
    v_buffer: [NUM_VERTEX_BUFFERS]Binding = @splat(.{}),
    any_buffer_uploaded: bool = false,
    frame_tick: u64 = 0,
    total_used_memory: u64 = 0,
    minimum_memory: u64 = 0,
    critical_memory: u64 = 0,
    inline_buffer_id: BufferId = NULL_BUFFER_ID,

    const default_uniform_sizes: [NUM_STAGES][NUM_GRAPHICS_UNIFORM_BUFFERS]u32 = @splat(@splat(0));
    const default_compute_sizes: [NUM_COMPUTE_UNIFORM_BUFFERS]u32 = @splat(0);

    fn no_pages_update(_: usize, _: u64, _: u64, _: i32) void {}

    pub fn init(self: *BufferCache, hooks: Hooks, device_tracker: tracker_module.DeviceTracker) void {
        self.* = .{
            .hooks = hooks,
            .memory_tracker = undefined,
            .device_tracker = device_tracker,
            .page_table = std.AutoHashMap(u64, BufferId).init(std.heap.page_allocator),
        };
        self.memory_tracker = tracker_module.MemoryTracker.init(&self.device_tracker);
        destroy_hooks = &self.hooks;
        _ = self.slot_buffers.insert(.{ .handle = hooks.create_buffer(hooks.ctx, 0, 0) });
        self.inline_buffer_id = NULL_BUFFER_ID;
        if (!hooks.can_report_memory_usage(hooks.ctx)) {
            self.minimum_memory = DEFAULT_EXPECTED_MEMORY;
            self.critical_memory = DEFAULT_CRITICAL_MEMORY;
            return;
        }
        const device_local_memory: i64 = @intCast(hooks.device_local_memory(hooks.ctx));
        const min_spacing_expected = device_local_memory - (1 << 30);
        const min_spacing_critical = device_local_memory - (512 << 20);
        const mem_threshold = @min(device_local_memory, TARGET_THRESHOLD);
        const min_vacancy_expected = @divTrunc(6 * mem_threshold, 10);
        const min_vacancy_critical = @divTrunc(2 * mem_threshold, 10);
        self.minimum_memory = @intCast(@max(@min(device_local_memory - min_vacancy_expected, min_spacing_expected), DEFAULT_EXPECTED_MEMORY));
        self.critical_memory = @intCast(@max(@min(device_local_memory - min_vacancy_critical, min_spacing_critical), DEFAULT_CRITICAL_MEMORY));
    }

    pub fn buffer(self: *BufferCache, id: BufferId) *Buffer {
        return self.slot_buffers.get(id);
    }

    pub fn page_lookup(self: *BufferCache, page: u64) BufferId {
        return if (self.page_table.get(page)) |found| found else INVALID_BUFFER;
    }

    fn align_down(value: u64, alignment: u64) u64 {
        return value & ~(alignment - 1);
    }

    fn align_up(value: u64, alignment: u64) u64 {
        return (value + alignment - 1) & ~(alignment - 1);
    }

    pub fn div_ceil(value: u64, divisor: u64) u64 {
        return (value + divisor - 1) / divisor;
    }

    pub fn run_garbage_collector(self: *BufferCache) void {
        const aggressive_gc = self.total_used_memory >= self.critical_memory;
        const ticks_to_destroy: u64 = if (aggressive_gc) 60 else 120;
        var num_iterations: i32 = if (aggressive_gc) 64 else 32;
        if (self.frame_tick < ticks_to_destroy) {
            return;
        }
        const limit = self.frame_tick - ticks_to_destroy;
        var item = self.lru_cache.first();
        for (0..64) |_| {
            if (item == lru.NONE or self.lru_cache.item_tick(item) >= limit) {
                break;
            }
            const next = self.lru_cache.next(item);
            if (num_iterations == 0) {
                break;
            }
            num_iterations = num_iterations - 1;
            const buffer_id = self.lru_cache.item_obj(item);
            self.download_buffer_memory(self.buffer(buffer_id));
            self.delete_buffer(buffer_id, false);
            item = next;
        }
    }

    pub fn tick_frame(self: *BufferCache) void {
        const hooks = &self.hooks;
        hooks.tick_frame(hooks.ctx);
        var hits: u32 = 0;
        var shots: u32 = 0;
        for (self.uniform_cache_hits) |value| {
            hits = hits + value;
        }
        for (self.uniform_cache_shots) |value| {
            shots = shots + value;
        }
        for (0..NUM_GRAPHICS_UNIFORM_BUFFERS - 1) |reverse| {
            const i: usize = NUM_GRAPHICS_UNIFORM_BUFFERS - 1 - reverse;
            self.uniform_cache_hits[i] = self.uniform_cache_hits[i - 1];
            self.uniform_cache_shots[i] = self.uniform_cache_shots[i - 1];
        }
        self.uniform_cache_hits[0] = 0;
        self.uniform_cache_shots[0] = 0;
        const skip_preferred = hits * 256 < shots * 251;
        self.uniform_buffer_skip_cache_size = if (skip_preferred) DEFAULT_SKIP_CACHE_SIZE else 0;
        if (hooks.can_report_memory_usage(hooks.ctx)) {
            self.total_used_memory = hooks.device_memory_usage(hooks.ctx);
        }
        if (self.total_used_memory >= self.minimum_memory) {
            self.run_garbage_collector();
        }
        self.frame_tick = self.frame_tick + 1;
        self.delayed_destruction_ring.tick();
        for (self.async_buffers_death_ring.items) |staging| {
            hooks.free_deferred_staging(hooks.ctx, staging);
        }
        self.async_buffers_death_ring.clearRetainingCapacity();
    }

    pub fn is_region_gpu_modified(self: *BufferCache, address: u64, size: u64) bool {
        const Dirty = struct {
            fn mark(user: usize, _: u64, _: u64) void {
                const flag: *bool = @ptrFromInt(user);
                flag.* = true;
            }
        };
        var dirty = false;
        self.gpu_modified_ranges.for_each_in_range(address, size, @intFromPtr(&dirty), Dirty.mark);
        return dirty;
    }

    pub fn is_region_registered(self: *BufferCache, address: u64, size: u64) bool {
        const end_addr = address + size;
        const page_end = div_ceil(end_addr, CACHING_PAGESIZE);
        var page = address >> CACHING_PAGEBITS;
        for (0..@as(usize, @intCast(page_end -| page)) + 1) |_| {
            if (page >= page_end) {
                break;
            }
            const buffer_id = self.page_lookup(page);
            if (buffer_id == INVALID_BUFFER) {
                page = page + 1;
                continue;
            }
            const found = self.buffer(buffer_id);
            const buf_start_addr = found.cpu_addr();
            const buf_end_addr = buf_start_addr + found.size_bytes();
            if (buf_start_addr < end_addr and address < buf_end_addr) {
                return true;
            }
            page = div_ceil(end_addr, CACHING_PAGESIZE);
        }
        return false;
    }

    pub fn is_region_cpu_modified(self: *BufferCache, address: u64, size: u64) bool {
        return self.memory_tracker.is_region_cpu_modified(address, size);
    }

    pub fn clear_download(self: *BufferCache, address: u64, size: u64) void {
        self.async_downloads.delete_all(address, size);
        self.uncommitted_gpu_modified_ranges.subtract(address, size);
        for (self.committed_gpu_modified_ranges.items) |*interval_set| {
            interval_set.subtract(address, size);
        }
    }

    pub fn write_memory(self: *BufferCache, address: u64, size: u64) void {
        if (self.is_region_gpu_modified(address, size)) {
            self.clear_download(address, size);
            self.gpu_modified_ranges.subtract(address, size);
        }
        const page_start = align_down(address, DEVICE_PAGESIZE);
        const keep = self.is_region_gpu_modified(page_start, align_up(address + size, DEVICE_PAGESIZE) - page_start);
        self.memory_tracker.mark_region_as_cpu_modified(address, size, keep);
    }

    pub fn cached_write_memory(self: *BufferCache, address: u64, size: u64) void {
        if (!self.is_region_registered(address, size)) {
            return;
        }
        const aligned_start = align_down(address, DEVICE_PAGESIZE);
        const aligned_end = align_up(address + size, DEVICE_PAGESIZE);
        if (!self.is_region_gpu_modified(aligned_start, aligned_end - aligned_start)) {
            self.write_memory(address, size);
            return;
        }
        if (self.tmp_buffer.resize(std.heap.page_allocator, size)) |_| {} else |_| @panic("buffer cache allocation error");
        self.hooks.read_block(self.hooks.ctx, address, self.tmp_buffer.items);
        self.inline_memory_implementation(address, size, self.tmp_buffer.items);
    }

    pub fn on_cpu_write(self: *BufferCache, address: u64, size: u64) bool {
        if (!self.is_region_registered(address, size)) {
            return false;
        }
        if (self.is_region_gpu_modified(address, size)) {
            return true;
        }
        self.write_memory(address, size);
        return false;
    }

    pub const FlushArea = struct { start_address: u64, end_address: u64, preemptive: bool };

    pub fn get_flush_area(self: *BufferCache, address: u64, size: u64) FlushArea {
        const start_aligned = align_down(address, DEVICE_PAGESIZE);
        const end_aligned = align_up(address + size, DEVICE_PAGESIZE);
        var area: FlushArea = .{ .start_address = start_aligned, .end_address = end_aligned, .preemptive = false };
        if (self.memory_tracker.is_region_preflushable(address, size)) {
            area.preemptive = true;
            return area;
        }
        area.preemptive = !self.is_region_gpu_modified(start_aligned, end_aligned - start_aligned);
        self.memory_tracker.mark_region_as_preflushable(start_aligned, end_aligned - start_aligned);
        return area;
    }

    pub fn download_memory(self: *BufferCache, address: u64, size: u64) void {
        const page_end = div_ceil(address + size, CACHING_PAGESIZE);
        var page = address >> CACHING_PAGEBITS;
        for (0..@as(usize, @intCast(page_end -| page)) + 1) |_| {
            if (page >= page_end) {
                break;
            }
            const buffer_id = self.page_lookup(page);
            if (buffer_id == INVALID_BUFFER) {
                page = page + 1;
                continue;
            }
            const found = self.buffer(buffer_id);
            self.download_buffer_memory_range(found, address, size);
            page = div_ceil(found.cpu_addr() + found.size_bytes(), CACHING_PAGESIZE);
        }
    }

    pub fn dma_copy(self: *BufferCache, src_address: u64, dest_address: u64, amount: u64) bool {
        const cpu_src_address = if (self.hooks.gpu_to_cpu(self.hooks.ctx, src_address)) |value| value else return false;
        const cpu_dest_address = if (self.hooks.gpu_to_cpu(self.hooks.ctx, dest_address)) |value| value else return false;
        const source_dirty = self.is_region_registered(cpu_src_address, amount);
        const dest_dirty = self.is_region_registered(cpu_dest_address, amount);
        if (!source_dirty and !dest_dirty) {
            return false;
        }
        self.clear_download(cpu_dest_address, amount);
        var buffer_a: BufferId = undefined;
        var buffer_b: BufferId = undefined;
        for (0..256) |_| {
            self.has_deleted_buffers = false;
            buffer_a = self.find_buffer(cpu_src_address, @intCast(amount));
            buffer_b = self.find_buffer(cpu_dest_address, @intCast(amount));
            if (!self.has_deleted_buffers) {
                break;
            }
        }
        const src_buffer = self.buffer(buffer_a);
        const dest_buffer = self.buffer(buffer_b);
        _ = self.synchronize_buffer(src_buffer, cpu_src_address, @intCast(amount));
        _ = self.synchronize_buffer(dest_buffer, cpu_dest_address, @intCast(amount));
        const copies = [_]BufferCopy{.{
            .src_offset = src_buffer.offset(cpu_src_address),
            .dst_offset = dest_buffer.offset(cpu_dest_address),
            .size = amount,
        }};
        const Mirror = struct {
            cache: *BufferCache,
            src: u64,
            dest: u64,
            intervals: [16][2]u64 = undefined,
            count: usize = 0,
            fn call(user: usize, begin: u64, end: u64) void {
                const m: *@This() = @ptrFromInt(user);
                const size = end - begin;
                const new_base_address = m.dest + (begin - m.src);
                if (m.count < m.intervals.len) {
                    m.intervals[m.count] = .{ new_base_address, size };
                    m.count = m.count + 1;
                }
                m.cache.uncommitted_gpu_modified_ranges.add(new_base_address, size);
            }
        };
        var mirror: Mirror = .{ .cache = self, .src = cpu_src_address, .dest = cpu_dest_address };
        self.gpu_modified_ranges.for_each_in_range(cpu_src_address, amount, @intFromPtr(&mirror), Mirror.call);
        self.gpu_modified_ranges.subtract(cpu_dest_address, amount);
        const has_new_downloads = mirror.count != 0;
        for (mirror.intervals[0..mirror.count]) |pair| {
            self.gpu_modified_ranges.add(pair[0], pair[1]);
        }
        const copy = copies[0];
        self.mark_usage(src_buffer, copy.src_offset, copy.size);
        self.mark_usage(dest_buffer, copy.dst_offset, copy.size);
        self.hooks.copy_buffer(self.hooks.ctx, dest_buffer.handle, src_buffer.handle, &copies, true, false);
        if (has_new_downloads) {
            self.memory_tracker.mark_region_as_gpu_modified(cpu_dest_address, amount);
            self.hooks.finish(self.hooks.ctx);
        }
        return true;
    }

    pub fn dma_clear(self: *BufferCache, dst_address: u64, amount: u64, value: u32) bool {
        const cpu_dst_address = if (self.hooks.gpu_to_cpu(self.hooks.ctx, dst_address)) |address| address else return false;
        if (!self.is_region_registered(cpu_dst_address, amount)) {
            return false;
        }
        const size = amount * 4;
        self.clear_download(cpu_dst_address, size);
        self.gpu_modified_ranges.subtract(cpu_dst_address, size);
        const id = self.find_buffer(cpu_dst_address, @intCast(size));
        const dest_buffer = self.buffer(id);
        const offset = dest_buffer.offset(cpu_dst_address);
        self.hooks.clear_buffer(self.hooks.ctx, dest_buffer.handle, offset, size, value);
        self.mark_usage(dest_buffer, offset, size);
        return true;
    }

    pub const Obtained = struct { buffer: *Buffer, offset: u32 };

    pub fn obtain_buffer(self: *BufferCache, gpu_addr: u64, size: u32, sync_info: ObtainBufferSynchronize, post_op: ObtainBufferOperation) Obtained {
        const device_addr = if (self.hooks.gpu_to_cpu(self.hooks.ctx, gpu_addr)) |found| found else return .{ .buffer = self.buffer(NULL_BUFFER_ID), .offset = 0 };
        return self.obtain_cpu_buffer(device_addr, size, sync_info, post_op);
    }

    pub fn obtain_cpu_buffer(self: *BufferCache, device_addr: u64, size: u32, sync_info: ObtainBufferSynchronize, post_op: ObtainBufferOperation) Obtained {
        const buffer_id = self.find_buffer(device_addr, size);
        const found = self.buffer(buffer_id);
        if (sync_info == .full_synchronize) {
            _ = self.synchronize_buffer(found, device_addr, size);
        }
        switch (post_op) {
            .mark_as_written => self.mark_written_buffer(buffer_id, device_addr, size, false),
            .discard_write => {
                self.clear_download(device_addr, size);
                self.gpu_modified_ranges.subtract(device_addr, size);
            },
            else => {},
        }
        return .{ .buffer = found, .offset = found.offset(device_addr) };
    }

    pub fn flush_cached_writes(self: *BufferCache) void {
        self.memory_tracker.flush_cached_writes();
    }

    pub fn has_uncommitted_flushes(self: *const BufferCache) bool {
        return !self.uncommitted_gpu_modified_ranges.empty() or self.committed_gpu_modified_ranges.items.len != 0;
    }

    pub fn accumulate_flushes(self: *BufferCache) void {
        if (self.uncommitted_gpu_modified_ranges.empty()) {
            return;
        }
        if (self.committed_gpu_modified_ranges.append(std.heap.page_allocator, self.uncommitted_gpu_modified_ranges)) |_| {} else |_| @panic("buffer cache allocation error");
        self.uncommitted_gpu_modified_ranges = .{};
    }

    pub fn should_wait_async_flushes(self: *const BufferCache) bool {
        return self.async_buffers.items.len != 0 and self.async_buffers.items[0] != null;
    }

    pub fn mark_usage(self: *BufferCache, target: *Buffer, offset: u64, size: u64) void {
        _ = self;
        _ = offset;
        _ = size;
        target.last_usage_tick = 0;
    }

    pub fn commit_async_flushes(self: *BufferCache) void {
        const hooks = &self.hooks;
        self.accumulate_flushes();
        if (self.committed_gpu_modified_ranges.items.len == 0) {
            if (self.async_buffers.append(std.heap.page_allocator, null)) |_| {} else |_| @panic("buffer cache allocation error");
            return;
        }
        const sets = self.committed_gpu_modified_ranges.items;
        for (sets, 0..) |*current, i| {
            for (sets[i + 1 ..]) |*next| {
                const Sub = struct {
                    fn call(user: usize, start: u64, end: u64) void {
                        const target: *range_sets.RangeSet = @ptrFromInt(user);
                        target.subtract(start, end - start);
                    }
                };
                next.for_each(@intFromPtr(current), Sub.call);
            }
        }
        var downloads: std.ArrayList(Download) = .empty;
        defer downloads.deinit(std.heap.page_allocator);
        var total_size_bytes: u64 = 0;
        var collect: Collect = .{ .cache = self, .downloads = &downloads, .total = &total_size_bytes };
        for (self.committed_gpu_modified_ranges.items) |*range_set| {
            range_set.for_each(@intFromPtr(&collect), Collect.each_buffer);
        }
        for (self.committed_gpu_modified_ranges.items) |*range_set| {
            range_set.items.deinit(std.heap.page_allocator);
        }
        self.committed_gpu_modified_ranges.clearRetainingCapacity();
        if (downloads.items.len == 0) {
            if (self.async_buffers.append(std.heap.page_allocator, null)) |_| {} else |_| @panic("buffer cache allocation error");
            return;
        }
        const download_staging = hooks.download_staging(hooks.ctx, total_size_bytes, true);
        var normalized_copies: std.ArrayList(BufferCopy) = .empty;
        hooks.pre_copy_barrier(hooks.ctx);
        for (downloads.items) |*entry| {
            entry.copy.dst_offset = entry.copy.dst_offset + download_staging.offset;
            const copies = [_]BufferCopy{entry.copy};
            var second_copy = entry.copy;
            const found = self.buffer(entry.id);
            second_copy.src_offset = found.cpu_addr() + entry.copy.src_offset;
            self.async_downloads.add(second_copy.src_offset, entry.copy.size);
            self.mark_usage(found, entry.copy.src_offset, entry.copy.size);
            hooks.copy_buffer(hooks.ctx, download_staging.handle, found.handle, &copies, false, false);
            if (normalized_copies.append(std.heap.page_allocator, second_copy)) |_| {} else |_| @panic("buffer cache allocation error");
        }
        hooks.post_copy_barrier(hooks.ctx);
        if (self.pending_downloads.append(std.heap.page_allocator, normalized_copies)) |_| {} else |_| @panic("buffer cache allocation error");
        if (self.async_buffers.append(std.heap.page_allocator, download_staging)) |_| {} else |_| @panic("buffer cache allocation error");
    }

    pub fn pop_async_flushes(self: *BufferCache) void {
        if (self.async_buffers.items.len == 0) {
            return;
        }
        const front = if (self.async_buffers.items[0]) |found| found else {
            _ = self.async_buffers.orderedRemove(0);
            return;
        };
        var downloads = self.pending_downloads.items[0];
        const base_pointer = front.mapped;
        const base_offset = front.offset;
        const Write = struct {
            cache: *BufferCache,
            mapped: [*]const u8,
            device_addr: u64,
            fn write(user: usize, start: u64, end: u64, _: i32) void {
                const w: *@This() = @ptrFromInt(user);
                w.cache.hooks.write_block(w.cache.hooks.ctx, start, (w.mapped + (start - w.device_addr))[0 .. end - start]);
            }
            fn deleted(user: usize, start: u64, end: u64) void {
                const cache: *BufferCache = @ptrFromInt(user);
                cache.gpu_modified_ranges.subtract(start, end - start);
            }
        };
        for (downloads.items) |copy| {
            const device_addr = copy.src_offset;
            const dst_offset = copy.dst_offset - base_offset;
            var writer: Write = .{ .cache = self, .mapped = base_pointer + dst_offset, .device_addr = device_addr };
            self.async_downloads.for_each_in_range(device_addr, copy.size, @intFromPtr(&writer), Write.write);
            self.async_downloads.subtract_with(device_addr, copy.size, @intFromPtr(self), Write.deleted);
        }
        downloads.deinit(std.heap.page_allocator);
        if (self.async_buffers_death_ring.append(std.heap.page_allocator, front)) |_| {} else |_| @panic("buffer cache allocation error");
        _ = self.async_buffers.orderedRemove(0);
        _ = self.pending_downloads.orderedRemove(0);
    }

    pub fn bind_graphics_uniform_buffer(self: *BufferCache, stage: usize, index: u32, gpu_addr: u64, size: u32) void {
        const device_addr = if (self.hooks.gpu_to_cpu(self.hooks.ctx, gpu_addr)) |value| value else 0;
        self.uniform_buffers[stage][index] = .{ .device_addr = device_addr, .size = size, .buffer_id = INVALID_BUFFER };
    }

    pub fn disable_graphics_uniform_buffer(self: *BufferCache, stage: usize, index: u32) void {
        self.uniform_buffers[stage][index] = NULL_BINDING;
    }

    pub fn set_uniform_buffers_state(self: *BufferCache, mask: [NUM_STAGES]u32, sizes: *const [NUM_STAGES][NUM_GRAPHICS_UNIFORM_BUFFERS]u32) void {
        if (!std.mem.eql(u32, &self.enabled_uniform_buffer_masks, &mask)) {
            self.fast_bound_uniform_buffers = @splat(0);
        }
        self.enabled_uniform_buffer_masks = mask;
        self.uniform_buffer_sizes = sizes;
    }

    pub fn set_compute_uniform_buffer_state(self: *BufferCache, mask: u32, sizes: *const [NUM_COMPUTE_UNIFORM_BUFFERS]u32) void {
        self.enabled_compute_uniform_buffer_mask = mask;
        self.compute_uniform_buffer_sizes = sizes;
    }

    pub fn unbind_graphics_storage_buffers(self: *BufferCache, stage: usize) void {
        self.enabled_storage_buffers[stage] = 0;
        self.written_storage_buffers[stage] = 0;
    }

    pub fn bind_graphics_storage_buffer(self: *BufferCache, stage: usize, ssbo_index: usize, cbuf_index: u32, cbuf_offset: u32, is_written: bool) bool {
        self.enabled_storage_buffers[stage] = self.enabled_storage_buffers[stage] | (@as(u32, 1) << @intCast(ssbo_index));
        if (is_written) {
            self.written_storage_buffers[stage] = self.written_storage_buffers[stage] | (@as(u32, 1) << @intCast(ssbo_index));
        } else {
            self.written_storage_buffers[stage] = self.written_storage_buffers[stage] & (~(@as(u32, 1) << @intCast(ssbo_index)));
        }
        const ssbo_addr = self.hooks.graphics_cbuf_address(self.hooks.ctx, @intCast(stage), cbuf_index) + cbuf_offset;
        self.storage_buffers[stage][ssbo_index] = self.storage_buffer_binding(ssbo_addr, cbuf_index, is_written);
        return self.storage_buffers[stage][ssbo_index].buffer_id != NULL_BUFFER_ID;
    }

    pub fn unbind_graphics_texture_buffers(self: *BufferCache, stage: usize) void {
        self.enabled_texture_buffers[stage] = 0;
        self.written_texture_buffers[stage] = 0;
    }

    pub fn bind_graphics_texture_buffer(self: *BufferCache, stage: usize, tbo_index: usize, gpu_addr: u64, size: u32, format: u32, is_written: bool) void {
        self.enabled_texture_buffers[stage] = self.enabled_texture_buffers[stage] | (@as(u32, 1) << @intCast(tbo_index));
        if (is_written) {
            self.written_texture_buffers[stage] = self.written_texture_buffers[stage] | (@as(u32, 1) << @intCast(tbo_index));
        } else {
            self.written_texture_buffers[stage] = self.written_texture_buffers[stage] & (~(@as(u32, 1) << @intCast(tbo_index)));
        }
        self.texture_buffers[stage][tbo_index] = self.texture_buffer_binding(gpu_addr, size, format);
    }

    pub fn unbind_compute_storage_buffers(self: *BufferCache) void {
        self.enabled_compute_storage_buffers = 0;
        self.written_compute_storage_buffers = 0;
    }

    pub fn bind_compute_storage_buffer(self: *BufferCache, ssbo_index: usize, cbuf_index: u32, cbuf_offset: u32, is_written: bool) void {
        if (ssbo_index >= self.compute_storage_buffers.len) {
            return;
        }
        const cbuf = if (self.hooks.compute_cbuf(self.hooks.ctx, cbuf_index)) |value| value else return;
        self.enabled_compute_storage_buffers = self.enabled_compute_storage_buffers | (@as(u32, 1) << @intCast(ssbo_index));
        if (is_written) {
            self.written_compute_storage_buffers = self.written_compute_storage_buffers | (@as(u32, 1) << @intCast(ssbo_index));
        } else {
            self.written_compute_storage_buffers = self.written_compute_storage_buffers & (~(@as(u32, 1) << @intCast(ssbo_index)));
        }
        self.compute_storage_buffers[ssbo_index] = self.storage_buffer_binding(cbuf.address + cbuf_offset, cbuf_index, is_written);
    }

    pub fn unbind_compute_texture_buffers(self: *BufferCache) void {
        self.enabled_compute_texture_buffers = 0;
        self.written_compute_texture_buffers = 0;
    }

    pub fn bind_compute_texture_buffer(self: *BufferCache, tbo_index: usize, gpu_addr: u64, size: u32, format: u32, is_written: bool) void {
        if (tbo_index >= self.compute_texture_buffers.len) {
            return;
        }
        self.enabled_compute_texture_buffers = self.enabled_compute_texture_buffers | (@as(u32, 1) << @intCast(tbo_index));
        if (is_written) {
            self.written_compute_texture_buffers = self.written_compute_texture_buffers | (@as(u32, 1) << @intCast(tbo_index));
        } else {
            self.written_compute_texture_buffers = self.written_compute_texture_buffers & (~(@as(u32, 1) << @intCast(tbo_index)));
        }
        self.compute_texture_buffers[tbo_index] = self.texture_buffer_binding(gpu_addr, size, format);
    }

    pub fn storage_buffer_binding(self: *BufferCache, ssbo_addr: u64, cbuf_index: u32, is_written: bool) Binding {
        _ = cbuf_index;
        const hooks = &self.hooks;
        const gpu_addr = hooks.read_gpu_u64(hooks.ctx, ssbo_addr);
        if (gpu_addr == 0) {
            return NULL_BINDING;
        }
        const memory_layout_size: u32 = @truncate(hooks.memory_layout_size(hooks.ctx, gpu_addr));
        const next_qword = hooks.read_gpu_u64(hooks.ctx, ssbo_addr + 8);
        const packed_size: u32 = @truncate(next_qword);
        const next_qword_is_size = (next_qword >> 32) == 0 and packed_size != 0 and packed_size <= memory_layout_size;
        const size: u32 = if (next_qword_is_size) packed_size else @min(memory_layout_size, 8 << 20);
        const alignment = hooks.storage_buffer_alignment(hooks.ctx);
        const aligned_gpu_addr = align_down(gpu_addr, alignment);
        const aligned_size: u32 = @intCast(gpu_addr - aligned_gpu_addr + size);
        const aligned_device_addr = if (hooks.gpu_to_cpu(hooks.ctx, aligned_gpu_addr)) |value| value else return NULL_BINDING;
        if (size == 0) {
            return NULL_BINDING;
        }
        const device_addr = if (hooks.gpu_to_cpu(hooks.ctx, gpu_addr)) |value| value else return NULL_BINDING;
        const cpu_end = align_up(device_addr + size, DEVICE_PAGESIZE);
        var binding_size: u32 = @intCast(cpu_end - aligned_device_addr);
        if (is_written) {
            binding_size = aligned_size;
        }
        return .{ .device_addr = aligned_device_addr, .gpu_addr = aligned_gpu_addr, .size = binding_size, .buffer_id = INVALID_BUFFER };
    }

    pub fn texture_buffer_binding(self: *BufferCache, gpu_addr: u64, size: u32, format: u32) Binding {
        const device_addr = self.hooks.gpu_to_cpu(self.hooks.ctx, gpu_addr);
        if (device_addr == null or size == 0) {
            return .{ .device_addr = 0, .size = 0, .buffer_id = NULL_BUFFER_ID, .format = 0 };
        }
        return .{ .device_addr = device_addr.?, .size = size, .buffer_id = INVALID_BUFFER, .format = format };
    }

    pub fn update_graphics_buffers(self: *BufferCache, is_indexed: bool) void {
        for (0..256) |_| {
            self.has_deleted_buffers = false;
            self.do_update_graphics_buffers(is_indexed);
            if (!self.has_deleted_buffers) {
                break;
            }
        }
    }

    pub fn update_compute_buffers(self: *BufferCache) void {
        for (0..256) |_| {
            self.has_deleted_buffers = false;
            self.update_compute_uniform_buffers();
            self.update_compute_storage_buffers();
            self.update_compute_texture_buffers();
            if (!self.has_deleted_buffers) {
                break;
            }
        }
    }

    pub fn do_update_graphics_buffers(self: *BufferCache, is_indexed: bool) void {
        if (is_indexed) {
            self.update_index_buffer();
        }
        self.update_vertex_buffers();
        self.update_transform_feedback_buffers();
        for (0..NUM_STAGES) |stage| {
            self.update_uniform_buffers(stage);
            self.update_storage_buffers(stage);
            self.update_texture_buffers(stage);
        }
        if (self.hooks.current_draw_indirect(self.hooks.ctx)) |indirect| {
            self.update_draw_indirect(indirect);
        }
    }

    pub fn update_index_buffer(self: *BufferCache) void {
        const hooks = &self.hooks;
        const state = hooks.index_state(hooks.ctx);
        if (state.inline_indexes.len != 0) {
            const inline_index_size: u32 = @intCast(state.inline_indexes.len);
            const buffer_size: u32 = @intCast(align_up(inline_index_size, CACHING_PAGESIZE));
            if (self.inline_buffer_id == NULL_BUFFER_ID) {
                self.inline_buffer_id = self.create_buffer(0, buffer_size);
            }
            if (self.buffer(self.inline_buffer_id).size_bytes() < buffer_size) {
                self.slot_buffers.erase(self.inline_buffer_id);
                self.inline_buffer_id = self.create_buffer(0, buffer_size);
            }
            self.index_buffer = .{ .device_addr = 0, .size = inline_index_size, .buffer_id = self.inline_buffer_id };
            return;
        }
        const device_addr = hooks.gpu_to_cpu(hooks.ctx, state.start_address);
        const address_size: u32 = @truncate(state.end_address -% state.start_address);
        const draw_size: u32 = (state.count + state.first) * state.format_size;
        const size = @min(address_size, draw_size);
        if (size == 0 or device_addr == null) {
            self.index_buffer = NULL_BINDING;
            return;
        }
        self.index_buffer = .{ .device_addr = device_addr.?, .size = size, .buffer_id = self.find_buffer(device_addr.?, size) };
    }

    pub fn update_vertex_buffers(self: *BufferCache) void {
        for (0..NUM_VERTEX_BUFFERS) |index| {
            self.update_vertex_buffer(@intCast(index));
        }
    }

    pub fn update_vertex_buffer(self: *BufferCache, index: u32) void {
        const hooks = &self.hooks;
        const stream = hooks.vertex_stream(hooks.ctx, index);
        const gpu_addr_begin = stream.address;
        const gpu_addr_end = stream.limit_address + 1;
        const device_addr = hooks.gpu_to_cpu(hooks.ctx, gpu_addr_begin);
        const address_size: u32 = @truncate(gpu_addr_end -% gpu_addr_begin);
        var size = address_size;
        if (!stream.enable or size == 0 or device_addr == null) {
            self.vertex_buffers[index] = NULL_BINDING;
            self.update_vertex_buffer_slot(index, NULL_BINDING);
            return;
        }
        if (!hooks.is_within_gpu_address_range(hooks.ctx, gpu_addr_end) or size >= (64 << 20)) {
            size = @truncate(hooks.max_continuous_range(hooks.ctx, gpu_addr_begin, size));
        }
        const binding: Binding = .{ .device_addr = device_addr.?, .size = size, .buffer_id = self.find_buffer(device_addr.?, size) };
        self.vertex_buffers[index] = binding;
        self.update_vertex_buffer_slot(index, binding);
    }

    pub fn update_vertex_buffer_slot(self: *BufferCache, index: u32, binding: Binding) void {
        const slot = &self.v_buffer[index];
        if (slot.device_addr != binding.device_addr or slot.size != binding.size) {
            self.vertex_buffers_serial = self.vertex_buffers_serial + 1;
        }
        slot.* = binding;
        if (binding.buffer_id != NULL_BUFFER_ID and binding.size != 0) {
            self.enabled_vertex_buffers_mask = self.enabled_vertex_buffers_mask | (@as(u32, 1) << @intCast(index));
        } else {
            self.enabled_vertex_buffers_mask = self.enabled_vertex_buffers_mask & (~(@as(u32, 1) << @intCast(index)));
        }
    }

    pub fn update_draw_indirect(self: *BufferCache, indirect: DrawIndirect) void {
        const hooks = &self.hooks;
        const Update = struct {
            fn run(cache: *BufferCache, gpu_addr: u64, size: u64, binding: *Binding) void {
                const device_addr = if (cache.hooks.gpu_to_cpu(cache.hooks.ctx, gpu_addr)) |found| found else {
                    binding.* = NULL_BINDING;
                    return;
                };
                binding.* = .{ .device_addr = device_addr, .size = @intCast(size), .buffer_id = cache.find_buffer(device_addr, @intCast(size)) };
            }
        };
        _ = hooks;
        if (indirect.include_count) {
            Update.run(self, indirect.count_start_address, 4, &self.count_buffer_binding);
        }
        Update.run(self, indirect.indirect_start_address, indirect.buffer_size, &self.indirect_buffer_binding);
    }

    pub fn update_uniform_buffers(self: *BufferCache, stage: usize) void {
        var mask = self.enabled_uniform_buffer_masks[stage];
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            const binding = &self.uniform_buffers[stage][index];
            if (binding.buffer_id != INVALID_BUFFER) {
                continue;
            }
            binding.buffer_id = self.find_buffer(binding.device_addr, binding.size);
        }
    }

    pub fn update_storage_buffers(self: *BufferCache, stage: usize) void {
        var mask = self.enabled_storage_buffers[stage];
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            const binding = &self.storage_buffers[stage][index];
            binding.buffer_id = self.find_buffer(binding.device_addr, binding.size);
        }
    }

    pub fn update_texture_buffers(self: *BufferCache, stage: usize) void {
        var mask = self.enabled_texture_buffers[stage];
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            const binding = &self.texture_buffers[stage][index];
            binding.buffer_id = self.find_buffer(binding.device_addr, binding.size);
        }
    }

    pub fn update_transform_feedback_buffers(self: *BufferCache) void {
        if (!self.hooks.transform_feedback_enabled(self.hooks.ctx)) {
            return;
        }
        for (0..NUM_TRANSFORM_FEEDBACK_BUFFERS) |index| {
            const state = self.hooks.transform_feedback(self.hooks.ctx, @intCast(index));
            const gpu_addr = state.address + state.start_offset;
            const device_addr = self.hooks.gpu_to_cpu(self.hooks.ctx, gpu_addr);
            if (!state.enable or state.size == 0 or device_addr == null) {
                self.transform_feedback_buffers[index] = NULL_BINDING;
                continue;
            }
            self.transform_feedback_buffers[index] = .{ .device_addr = device_addr.?, .size = state.size, .buffer_id = self.find_buffer(device_addr.?, state.size) };
        }
    }

    pub fn update_compute_uniform_buffers(self: *BufferCache) void {
        var mask = self.enabled_compute_uniform_buffer_mask;
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            const binding = &self.compute_uniform_buffers[index];
            binding.* = NULL_BINDING;
            if (self.hooks.compute_cbuf(self.hooks.ctx, index)) |cbuf| {
                if (self.hooks.gpu_to_cpu(self.hooks.ctx, cbuf.address)) |device_addr| {
                    binding.device_addr = device_addr;
                    binding.size = cbuf.size;
                }
            }
            binding.buffer_id = self.find_buffer(binding.device_addr, binding.size);
        }
    }

    pub fn update_compute_storage_buffers(self: *BufferCache) void {
        var mask = self.enabled_compute_storage_buffers;
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            const binding = &self.compute_storage_buffers[index];
            binding.buffer_id = self.find_buffer(binding.device_addr, binding.size);
        }
    }

    pub fn update_compute_texture_buffers(self: *BufferCache) void {
        var mask = self.enabled_compute_texture_buffers;
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            const binding = &self.compute_texture_buffers[index];
            binding.buffer_id = self.find_buffer(binding.device_addr, binding.size);
        }
    }

    pub fn touch_buffer(self: *BufferCache, found: *Buffer, buffer_id: BufferId) void {
        if (buffer_id != NULL_BUFFER_ID) {
            self.lru_cache.touch(found.base.lru_id, self.frame_tick);
        }
    }

    pub fn bind_host_geometry_buffers(self: *BufferCache, is_indexed: bool) void {
        const hooks = &self.hooks;
        const state = hooks.index_state(hooks.ctx);
        if (is_indexed) {
            self.bind_host_index_buffer(state);
        } else if (state.topology == QUADS or state.topology == QUAD_STRIP) {
            hooks.bind_quad_index_buffer(hooks.ctx, state.topology, state.first, state.count);
        }
        self.bind_host_vertex_buffers();
        self.bind_host_transform_feedback_buffers();
        if (hooks.current_draw_indirect(hooks.ctx) != null) {
            self.bind_host_draw_indirect_buffers();
        }
    }

    pub const QUADS: u32 = 0x7;
    pub const QUAD_STRIP: u32 = 0x8;

    pub fn bind_host_stage_buffers(self: *BufferCache, stage: usize) void {
        self.bind_host_graphics_uniform_buffers(stage);
        self.bind_host_graphics_storage_buffers(stage);
        self.bind_host_graphics_texture_buffers(stage);
    }

    pub fn bind_host_compute_buffers(self: *BufferCache) void {
        self.bind_host_compute_uniform_buffers();
        self.bind_host_compute_storage_buffers();
        self.bind_host_compute_texture_buffers();
        if (self.any_buffer_uploaded) {
            self.hooks.post_copy_barrier(self.hooks.ctx);
            self.any_buffer_uploaded = false;
        }
    }

    pub fn bind_host_index_buffer(self: *BufferCache, state: IndexState) void {
        const hooks = &self.hooks;
        const found = self.buffer(self.index_buffer.buffer_id);
        self.touch_buffer(found, self.index_buffer.buffer_id);
        const offset = found.offset(self.index_buffer.device_addr);
        const size = self.index_buffer.size;
        if (state.inline_indexes.len == 0) {
            _ = self.synchronize_buffer(found, self.index_buffer.device_addr, size);
        } else {
            const staging = hooks.upload_staging(hooks.ctx, size);
            const copies = [_]BufferCopy{.{ .src_offset = staging.offset, .dst_offset = 0, .size = size }};
            @memcpy(staging.mapped[0..size], state.inline_indexes[0..size]);
            hooks.copy_buffer(hooks.ctx, found.handle, staging.handle, &copies, true, false);
        }
        self.mark_usage(found, offset, size);
        hooks.bind_index_buffer(hooks.ctx, state, found.handle, offset, size);
    }

    pub fn bind_host_vertex_buffers(self: *BufferCache) void {
        var enabled_mask = self.enabled_vertex_buffers_mask;
        var bindings: HostBindings = .{};
        var last_index: u32 = std.math.maxInt(u32);
        const hooks = &self.hooks;
        for (0..32) |_| {
            if (enabled_mask == 0) {
                break;
            }
            const index: u32 = @ctz(enabled_mask);
            enabled_mask = enabled_mask & (enabled_mask - 1);
            const binding = self.v_buffer[index];
            const found = self.buffer(binding.buffer_id);
            self.touch_buffer(found, binding.buffer_id);
            _ = self.synchronize_buffer(found, binding.device_addr, binding.size);
            const stride = hooks.vertex_stream(hooks.ctx, index).stride;
            const offset = found.offset(binding.device_addr);
            self.mark_usage(found, offset, binding.size);
            if (bindings.count != 0 and index != last_index + 1) {
                self.flush_vertex_bindings(&bindings);
                last_index = std.math.maxInt(u32);
            }
            if (bindings.count == 0) {
                bindings.min_index = index;
            }
            bindings.buffers[bindings.count] = found.handle;
            bindings.offsets[bindings.count] = offset;
            bindings.sizes[bindings.count] = binding.size;
            bindings.strides[bindings.count] = stride;
            bindings.count = bindings.count + 1;
            last_index = index;
        }
        self.flush_vertex_bindings(&bindings);
    }

    pub fn flush_vertex_bindings(self: *BufferCache, bindings: *HostBindings) void {
        if (bindings.count == 0) {
            return;
        }
        bindings.max_index = bindings.min_index + bindings.count;
        self.hooks.bind_vertex_buffers(self.hooks.ctx, bindings);
        bindings.* = .{};
    }

    pub fn bind_host_draw_indirect_buffers(self: *BufferCache) void {
        const indirect = self.hooks.current_draw_indirect(self.hooks.ctx).?;
        if (indirect.include_count) {
            self.bind_indirect(self.count_buffer_binding);
        }
        self.bind_indirect(self.indirect_buffer_binding);
    }

    pub fn bind_indirect(self: *BufferCache, binding: Binding) void {
        const found = self.buffer(binding.buffer_id);
        self.touch_buffer(found, binding.buffer_id);
        _ = self.synchronize_buffer(found, binding.device_addr, binding.size);
    }

    pub fn has_fast_uniform_buffer_bound(self: *const BufferCache, stage: usize, binding_index: u32) bool {
        return ((self.fast_bound_uniform_buffers[stage] >> @intCast(binding_index)) & 1) != 0;
    }

    pub fn bind_host_graphics_uniform_buffers(self: *BufferCache, stage: usize) void {
        var mask = self.enabled_uniform_buffer_masks[stage];
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            self.bind_host_graphics_uniform_buffer(stage, index, 0, true);
        }
    }

    pub fn bind_host_graphics_uniform_buffer(self: *BufferCache, stage: usize, index: u32, binding_index: u32, needs_bind_in: bool) void {
        const hooks = &self.hooks;
        var needs_bind = needs_bind_in;
        self.uniform_cache_shots[0] = self.uniform_cache_shots[0] + 1;
        const binding = self.uniform_buffers[stage][index];
        const device_addr = binding.device_addr;
        const size = @min(binding.size, self.uniform_buffer_sizes[stage][index]);
        const found = self.buffer(binding.buffer_id);
        self.touch_buffer(found, binding.buffer_id);
        const has_host_buffer = binding.buffer_id != NULL_BUFFER_ID;
        const offset: u32 = if (has_host_buffer) found.offset(device_addr) else 0;
        const needs_alignment_stream = blk: {
            if (!has_host_buffer) {
                break :blk false;
            }
            const alignment = hooks.uniform_buffer_alignment(hooks.ctx);
            break :blk alignment > 1 and (offset % alignment) != 0;
        };
        const use_fast_buffer = needs_alignment_stream or (has_host_buffer and !self.memory_tracker.is_region_gpu_modified(device_addr, size) and (size <= self.uniform_buffer_skip_cache_size or (size <= MAX_STREAMED_UNIFORM_BYTES and self.memory_tracker.is_region_cpu_modified(device_addr, size))));
        if (use_fast_buffer) {
            self.fast_bound_uniform_buffers[stage] = self.fast_bound_uniform_buffers[stage] | (@as(u32, 1) << @intCast(binding_index));
            self.uniform_buffer_binding_sizes[stage][binding_index] = size;
            const span = hooks.bind_mapped_uniform_buffer(hooks.ctx, @intCast(stage), binding_index, size);
            hooks.read_block(hooks.ctx, device_addr, span[0..size]);
            return;
        }
        if (self.synchronize_buffer(found, device_addr, size)) {
            self.uniform_cache_hits[0] = self.uniform_cache_hits[0] + 1;
        }
        needs_bind = needs_bind or self.has_fast_uniform_buffer_bound(stage, binding_index);
        if (!needs_bind) {
            return;
        }
        self.mark_usage(found, offset, size);
        hooks.bind_uniform_buffer(hooks.ctx, found.handle, offset, size);
        self.fast_bound_uniform_buffers[stage] = self.fast_bound_uniform_buffers[stage] & (~(@as(u32, 1) << @intCast(binding_index)));
    }

    pub fn bind_host_graphics_storage_buffers(self: *BufferCache, stage: usize) void {
        var mask = self.enabled_storage_buffers[stage];
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            const binding = self.storage_buffers[stage][index];
            const is_written = ((self.written_storage_buffers[stage] >> @intCast(index)) & 1) != 0;
            self.bind_storage(binding, is_written, false);
        }
    }

    pub fn bind_storage(self: *BufferCache, binding: Binding, is_written: bool, needs_sync: bool) void {
        const found = self.buffer(binding.buffer_id);
        self.touch_buffer(found, binding.buffer_id);
        const size = binding.size;
        _ = self.synchronize_buffer(found, binding.device_addr, size);
        const offset = found.offset(binding.device_addr);
        self.mark_usage(found, offset, size);
        if (is_written) {
            self.mark_written_buffer(binding.buffer_id, binding.device_addr, size, needs_sync);
        }
        self.hooks.bind_storage_buffer(self.hooks.ctx, found.handle, offset, size, is_written);
    }

    pub fn bind_texture(self: *BufferCache, binding: Binding, is_written: bool) void {
        const found = self.buffer(binding.buffer_id);
        const size = binding.size;
        _ = self.synchronize_buffer(found, binding.device_addr, size);
        if (is_written) {
            self.mark_written_buffer(binding.buffer_id, binding.device_addr, size, false);
        }
        const offset = found.offset(binding.device_addr);
        self.mark_usage(found, offset, size);
        self.hooks.bind_texture_buffer(self.hooks.ctx, found.handle, offset, size, binding.format);
    }

    pub fn bind_host_graphics_texture_buffers(self: *BufferCache, stage: usize) void {
        var mask = self.enabled_texture_buffers[stage];
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            self.bind_texture(self.texture_buffers[stage][index], ((self.written_texture_buffers[stage] >> @intCast(index)) & 1) != 0);
        }
    }

    pub fn bind_host_transform_feedback_buffers(self: *BufferCache) void {
        const hooks = &self.hooks;
        if (!hooks.transform_feedback_enabled(hooks.ctx)) {
            return;
        }
        var bindings: HostBindings = .{};
        for (0..NUM_TRANSFORM_FEEDBACK_BUFFERS) |index| {
            const binding = self.transform_feedback_buffers[index];
            const state = hooks.transform_feedback(hooks.ctx, @intCast(index));
            const has_layout = state.varying_count != 0 or state.stride != 0;
            var host_buffer = self.buffer(NULL_BUFFER_ID);
            var offset: u32 = 0;
            var size: u32 = 0;
            if (has_layout and binding.buffer_id != NULL_BUFFER_ID and binding.size != 0) {
                const found = self.buffer(binding.buffer_id);
                self.touch_buffer(found, binding.buffer_id);
                size = binding.size;
                _ = self.synchronize_buffer(found, binding.device_addr, size);
                self.mark_written_buffer(binding.buffer_id, binding.device_addr, size, false);
                offset = found.offset(binding.device_addr);
                self.mark_usage(found, offset, size);
                host_buffer = found;
            }
            bindings.buffers[bindings.count] = host_buffer.handle;
            bindings.offsets[bindings.count] = offset;
            bindings.sizes[bindings.count] = size;
            bindings.count = bindings.count + 1;
        }
        hooks.bind_transform_feedback_buffers(hooks.ctx, &bindings);
    }

    pub fn bind_host_compute_uniform_buffers(self: *BufferCache) void {
        const hooks = &self.hooks;
        self.fast_bound_uniform_buffers = @splat(0);
        var binding_index: u32 = 0;
        var mask = self.enabled_compute_uniform_buffer_mask;
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            const binding = self.compute_uniform_buffers[index];
            const found = self.buffer(binding.buffer_id);
            self.touch_buffer(found, binding.buffer_id);
            const size = @min(binding.size, self.compute_uniform_buffer_sizes[index]);
            const has_host_buffer = binding.buffer_id != NULL_BUFFER_ID;
            const offset: u32 = if (has_host_buffer) found.offset(binding.device_addr) else 0;
            const alignment = hooks.uniform_buffer_alignment(hooks.ctx);
            if (has_host_buffer and alignment > 1 and (offset % alignment) != 0) {
                const span = hooks.bind_mapped_uniform_buffer(hooks.ctx, 0, binding_index, size);
                hooks.read_block(hooks.ctx, binding.device_addr, span[0..size]);
                continue;
            }
            _ = self.synchronize_buffer(found, binding.device_addr, size);
            self.mark_usage(found, offset, size);
            hooks.bind_uniform_buffer(hooks.ctx, found.handle, offset, size);
            binding_index = binding_index + 1;
        }
    }

    pub fn bind_host_compute_storage_buffers(self: *BufferCache) void {
        var mask = self.enabled_compute_storage_buffers;
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            self.bind_storage(self.compute_storage_buffers[index], ((self.written_compute_storage_buffers >> @intCast(index)) & 1) != 0, true);
        }
    }

    pub fn bind_host_compute_texture_buffers(self: *BufferCache) void {
        var mask = self.enabled_compute_texture_buffers;
        for (0..32) |_| {
            if (mask == 0) {
                break;
            }
            const index: u32 = @ctz(mask);
            mask = mask & (mask - 1);
            self.bind_texture(self.compute_texture_buffers[index], ((self.written_compute_texture_buffers >> @intCast(index)) & 1) != 0);
        }
    }

    pub fn mark_written_buffer(self: *BufferCache, buffer_id: BufferId, device_addr: u64, size: u32, needs_sync: bool) void {
        if (needs_sync) {
            self.buffer(buffer_id).base.write_tick = self.hooks.current_tick(self.hooks.ctx);
        }
        self.memory_tracker.mark_region_as_gpu_modified(device_addr, size);
        self.gpu_modified_ranges.add(device_addr, size);
        self.uncommitted_gpu_modified_ranges.add(device_addr, size);
    }

    pub fn find_buffer(self: *BufferCache, device_addr: u64, size: u32) BufferId {
        if (device_addr == 0) {
            return NULL_BUFFER_ID;
        }
        const page = device_addr >> CACHING_PAGEBITS;
        const buffer_id = self.page_lookup(page);
        if (buffer_id != INVALID_BUFFER) {
            const found = self.buffer(buffer_id);
            if (found.base.is_in_bounds(device_addr, size)) {
                return buffer_id;
            }
        }
        return self.create_buffer(device_addr, size);
    }

    pub fn resolve_overlaps(self: *BufferCache, device_addr_in: u64, wanted_size: u32) OverlapResult {
        const stream_leap_threshold: i32 = 16;
        var result: OverlapResult = .{};
        var device_addr = device_addr_in;
        var begin = device_addr;
        var end = device_addr + wanted_size;
        var stream_score: i32 = 0;
        const min_page: u64 = CACHING_PAGESIZE + DEVICE_PAGESIZE;
        const max_page: u64 = @as(u64, 1) << 40;
        if (begin == 0) {
            result.begin = begin;
            result.end = end;
            return result;
        }
        for (0..1 << 24) |_| {
            if ((device_addr >> CACHING_PAGEBITS) >= div_ceil(end, CACHING_PAGESIZE)) {
                break;
            }
            const overlap_id = self.page_lookup(device_addr >> CACHING_PAGEBITS);
            if (overlap_id == INVALID_BUFFER) {
                device_addr = device_addr + CACHING_PAGESIZE;
                continue;
            }
            const overlap = self.buffer(overlap_id);
            if (overlap.base.is_picked()) {
                device_addr = device_addr + CACHING_PAGESIZE;
                continue;
            }
            if (result.count < result.ids.len) {
                result.ids[result.count] = overlap_id;
                result.count = result.count + 1;
            }
            overlap.base.pick();
            const overlap_device_addr = overlap.cpu_addr();
            const expands_left = overlap_device_addr < begin;
            if (expands_left) {
                begin = overlap_device_addr;
            }
            const overlap_end = overlap_device_addr + overlap.size_bytes();
            const expands_right = overlap_end > end;
            if (overlap_end > end) {
                end = overlap_end;
            }
            stream_score = stream_score + overlap.base.stream_score;
            if (stream_score > stream_leap_threshold and !result.has_stream_leap) {
                result.has_stream_leap = true;
                if (expands_right) {
                    const add_value = CACHING_PAGESIZE * 128;
                    if (add_value > begin -% min_page) {
                        begin = min_page;
                        device_addr = DEVICE_PAGESIZE;
                    } else {
                        begin = begin - add_value;
                        device_addr = begin - CACHING_PAGESIZE;
                    }
                }
                if (expands_left) {
                    const add_value = CACHING_PAGESIZE * 128;
                    if (add_value > max_page - end) {
                        end = max_page;
                    } else {
                        end = end + add_value;
                    }
                }
            }
            device_addr = device_addr + CACHING_PAGESIZE;
        }
        result.begin = begin;
        result.end = end;
        return result;
    }

    pub fn join_overlap(self: *BufferCache, new_buffer_id: BufferId, overlap_id: BufferId, accumulate_stream_score: bool) void {
        const new_buffer = self.buffer(new_buffer_id);
        const overlap = self.buffer(overlap_id);
        if (accumulate_stream_score) {
            new_buffer.base.increase_stream_score(overlap.base.stream_score + 1);
        }
        const copies = [_]BufferCopy{.{ .src_offset = 0, .dst_offset = overlap.cpu_addr() - new_buffer.cpu_addr(), .size = overlap.size_bytes() }};
        self.mark_usage(new_buffer, copies[0].dst_offset, copies[0].size);
        self.hooks.copy_buffer(self.hooks.ctx, new_buffer.handle, overlap.handle, &copies, true, false);
        self.delete_buffer(overlap_id, true);
    }

    pub fn create_buffer(self: *BufferCache, device_addr_in: u64, wanted_size_in: u32) BufferId {
        const hooks = &self.hooks;
        const device_addr_end = align_up(device_addr_in + wanted_size_in, CACHING_PAGESIZE);
        const device_addr = align_down(device_addr_in, CACHING_PAGESIZE);
        const wanted_size: u32 = @intCast(device_addr_end - device_addr);
        const overlap = self.resolve_overlaps(device_addr, wanted_size);
        const size: u32 = @intCast(overlap.end - overlap.begin);
        const new_buffer_id = self.slot_buffers.insert(.{
            .base = base.BufferBase.init(overlap.begin, size),
            .handle = hooks.create_buffer(hooks.ctx, overlap.begin, size),
        });
        const new_buffer = self.buffer(new_buffer_id);
        const size_bytes = new_buffer.size_bytes();
        hooks.clear_buffer(hooks.ctx, new_buffer.handle, 0, size_bytes, 0);
        self.mark_usage(new_buffer, 0, size_bytes);
        for (overlap.ids[0..overlap.count]) |overlap_id| {
            self.join_overlap(new_buffer_id, overlap_id, !overlap.has_stream_leap);
        }
        self.change_register(new_buffer_id, true);
        self.touch_buffer(new_buffer, new_buffer_id);
        return new_buffer_id;
    }

    pub fn change_register(self: *BufferCache, buffer_id: BufferId, insert: bool) void {
        const found = self.buffer(buffer_id);
        const size = found.size_bytes();
        if (insert) {
            self.total_used_memory = self.total_used_memory + (align_up(size, 1024));
            found.base.lru_id = self.lru_cache.insert(buffer_id, self.frame_tick);
        } else {
            self.total_used_memory = self.total_used_memory - (align_up(size, 1024));
            self.lru_cache.free(found.base.lru_id);
        }
        const device_addr_begin = found.cpu_addr();
        const device_addr_end = device_addr_begin + size;
        const page_begin = device_addr_begin / CACHING_PAGESIZE;
        const page_end = div_ceil(device_addr_end, CACHING_PAGESIZE);
        for (0..page_end - page_begin) |page_offset| {
            const page = page_begin + page_offset;
            if (insert) {
                if (self.page_table.put(page, buffer_id)) |_| {} else |_| @panic("buffer cache allocation error");
            } else {
                _ = self.page_table.remove(page);
            }
        }
    }

    const UploadContext = struct {
        cache: *BufferCache,
        buffer_start: u64,
        total_size_bytes: u64 = 0,
        largest_copy: u64 = 0,
        device_addr_out: u64 = 0,
        upload_start: u64 = 0,

        fn add_upload(c: *UploadContext, start: u64, end: u64) void {
            if (start == end) {
                return;
            }
            const range_size = end - start;
            if (c.cache.upload_copies.append(std.heap.page_allocator, .{ .src_offset = c.total_size_bytes, .dst_offset = start - c.buffer_start, .size = range_size })) |_| {} else |_| @panic("buffer cache allocation error");
            c.total_size_bytes = c.total_size_bytes + range_size;
            c.largest_copy = @max(c.largest_copy, range_size);
        }

        fn gpu_range(user: usize, gpu_start: u64, gpu_end: u64) void {
            const c: *UploadContext = @ptrFromInt(user);
            c.add_upload(c.upload_start, gpu_start);
            c.upload_start = gpu_end;
        }

        fn cpu_range(user: usize, device_addr_out: u64, range_size: u64) void {
            const c: *UploadContext = @ptrFromInt(user);
            c.upload_start = device_addr_out;
            c.cache.gpu_modified_ranges.for_each_in_range(device_addr_out, range_size, @intFromPtr(c), gpu_range);
            c.add_upload(c.upload_start, device_addr_out + range_size);
        }
    };

    pub fn synchronize_buffer(self: *BufferCache, found: *Buffer, device_addr: u64, size: u32) bool {
        self.upload_copies.clearRetainingCapacity();
        var context: UploadContext = .{ .cache = self, .buffer_start = found.base.cpu_addr_cached };
        self.memory_tracker.for_each_upload_range(device_addr, size, @intFromPtr(&context), UploadContext.cpu_range);
        if (context.total_size_bytes == 0) {
            return true;
        }
        self.upload_memory(found, context.total_size_bytes, self.upload_copies.items);
        self.any_buffer_uploaded = true;
        return false;
    }

    pub fn upload_memory(self: *BufferCache, found: *Buffer, total_size_bytes: u64, copies: []BufferCopy) void {
        const hooks = &self.hooks;
        const staging = hooks.upload_staging(hooks.ctx, total_size_bytes);
        for (copies) |*copy| {
            const src_pointer = staging.mapped + copy.src_offset;
            hooks.read_block(hooks.ctx, found.cpu_addr() + copy.dst_offset, src_pointer[0..copy.size]);
            copy.src_offset = copy.src_offset + staging.offset;
        }
        const can_reorder = hooks.can_reorder_upload(hooks.ctx, found.handle, copies);
        hooks.copy_buffer(hooks.ctx, found.handle, staging.handle, copies, true, can_reorder);
    }

    pub fn inline_memory(self: *BufferCache, dest_address: u64, copy_size: u64, inlined_buffer: []const u8) bool {
        if (!self.is_region_registered(dest_address, copy_size)) {
            return false;
        }
        const aligned_start = align_down(dest_address, DEVICE_PAGESIZE);
        const aligned_end = align_up(dest_address + copy_size, DEVICE_PAGESIZE);
        if (!self.is_region_gpu_modified(aligned_start, aligned_end - aligned_start)) {
            return false;
        }
        self.inline_memory_implementation(dest_address, copy_size, inlined_buffer);
        return true;
    }

    pub fn inline_memory_implementation(self: *BufferCache, dest_address: u64, copy_size: u64, inlined_buffer: []const u8) void {
        const hooks = &self.hooks;
        self.clear_download(dest_address, copy_size);
        self.gpu_modified_ranges.subtract(dest_address, copy_size);
        const buffer_id = self.find_buffer(dest_address, @intCast(copy_size));
        const found = self.buffer(buffer_id);
        _ = self.synchronize_buffer(found, dest_address, @intCast(copy_size));
        const staging = hooks.upload_staging(hooks.ctx, copy_size);
        const copies = [_]BufferCopy{.{ .src_offset = staging.offset, .dst_offset = found.offset(dest_address), .size = copy_size }};
        @memcpy(staging.mapped[0..copy_size], inlined_buffer[0..copy_size]);
        const can_reorder = hooks.can_reorder_upload(hooks.ctx, found.handle, &copies);
        hooks.copy_buffer(hooks.ctx, found.handle, staging.handle, &copies, true, can_reorder);
    }

    pub fn download_buffer_memory(self: *BufferCache, found: *Buffer) void {
        self.download_buffer_memory_range(found, found.cpu_addr(), found.size_bytes());
    }

    const DownloadContext = struct {
        cache: *BufferCache,
        buffer_addr: u64,
        copies: *std.ArrayList(BufferCopy),
        total_size_bytes: u64 = 0,

        fn add_download(user: usize, start: u64, end: u64) void {
            const c: *DownloadContext = @ptrFromInt(user);
            const new_size = end - start;
            if (c.copies.append(std.heap.page_allocator, .{ .src_offset = start - c.buffer_addr, .dst_offset = c.total_size_bytes, .size = new_size })) |_| {} else |_| @panic("buffer cache allocation error");
            c.total_size_bytes = c.total_size_bytes + ((new_size + 63) & ~@as(u64, 63));
        }

        fn range(user: usize, device_addr_out: u64, range_size: u64) void {
            const c: *DownloadContext = @ptrFromInt(user);
            c.cache.gpu_modified_ranges.for_each_in_range(device_addr_out, range_size, @intFromPtr(c), add_download);
            c.cache.clear_download(device_addr_out, range_size);
            c.cache.gpu_modified_ranges.subtract(device_addr_out, range_size);
        }
    };

    pub fn download_buffer_memory_range(self: *BufferCache, found: *Buffer, device_addr: u64, size: u64) void {
        const hooks = &self.hooks;
        var copies: std.ArrayList(BufferCopy) = .empty;
        defer copies.deinit(std.heap.page_allocator);
        var context: DownloadContext = .{ .cache = self, .buffer_addr = found.cpu_addr(), .copies = &copies };
        self.memory_tracker.for_each_download_range_and_clear(device_addr, size, @intFromPtr(&context), DownloadContext.range);
        if (context.total_size_bytes == 0) {
            return;
        }
        const staging = hooks.download_staging(hooks.ctx, context.total_size_bytes, false);
        for (copies.items) |*copy| {
            copy.dst_offset = copy.dst_offset + staging.offset;
            self.mark_usage(found, copy.src_offset, copy.size);
        }
        hooks.copy_buffer(hooks.ctx, staging.handle, found.handle, copies.items, true, false);
        hooks.finish(hooks.ctx);
        for (copies.items) |copy| {
            const copy_device_addr = found.cpu_addr() + copy.src_offset;
            const dst_offset = copy.dst_offset - staging.offset;
            hooks.write_block(hooks.ctx, copy_device_addr, (staging.mapped + dst_offset)[0..copy.size]);
        }
    }

    pub fn delete_buffer(self: *BufferCache, buffer_id: BufferId, do_not_mark: bool) void {
        if (self.index_buffer.buffer_id == buffer_id) {
            self.index_buffer.buffer_id = INVALID_BUFFER;
        }
        for (&self.vertex_buffers, 0..) |*binding, index| {
            if (binding.buffer_id == buffer_id) {
                binding.buffer_id = INVALID_BUFFER;
                self.update_vertex_buffer_slot(@intCast(index), binding.*);
            }
        }
        for (&self.uniform_buffers) |*stage| {
            for (stage) |*binding| {
                if (binding.buffer_id == buffer_id) binding.buffer_id = INVALID_BUFFER;
            }
        }
        for (&self.storage_buffers) |*stage| {
            for (stage) |*binding| {
                if (binding.buffer_id == buffer_id) binding.buffer_id = INVALID_BUFFER;
            }
        }
        for (&self.transform_feedback_buffers) |*binding| {
            if (binding.buffer_id == buffer_id) binding.buffer_id = INVALID_BUFFER;
        }
        for (&self.compute_uniform_buffers) |*binding| {
            if (binding.buffer_id == buffer_id) binding.buffer_id = INVALID_BUFFER;
        }
        for (&self.compute_storage_buffers) |*binding| {
            if (binding.buffer_id == buffer_id) binding.buffer_id = INVALID_BUFFER;
        }
        const found = self.buffer(buffer_id);
        if (!do_not_mark) {
            self.memory_tracker.mark_region_as_cpu_modified(found.cpu_addr(), found.size_bytes(), false);
        }
        self.change_register(buffer_id, false);
        self.delayed_destruction_ring.push(found.*);
        self.slot_buffers.erase(buffer_id);
        self.fast_bound_uniform_buffers = @splat(0);
        self.has_deleted_buffers = true;
    }

    pub fn draw_indirect_count(self: *BufferCache) Obtained {
        const found = self.buffer(self.count_buffer_binding.buffer_id);
        return .{ .buffer = found, .offset = found.offset(self.count_buffer_binding.device_addr) };
    }

    pub fn draw_indirect_buffer(self: *BufferCache) Obtained {
        const found = self.buffer(self.indirect_buffer_binding.buffer_id);
        return .{ .buffer = found, .offset = found.offset(self.indirect_buffer_binding.device_addr) };
    }
};

const Fake = struct {
    var memory: [1 << 20]u8 = undefined;
    var staging: [1 << 20]u8 = undefined;
    var host: [4][1 << 20]u8 = undefined;
    var host_base: [4]u64 = @splat(0);
    var next_handle: usize = 1;
    var copies: usize = 0;

    const guest_base: u64 = 0x100000;

    fn read_block(_: usize, address: u64, out: []u8) void {
        @memcpy(out, memory[address - guest_base ..][0..out.len]);
    }
    fn write_block(_: usize, address: u64, data: []const u8) void {
        @memcpy(memory[address - guest_base ..][0..data.len], data);
    }
    fn gpu_to_cpu(_: usize, gpu: u64) ?u64 {
        return if (gpu == 0) null else gpu;
    }
    fn read_u64(_: usize, _: u64) u64 {
        return 0;
    }
    fn layout_size(_: usize, _: u64) u64 {
        return 0;
    }
    fn within(_: usize, _: u64) bool {
        return true;
    }
    fn continuous(_: usize, _: u64, size: u64) u64 {
        return size;
    }
    fn vertex_stream(_: usize, _: u32) VertexStream {
        return .{};
    }
    fn index_state(_: usize) IndexState {
        return .{};
    }
    fn tf(_: usize, _: u32) TransformFeedbackState {
        return .{};
    }
    fn tf_enabled(_: usize) bool {
        return false;
    }
    fn create(_: usize, cpu_addr: u64, _: u64) usize {
        const handle = next_handle;
        next_handle = next_handle + 1;
        host_base[handle % 4] = cpu_addr;
        return handle;
    }
    fn destroy(_: usize, _: usize) void {}
    fn nothing(_: usize) void {}
    fn tick(_: usize) u64 {
        return 0;
    }
    fn is_free(_: usize, _: u64) bool {
        return true;
    }
    fn wait(_: usize, _: u64) void {}
    fn can_report(_: usize) bool {
        return false;
    }
    fn zero64(_: usize) u64 {
        return 0;
    }
    fn alignment16(_: usize) u32 {
        return 16;
    }
    fn upload_staging(_: usize, size: u64) Staging {
        return .{ .handle = 100, .offset = 0, .mapped = &staging, .size = size };
    }
    fn download_staging(_: usize, size: u64, _: bool) Staging {
        return .{ .handle = 101, .offset = 0, .mapped = &staging, .size = size };
    }
    fn free_staging(_: usize, _: Staging) void {}
    fn can_reorder(_: usize, _: usize, _: []const BufferCopy) bool {
        return false;
    }
    fn copy_buffer(_: usize, dst: usize, src: usize, list: []const BufferCopy, _: bool, _: bool) void {
        copies = copies + list.len;
        if (src == 100) {
            for (list) |copy| {
                @memcpy(host[dst % 4][copy.dst_offset..][0..copy.size], staging[copy.src_offset..][0..copy.size]);
            }
        }
    }
    fn clear_buffer(_: usize, handle: usize, offset: u64, size: u64, value: u32) void {
        @memset(host[handle % 4][offset..][0..size], @truncate(value));
    }
    pub fn bind_index(_: usize, _: IndexState, _: usize, _: u32, _: u32) void {}
    pub fn bind_quad(_: usize, _: u32, _: u32, _: u32) void {}
    pub fn bind_vertex(_: usize, _: *const HostBindings) void {}
    pub fn bind_mapped(_: usize, _: u32, _: u32, size: u32) []u8 {
        return staging[0..size];
    }
    pub fn bind_uniform(_: usize, _: usize, _: u32, _: u32) void {}
    pub fn bind_storage(_: usize, _: usize, _: u32, _: u32, _: bool) void {}
    pub fn bind_texture(_: usize, _: usize, _: u32, _: u32, _: u32) void {}
    fn cbuf_address(_: usize, _: u32, _: u32) u64 {
        return 0;
    }
    fn compute_cbuf(_: usize, _: u32) ?ComputeCbuf {
        return null;
    }
    fn indirect(_: usize) ?DrawIndirect {
        return null;
    }
    fn pages(_: usize, _: u64, _: u64, _: i32) void {}

    fn hooks() Hooks {
        return .{
            .read_block = read_block,
            .write_block = write_block,
            .gpu_to_cpu = gpu_to_cpu,
            .read_gpu_u64 = read_u64,
            .memory_layout_size = layout_size,
            .is_within_gpu_address_range = within,
            .max_continuous_range = continuous,
            .vertex_stream = vertex_stream,
            .index_state = index_state,
            .transform_feedback = tf,
            .transform_feedback_enabled = tf_enabled,
            .create_buffer = create,
            .destroy_buffer = destroy,
            .tick_frame = nothing,
            .current_tick = tick,
            .is_free = is_free,
            .wait = wait,
            .finish = nothing,
            .can_report_memory_usage = can_report,
            .device_local_memory = zero64,
            .device_memory_usage = zero64,
            .uniform_buffer_alignment = alignment16,
            .storage_buffer_alignment = alignment16,
            .upload_staging = upload_staging,
            .download_staging = download_staging,
            .free_deferred_staging = free_staging,
            .can_reorder_upload = can_reorder,
            .pre_copy_barrier = nothing,
            .post_copy_barrier = nothing,
            .copy_buffer = copy_buffer,
            .clear_buffer = clear_buffer,
            .bind_index_buffer = bind_index,
            .bind_quad_index_buffer = bind_quad,
            .bind_vertex_buffers = bind_vertex,
            .bind_transform_feedback_buffers = bind_vertex,
            .bind_mapped_uniform_buffer = bind_mapped,
            .bind_uniform_buffer = bind_uniform,
            .bind_storage_buffer = bind_storage,
            .bind_texture_buffer = bind_texture,
            .graphics_cbuf_address = cbuf_address,
            .compute_cbuf = compute_cbuf,
            .current_draw_indirect = indirect,
        };
    }
};

test "buffer cache creates, uploads CPU writes and tracks GPU writes" {
    for (&Fake.memory, 0..) |*byte, i| byte.* = @truncate(i);
    var cache: BufferCache = undefined;
    cache.init(Fake.hooks(), .{ .update_pages_cached = Fake.pages });
    const address = Fake.guest_base + 0x100;
    const id = cache.find_buffer(address, 0x200);
    try std.testing.expect(id != NULL_BUFFER_ID);
    const found = cache.buffer(id);
    try std.testing.expect(found.base.is_in_bounds(address, 0x200));
    try std.testing.expect(!cache.synchronize_buffer(found, address, 0x200));
    try std.testing.expectEqual(Fake.memory[0x100], Fake.host[found.handle % 4][found.offset(address)]);
    try std.testing.expect(cache.synchronize_buffer(found, address, 0x200));
    cache.write_memory(address, 0x10);
    try std.testing.expect(cache.is_region_cpu_modified(address, 0x10));
    try std.testing.expect(!cache.synchronize_buffer(found, address, 0x200));
    cache.mark_written_buffer(id, address, 0x40, false);
    try std.testing.expect(cache.is_region_gpu_modified(address, 0x40));
    cache.download_memory(address, 0x40);
    try std.testing.expect(!cache.is_region_gpu_modified(address, 0x40));
}

test "buffer cache compiles every function" {
    std.testing.refAllDecls(BufferCache);
}
