const std = @import("std");
const types = @import("vc_types.zig");
const surface = @import("vc_surface.zig");
const texture = @import("vc_texture.zig");
const compat = @import("vc_compat.zig");
const list = @import("vc_list.zig");
const slot_vector = @import("vc_slot_vector.zig");
const lru_cache = @import("vc_lru.zig");
const delayed_ring = @import("vc_delayed_ring.zig");
const render_targets = @import("vc_render_targets.zig");
const image_info = @import("vc_image_info.zig");
const image_base = @import("vc_image_base.zig");
const image_view = @import("vc_image_view.zig");
const decoders = @import("vc_decoders.zig");
const astc = @import("astc.zig");
const util = @import("vc_util.zig");

const ImageInfo = image_info.ImageInfo;
const ImageBase = image_base.ImageBase;
const ImageViewInfo = image_view.ImageViewInfo;
const ImageViewBase = image_view.ImageViewBase;
const PixelFormat = surface.PixelFormat;
const INVALID = types.INVALID_ID;

pub const PAGE_BITS: u6 = 20;
pub const TICKS_TO_DESTROY: usize = 8;
pub const TARGET_THRESHOLD: i64 = 4 * 1024 * 1024 * 1024;
pub const DEFAULT_EXPECTED_MEMORY: u64 = 1024 * 1024 * 1024 + 125 * 1024 * 1024;
pub const DEFAULT_CRITICAL_MEMORY: u64 = 1024 * 1024 * 1024 + 625 * 1024 * 1024;

pub const Hooks = struct {
    ctx: usize = 0,
    has_broken_texture_view_formats: bool = false,
    has_native_bgr: bool = true,
    gpu_to_cpu: *const fn (usize, u64) ?u64,
    gpu_to_cpu_range: *const fn (usize, u64, u64) ?u64,
    is_continuous_range: *const fn (usize, u64, u64) bool,
    read_gpu: *const fn (usize, u64, []u8) bool,
    write_gpu: *const fn (usize, u64, []const u8) void,
    update_pages_cached: *const fn (usize, u64, u64, i32) void,
    create_host_image: *const fn (usize, *ImageBase) usize,
    destroy_host_image: *const fn (usize, usize) void,
    create_host_view: *const fn (usize, *const ImageViewInfo, *const ImageViewBase, *const ImageBase, usize) usize,
    destroy_host_view: *const fn (usize, usize) void,
    upload_image: *const fn (usize, usize, *const ImageInfo, []const types.BufferImageCopy, []const u8) void,
    download_image: *const fn (usize, usize, *const ImageInfo, []const types.BufferImageCopy, []u8) void,
    copy_image: *const fn (usize, usize, usize, []const types.ImageCopy) void,
    copy_image_convert: *const fn (usize, usize, usize, *const ImageInfo, *const ImageInfo, []const types.ImageCopy) void,
    finish: *const fn (usize) void,
};

pub const Image = struct {
    base: ImageBase = .{},
    host: usize = 0,
    allocation_tick: u64 = 0,

    pub fn destroy(self: *Image) void {
        self.base.deinit();
    }
};

pub const ImageView = struct {
    base: ImageViewBase = .{},
    host: usize = 0,

    pub fn destroy(self: *ImageView) void {
        _ = self;
    }
};

const JoinCopy = struct { is_alias: bool = false, id: u32 = INVALID };
const AliasIndex = struct { id: u32 = INVALID, index: usize = 0 };

const PageTable = std.AutoHashMap(u64, list.List(u32));

fn page_list(table: *PageTable, page: u64) *list.List(u32) {
    const entry = if (table.getOrPut(page)) |found| found else |_| @panic("page table allocation error");
    if (!entry.found_existing) {
        entry.value_ptr.* = .{};
    }
    return entry.value_ptr;
}

fn list_contains(values: *const list.List(u32), id: u32) bool {
    for (0..values.len) |i| {
        if (values.items[i] == id) {
            return true;
        }
    }
    return false;
}

fn list_remove_value(values: *list.List(u32), id: u32) bool {
    for (0..values.len) |i| {
        if (values.items[i] == id) {
            values.remove_at(i);
            return true;
        }
    }
    return false;
}

pub const TextureCache = struct {
    hooks: Hooks,
    slot_images: slot_vector.SlotVector(Image) = .{},
    slot_map_views: slot_vector.SlotVector(image_base.ImageMapView) = .{},
    slot_image_views: slot_vector.SlotVector(ImageView) = .{},
    slot_image_allocs: slot_vector.SlotVector(image_base.ImageAllocBase) = .{},
    page_table: PageTable,
    gpu_page_table: PageTable,
    sparse_page_table: PageTable,
    image_allocs_table: std.AutoHashMap(u64, u32),
    sparse_views: std.AutoHashMap(u32, list.List(u32)),
    image_views_by_tic: std.AutoHashMap([8]u32, u32),
    lru: lru_cache.LeastRecentlyUsedCache = .{},
    sentenced_images: delayed_ring.DelayedDestructionRing(Image, TICKS_TO_DESTROY) = .{},
    sentenced_image_views: delayed_ring.DelayedDestructionRing(ImageView, TICKS_TO_DESTROY) = .{},
    render_targets: render_targets.RenderTargets = .{},
    virtual_invalid_space: u64 = 0,
    has_deleted_images: bool = false,
    total_used_memory: u64 = 0,
    minimum_memory: u64 = 0,
    expected_memory: u64 = DEFAULT_EXPECTED_MEMORY + 512 * 1024 * 1024,
    critical_memory: u64 = DEFAULT_CRITICAL_MEMORY + 1024 * 1024 * 1024,
    modification_tick: u64 = 0,
    frame_tick: u64 = 0,
    swizzle_data_buffer: []u8 = &.{},
    unswizzle_data_buffer: []u8 = &.{},
    staging: []u8 = &.{},
    join_overlap_ids: list.List(u32) = .{},
    join_overlaps_found: list.List(u32) = .{},
    join_left_aliased_ids: list.List(u32) = .{},
    join_right_aliased_ids: list.List(u32) = .{},
    join_ignore_textures: list.List(u32) = .{},
    join_bad_overlap_ids: list.List(u32) = .{},
    join_copies_to_do: list.List(JoinCopy) = .{},
    join_alias_indices: list.List(AliasIndex) = .{},
    region_images: list.List(u32) = .{},

    pub fn init(hooks: Hooks) TextureCache {
        var cache = TextureCache{
            .hooks = hooks,
            .page_table = PageTable.init(std.heap.page_allocator),
            .gpu_page_table = PageTable.init(std.heap.page_allocator),
            .sparse_page_table = PageTable.init(std.heap.page_allocator),
            .image_allocs_table = std.AutoHashMap(u64, u32).init(std.heap.page_allocator),
            .sparse_views = std.AutoHashMap(u32, list.List(u32)).init(std.heap.page_allocator),
            .image_views_by_tic = std.AutoHashMap([8]u32, u32).init(std.heap.page_allocator),
        };
        _ = cache.slot_images.insert(.{});
        _ = cache.slot_image_views.insert(.{});
        return cache;
    }

    fn image(self: *TextureCache, id: u32) *Image {
        return self.slot_images.get(id);
    }

    fn base(self: *TextureCache, id: u32) *ImageBase {
        return &self.slot_images.get(id).base;
    }

    fn ensure_buffer(buffer: *[]u8, size: usize) []u8 {
        if (buffer.len < size) {
            if (buffer.len > 0) {
                std.heap.page_allocator.free(buffer.*);
            }
            buffer.* = if (std.heap.page_allocator.alloc(u8, size)) |found| found else |_| @panic("texture buffer allocation error");
        }
        return buffer.*[0..size];
    }

    fn collect_cpu_region(self: *TextureCache, cpu_addr: u64, size: u64, out: *list.List(u32)) void {
        out.clear();
        var picked_images: list.List(u32) = .{};
        defer picked_images.deinit();
        var picked_maps: list.List(u32) = .{};
        defer picked_maps.deinit();
        const page_end = (cpu_addr + size - 1) >> PAGE_BITS;
        const page_count = page_end - (cpu_addr >> PAGE_BITS) + 1;
        for (0..page_count) |offset| {
            const page = (cpu_addr >> PAGE_BITS) + offset;
            const maps = if (self.page_table.getPtr(page)) |found| found else continue;
            for (0..maps.len) |m| {
                const map_id = maps.items[m];
                const map = self.slot_map_views.get(map_id);
                if (map.picked) {
                    continue;
                }
                if (!map.overlaps(cpu_addr, size)) {
                    continue;
                }
                map.picked = true;
                picked_maps.push(map_id);
                const found_image = self.base(map.image_id);
                if ((found_image.flags & image_base.FLAG_PICKED) != 0) {
                    continue;
                }
                found_image.flags = found_image.flags | image_base.FLAG_PICKED;
                picked_images.push(map.image_id);
                out.push(map.image_id);
            }
        }
        for (0..picked_images.len) |i| {
            const b = self.base(picked_images.items[i]);
            b.flags = b.flags & ~image_base.FLAG_PICKED;
        }
        for (0..picked_maps.len) |i| {
            self.slot_map_views.get(picked_maps.items[i]).picked = false;
        }
    }

    fn collect_gpu_region(self: *TextureCache, table: *PageTable, gpu_addr: u64, size: u64, out: *list.List(u32)) void {
        out.clear();
        var picked_images: list.List(u32) = .{};
        defer picked_images.deinit();
        const page_end = (gpu_addr + size - 1) >> PAGE_BITS;
        const page_count = page_end - (gpu_addr >> PAGE_BITS) + 1;
        for (0..page_count) |offset| {
            const page = (gpu_addr >> PAGE_BITS) + offset;
            const ids = if (table.getPtr(page)) |found| found else continue;
            for (0..ids.len) |i| {
                const image_id = ids.items[i];
                const found_image = self.base(image_id);
                if ((found_image.flags & image_base.FLAG_PICKED) != 0) {
                    continue;
                }
                if (!found_image.overlaps_gpu(gpu_addr, size)) {
                    continue;
                }
                found_image.flags = found_image.flags | image_base.FLAG_PICKED;
                picked_images.push(image_id);
                out.push(image_id);
            }
        }
        for (0..picked_images.len) |i| {
            const b = self.base(picked_images.items[i]);
            b.flags = b.flags & ~image_base.FLAG_PICKED;
        }
    }

    pub fn tick_frame(self: *TextureCache) void {
        if (self.total_used_memory > self.minimum_memory) {
            self.run_garbage_collector();
        }
        self.sentenced_images.tick();
        self.sentenced_image_views.tick();
        self.frame_tick = self.frame_tick + 1;
    }

    fn run_garbage_collector(self: *TextureCache) void {
        var high_priority_mode = false;
        var aggressive_mode = false;
        var ticks_to_destroy: u64 = 0;
        var num_iterations: usize = 0;
        for (0..2) |pass| {
            if (pass == 1 and self.total_used_memory < self.critical_memory) {
                break;
            }
            const allow_aggressive = pass == 1;
            high_priority_mode = self.total_used_memory >= self.expected_memory;
            aggressive_mode = allow_aggressive and self.total_used_memory >= self.critical_memory;
            ticks_to_destroy = if (aggressive_mode) 10 else if (high_priority_mode) 25 else 50;
            num_iterations = if (aggressive_mode) 40 else if (high_priority_mode) 20 else 10;
            const threshold: i64 = @as(i64, @intCast(self.frame_tick)) - @as(i64, @intCast(ticks_to_destroy));
            var it = self.lru.first();
            for (0..self.slot_images.size() + 1) |_| {
                if (it == lru_cache.NONE) {
                    break;
                }
                if (threshold - @as(i64, @intCast(self.lru.item_tick(it))) < 0) {
                    break;
                }
                const following = self.lru.next(it);
                const image_id = self.lru.item_obj(it);
                it = following;
                if (num_iterations == 0) {
                    break;
                }
                num_iterations = num_iterations - 1;
                const b = self.base(image_id);
                if ((b.flags & image_base.FLAG_IS_DECODING) != 0) {
                    continue;
                }
                const must_download = self.is_downloadable(b) and (b.flags & image_base.FLAG_BAD_OVERLAP) == 0;
                if ((!aggressive_mode and (b.flags & image_base.FLAG_COSTLY_LOAD) != 0) or (!high_priority_mode and must_download)) {
                    continue;
                }
                if (must_download) {
                    self.download_into_guest(image_id);
                }
                if ((b.flags & image_base.FLAG_TRACKED) != 0) {
                    self.untrack_image(b, image_id);
                }
                self.unregister_image(image_id);
                self.delete_image(image_id, b.scale_tick > self.frame_tick + 5);
                if (aggressive_mode and self.total_used_memory < self.critical_memory) {
                    num_iterations = num_iterations >> 2;
                    aggressive_mode = false;
                } else if (high_priority_mode and self.total_used_memory < self.expected_memory) {
                    num_iterations = num_iterations >> 1;
                    high_priority_mode = false;
                }
            }
        }
    }

    fn is_downloadable(self: *TextureCache, b: *const ImageBase) bool {
        _ = self;
        if (!b.is_safe_gpu_copy()) {
            return false;
        }
        return b.info.num_samples == 1;
    }

    fn download_into_guest(self: *TextureCache, image_id: u32) void {
        const found = self.image(image_id);
        var copies = util.full_download_copies(&found.base.info);
        defer copies.deinit();
        const data = ensure_buffer(&self.staging, found.base.unswizzled_size_bytes);
        self.hooks.download_image(self.hooks.ctx, found.host, &found.base.info, copies.slice(), data);
        self.hooks.finish(self.hooks.ctx);
        self.swizzle_image(found.base.gpu_addr, &found.base.info, copies.slice(), data);
    }

    pub fn mark_modification_image(self: *TextureCache, b: *ImageBase) void {
        b.flags = b.flags | image_base.FLAG_GPU_MODIFIED;
        self.modification_tick = self.modification_tick + 1;
        b.modification_tick = self.modification_tick;
    }

    pub fn mark_modification(self: *TextureCache, id: u32) void {
        self.mark_modification_image(self.base(id));
    }

    pub fn write_memory(self: *TextureCache, cpu_addr: u64, size: u64) void {
        var ids: list.List(u32) = .{};
        defer ids.deinit();
        self.collect_cpu_region(cpu_addr, size, &ids);
        for (0..ids.len) |i| {
            const id = ids.items[i];
            const b = self.base(id);
            if ((b.flags & image_base.FLAG_CPU_MODIFIED) != 0) {
                continue;
            }
            b.flags = b.flags | image_base.FLAG_CPU_MODIFIED;
            if ((b.flags & image_base.FLAG_TRACKED) != 0) {
                self.untrack_image(b, id);
            }
        }
    }

    pub fn download_memory(self: *TextureCache, cpu_addr: u64, size: u64) void {
        var found: list.List(u32) = .{};
        defer found.deinit();
        self.collect_cpu_region(cpu_addr, size, &found);
        var images: list.List(u32) = .{};
        defer images.deinit();
        for (0..found.len) |i| {
            const b = self.base(found.items[i]);
            if (!self.is_downloadable(b)) {
                continue;
            }
            b.flags = b.flags & ~image_base.FLAG_GPU_MODIFIED;
            images.push(found.items[i]);
        }
        if (images.len == 0) {
            return;
        }
        for (1..images.len) |i| {
            var j = i;
            for (0..images.len) |_| {
                if (j == 0) {
                    break;
                }
                if (self.base(images.items[j - 1]).modification_tick <= self.base(images.items[j]).modification_tick) {
                    break;
                }
                const tmp = images.items[j - 1];
                images.items[j - 1] = images.items[j];
                images.items[j] = tmp;
                j = j - 1;
            }
        }
        for (0..images.len) |i| {
            self.download_into_guest(images.items[i]);
        }
    }

    pub fn unmap_memory(self: *TextureCache, cpu_addr: u64, size: u64) void {
        var ids: list.List(u32) = .{};
        defer ids.deinit();
        self.collect_cpu_region(cpu_addr, size, &ids);
        for (0..ids.len) |i| {
            const id = ids.items[i];
            const b = self.base(id);
            if ((b.flags & image_base.FLAG_TRACKED) != 0) {
                self.untrack_image(b, id);
            }
            self.unregister_image(id);
            self.delete_image(id, false);
        }
    }

    pub fn unmap_gpu_memory(self: *TextureCache, gpu_addr: u64, size: u64) void {
        var ids: list.List(u32) = .{};
        defer ids.deinit();
        self.collect_gpu_region(&self.gpu_page_table, gpu_addr, size, &ids);
        var sparse: list.List(u32) = .{};
        defer sparse.deinit();
        self.collect_gpu_region(&self.sparse_page_table, gpu_addr, size, &sparse);
        for (0..sparse.len) |i| {
            if (!list_contains(&ids, sparse.items[i])) {
                ids.push(sparse.items[i]);
            }
        }
        for (0..ids.len) |i| {
            const id = ids.items[i];
            const b = self.base(id);
            if ((b.flags & image_base.FLAG_TRACKED) != 0) {
                self.untrack_image(b, id);
            }
            self.unregister_image(id);
            self.delete_image(id, false);
        }
    }

    pub fn find_image(self: *TextureCache, info: *const ImageInfo, gpu_addr: u64, options: u32) u32 {
        var cpu_addr: u64 = 0;
        if (self.hooks.gpu_to_cpu(self.hooks.ctx, gpu_addr)) |found| {
            cpu_addr = found;
        } else if (self.hooks.gpu_to_cpu_range(self.hooks.ctx, gpu_addr, util.calculate_guest_size_in_bytes(info))) |found| {
            cpu_addr = found;
        } else {
            return INVALID;
        }
        const broken_views = self.hooks.has_broken_texture_view_formats or (options & types.RELAXED_FORCE_BROKEN_VIEWS) != 0;
        const native_bgr = self.hooks.has_native_bgr;
        const flexible_formats = (options & types.RELAXED_FORMAT) != 0;
        var image_id: u32 = INVALID;
        var image_ids: list.List(u32) = .{};
        defer image_ids.deinit();
        var overlaps: list.List(u32) = .{};
        defer overlaps.deinit();
        self.collect_cpu_region(cpu_addr, util.calculate_guest_size_in_bytes(info), &overlaps);
        for (0..overlaps.len) |i| {
            const existing_id = overlaps.items[i];
            const existing = self.base(existing_id);
            if ((existing.flags & image_base.FLAG_REMAPPED) != 0) {
                continue;
            }
            if (info.type == .linear or existing.info.type == .linear) {
                const strict_size = (options & types.RELAXED_SIZE) == 0 and (existing.flags & image_base.FLAG_STRONG) != 0;
                const existing_info = &existing.info;
                if (existing.gpu_addr == gpu_addr and existing_info.type == info.type and existing_info.pitch == info.pitch and util.is_pitch_linear_same_size(existing_info, info, strict_size) and compat.is_view_compatible(existing_info.format, info.format, broken_views, native_bgr)) {
                    image_id = existing_id;
                    image_ids.push(existing_id);
                    if (!flexible_formats and existing_info.format == info.format) {
                        break;
                    }
                }
            } else if (util.is_subresource(info, existing, gpu_addr, options, broken_views, native_bgr)) {
                image_id = existing_id;
                image_ids.push(existing_id);
                if (!flexible_formats and existing.info.format == info.format) {
                    break;
                }
            }
        }
        if (image_ids.len <= 1) {
            return image_id;
        }
        var best = image_ids.items[0];
        for (1..image_ids.len) |i| {
            if (self.base(image_ids.items[i]).modification_tick > self.base(best).modification_tick) {
                best = image_ids.items[i];
            }
        }
        return best;
    }

    pub fn find_or_insert_image(self: *TextureCache, info: *const ImageInfo, gpu_addr: u64, options: u32) u32 {
        const found = self.find_image(info, gpu_addr, options);
        if (found != INVALID) {
            return found;
        }
        return self.insert_image(info, gpu_addr, options);
    }

    pub fn insert_image(self: *TextureCache, info: *const ImageInfo, gpu_addr: u64, options: u32) u32 {
        _ = options;
        var cpu_addr: u64 = 0;
        if (self.hooks.gpu_to_cpu(self.hooks.ctx, gpu_addr)) |found| {
            cpu_addr = found;
        } else {
            const size = util.calculate_guest_size_in_bytes(info);
            if (self.hooks.gpu_to_cpu_range(self.hooks.ctx, gpu_addr, size)) |found| {
                cpu_addr = found;
            } else {
                cpu_addr = ~(@as(u64, 1) << 40) + self.virtual_invalid_space;
                self.virtual_invalid_space = self.virtual_invalid_space + ((size + 31) / 32 * 32);
            }
        }
        const image_id = self.join_images(info, gpu_addr, cpu_addr);
        const joined = self.base(image_id);
        const entry = if (self.image_allocs_table.getOrPut(joined.gpu_addr)) |found| found else |_| @panic("alloc table allocation error");
        if (!entry.found_existing) {
            entry.value_ptr.* = self.slot_image_allocs.insert(.{});
        }
        self.slot_image_allocs.get(entry.value_ptr.*).images.push(image_id);
        return image_id;
    }

    fn join_images(self: *TextureCache, info: *const ImageInfo, gpu_addr_in: u64, cpu_addr_in: u64) u32 {
        var new_info = info.*;
        var gpu_addr = gpu_addr_in;
        var cpu_addr = cpu_addr_in;
        const size_bytes = util.calculate_guest_size_in_bytes(&new_info);
        const broken_views = self.hooks.has_broken_texture_view_formats;
        const native_bgr = self.hooks.has_native_bgr;
        self.join_overlap_ids.clear();
        self.join_overlaps_found.clear();
        self.join_left_aliased_ids.clear();
        self.join_right_aliased_ids.clear();
        self.join_ignore_textures.clear();
        self.join_bad_overlap_ids.clear();
        self.join_copies_to_do.clear();
        self.join_alias_indices.clear();
        const this_is_linear = info.type == .linear;

        var overlaps: list.List(u32) = .{};
        defer overlaps.deinit();
        self.collect_cpu_region(cpu_addr, size_bytes, &overlaps);
        for (0..overlaps.len) |i| {
            const overlap_id = overlaps.items[i];
            const overlap = self.base(overlap_id);
            if ((overlap.flags & image_base.FLAG_REMAPPED) != 0) {
                if (!list_contains(&self.join_ignore_textures, overlap_id)) {
                    self.join_ignore_textures.push(overlap_id);
                }
                continue;
            }
            const overlap_is_linear = overlap.info.type == .linear;
            if (this_is_linear != overlap_is_linear) {
                continue;
            }
            if (this_is_linear and overlap_is_linear) {
                if (info.pitch == overlap.info.pitch and gpu_addr == overlap.gpu_addr) {
                    self.join_left_aliased_ids.push(overlap_id);
                }
                continue;
            }
            if (!list_contains(&self.join_overlaps_found, overlap_id)) {
                self.join_overlaps_found.push(overlap_id);
            }
            const solution = util.resolve_overlap(&new_info, gpu_addr, cpu_addr, overlap, true, broken_views, native_bgr);
            if (solution.valid) {
                gpu_addr = solution.value.gpu_addr;
                cpu_addr = solution.value.cpu_addr;
                new_info.resources = solution.value.resources;
                self.join_overlap_ids.push(overlap_id);
                self.join_copies_to_do.push(.{ .is_alias = false, .id = overlap_id });
                continue;
            }
            const options = types.RELAXED_SIZE | types.RELAXED_FORMAT;
            var new_image_base = ImageBase.init(&new_info, gpu_addr, cpu_addr);
            defer new_image_base.deinit();
            if (util.is_subresource(&new_info, overlap, gpu_addr, options, broken_views, native_bgr)) {
                self.join_left_aliased_ids.push(overlap_id);
                overlap.flags = overlap.flags | image_base.FLAG_ALIAS;
                self.join_copies_to_do.push(.{ .is_alias = true, .id = overlap_id });
            } else if (util.is_subresource(&overlap.info, &new_image_base, overlap.gpu_addr, options, broken_views, native_bgr)) {
                self.join_right_aliased_ids.push(overlap_id);
                overlap.flags = overlap.flags | image_base.FLAG_ALIAS;
                self.join_copies_to_do.push(.{ .is_alias = true, .id = overlap_id });
            } else {
                self.join_bad_overlap_ids.push(overlap_id);
            }
        }

        var sparse_overlaps: list.List(u32) = .{};
        defer sparse_overlaps.deinit();
        self.collect_gpu_region(&self.sparse_page_table, gpu_addr, size_bytes, &sparse_overlaps);
        for (0..sparse_overlaps.len) |i| {
            const overlap_id = sparse_overlaps.items[i];
            if (list_contains(&self.join_overlaps_found, overlap_id)) {
                continue;
            }
            const overlap = self.base(overlap_id);
            if ((overlap.flags & image_base.FLAG_REMAPPED) != 0) {
                if (!list_contains(&self.join_ignore_textures, overlap_id)) {
                    self.join_ignore_textures.push(overlap_id);
                }
            }
            if (overlap.gpu_addr == gpu_addr and overlap.guest_size_bytes == size_bytes) {
                if (!list_contains(&self.join_ignore_textures, overlap_id)) {
                    self.join_ignore_textures.push(overlap_id);
                }
            }
        }

        var new_image = Image{ .base = ImageBase.init(&new_info, gpu_addr, cpu_addr), .allocation_tick = self.frame_tick };
        new_image.host = self.hooks.create_host_image(self.hooks.ctx, &new_image.base);
        if (!self.hooks.is_continuous_range(self.hooks.ctx, gpu_addr, new_image.base.guest_size_bytes) and new_info.is_sparse) {
            new_image.base.flags = new_image.base.flags | image_base.FLAG_SPARSE;
        }
        const new_image_id = self.slot_images.insert(new_image);

        for (0..self.join_ignore_textures.len) |i| {
            const overlap_id = self.join_ignore_textures.items[i];
            const overlap = self.base(overlap_id);
            if ((overlap.flags & image_base.FLAG_TRACKED) != 0) {
                self.untrack_image(overlap, overlap_id);
            }
            self.unregister_image(overlap_id);
            self.delete_image(overlap_id, false);
        }

        self.refresh_contents(new_image_id);

        for (1..self.join_copies_to_do.len + 1) |i| {
            if (i >= self.join_copies_to_do.len) {
                break;
            }
            var j = i;
            for (0..self.join_copies_to_do.len) |_| {
                if (j == 0) {
                    break;
                }
                if (self.base(self.join_copies_to_do.items[j - 1].id).modification_tick <= self.base(self.join_copies_to_do.items[j].id).modification_tick) {
                    break;
                }
                const tmp = self.join_copies_to_do.items[j - 1];
                self.join_copies_to_do.items[j - 1] = self.join_copies_to_do.items[j];
                self.join_copies_to_do.items[j] = tmp;
                j = j - 1;
            }
        }

        const new_base = self.base(new_image_id);
        for (0..self.join_right_aliased_ids.len) |i| {
            const aliased_id = self.join_right_aliased_ids.items[i];
            const alias_index = new_base.aliased_images.len;
            if (!image_base.add_image_alias(new_base, self.base(aliased_id), new_image_id, aliased_id)) {
                continue;
            }
            self.join_alias_indices.push(.{ .id = aliased_id, .index = alias_index });
            new_base.flags = new_base.flags | image_base.FLAG_ALIAS;
        }
        for (0..self.join_left_aliased_ids.len) |i| {
            const aliased_id = self.join_left_aliased_ids.items[i];
            const alias_index = new_base.aliased_images.len;
            if (!image_base.add_image_alias(self.base(aliased_id), new_base, aliased_id, new_image_id)) {
                continue;
            }
            self.join_alias_indices.push(.{ .id = aliased_id, .index = alias_index });
            new_base.flags = new_base.flags | image_base.FLAG_ALIAS;
        }
        for (0..self.join_bad_overlap_ids.len) |i| {
            const aliased_id = self.join_bad_overlap_ids.items[i];
            const aliased = self.base(aliased_id);
            aliased.overlapping_images.push(new_image_id);
            new_base.overlapping_images.push(aliased_id);
            if (aliased.info.resources.levels == 1 and aliased.info.block.depth == 0 and aliased.overlapping_images.len > 1) {
                aliased.flags = aliased.flags | image_base.FLAG_BAD_OVERLAP;
            }
            if (new_base.info.resources.levels == 1 and new_base.info.block.depth == 0 and new_base.overlapping_images.len > 1) {
                new_base.flags = new_base.flags | image_base.FLAG_BAD_OVERLAP;
            }
        }

        for (0..self.join_copies_to_do.len) |i| {
            const copy_object = self.join_copies_to_do.items[i];
            const overlap = self.base(copy_object.id);
            if (copy_object.is_alias) {
                if (!overlap.is_safe_gpu_copy()) {
                    continue;
                }
                if (overlap.info.num_samples != new_base.info.num_samples) {
                    continue;
                }
                var alias_pointer: usize = self.join_alias_indices.len;
                for (0..self.join_alias_indices.len) |k| {
                    if (self.join_alias_indices.items[k].id == copy_object.id) {
                        alias_pointer = k;
                        break;
                    }
                }
                if (alias_pointer == self.join_alias_indices.len) {
                    continue;
                }
                const aliased = &new_base.aliased_images.items[self.join_alias_indices.items[alias_pointer].index];
                self.copy_image(new_image_id, aliased.id, aliased.copies.slice());
                new_base.modification_tick = overlap.modification_tick;
                continue;
            }
            if ((overlap.flags & image_base.FLAG_GPU_MODIFIED) != 0) {
                new_base.flags = new_base.flags | image_base.FLAG_GPU_MODIFIED;
                const found_base = new_base.try_find_base(overlap.gpu_addr);
                var copies = util.make_shrink_image_copies(&new_info, &overlap.info, found_base.value, 1, 0);
                defer copies.deinit();
                self.hooks.copy_image(self.hooks.ctx, self.image(new_image_id).host, self.image(copy_object.id).host, copies.slice());
                new_base.modification_tick = overlap.modification_tick;
            }
            if ((overlap.flags & image_base.FLAG_TRACKED) != 0) {
                self.untrack_image(overlap, copy_object.id);
            }
            self.unregister_image(copy_object.id);
            self.delete_image(copy_object.id, false);
        }
        self.register_image(new_image_id);
        return new_image_id;
    }

    pub fn refresh_contents(self: *TextureCache, image_id: u32) void {
        const b = self.base(image_id);
        if ((b.flags & image_base.FLAG_CPU_MODIFIED) == 0) {
            return;
        }
        b.flags = b.flags & ~image_base.FLAG_CPU_MODIFIED;
        self.track_image(b, image_id);
        self.upload_image_contents(image_id);
    }

    fn upload_image_contents(self: *TextureCache, image_id: u32) void {
        const found = self.image(image_id);
        const b = &found.base;
        const guest = ensure_buffer(&self.swizzle_data_buffer, b.guest_size_bytes);
        if (!self.hooks.read_gpu(self.hooks.ctx, b.gpu_addr, guest)) {
            @memset(guest, 0);
        }
        const mapped_size = util.map_size_bytes(b);
        const mapped = ensure_buffer(&self.staging, mapped_size);
        if ((b.flags & image_base.FLAG_CONVERTED) != 0) {
            const unswizzled = ensure_buffer(&self.unswizzle_data_buffer, b.unswizzled_size_bytes);
            var copies = self.unswizzle_image(b.gpu_addr, &b.info, guest, unswizzled);
            defer copies.deinit();
            convert_image(unswizzled, &b.info, mapped, copies.items[0..copies.len]);
            self.hooks.upload_image(self.hooks.ctx, found.host, &b.info, copies.slice(), mapped);
        } else {
            var copies = self.unswizzle_image(b.gpu_addr, &b.info, guest, mapped);
            defer copies.deinit();
            self.hooks.upload_image(self.hooks.ctx, found.host, &b.info, copies.slice(), mapped);
        }
    }

    fn unswizzle_image(self: *TextureCache, gpu_addr: u64, info: *const ImageInfo, input: []const u8, output: []u8) list.List(types.BufferImageCopy) {
        var copies: list.List(types.BufferImageCopy) = .{};
        const guest_size_bytes = input.len;
        const bpp_log2: u32 = @as(u32, @clz(surface.bytes_per_block(info.format))) ^ 0x1F;
        const tile_w = surface.default_block_width(info.format);
        const tile_h = surface.default_block_height(info.format);
        const size = info.size;
        if (info.type == .linear) {
            _ = self.hooks.read_gpu(self.hooks.ctx, gpu_addr, output[0..guest_size_bytes]);
            copies.push(.{
                .buffer_offset = 0,
                .buffer_size = guest_size_bytes,
                .buffer_row_length = (info.pitch * tile_w) >> @intCast(bpp_log2),
                .buffer_image_height = size.height,
                .image_subresource = .{ .base_level = 0, .base_layer = 0, .num_layers = 1 },
                .image_offset = .{},
                .image_extent = size,
            });
            return copies;
        }
        const level_sizes = util.calculate_mip_level_sizes(info);
        const num_layers: u32 = @intCast(info.resources.layers);
        const num_levels: u32 = @intCast(info.resources.levels);
        var layer_size: u32 = 0;
        for (0..num_levels) |l| {
            layer_size = layer_size + level_sizes[l];
        }
        const layer_stride = util.align_layer_size(layer_size, size, info.block, tile_h, info.tile_width_spacing);
        var guest_offset: usize = 0;
        var host_offset: u32 = 0;
        for (0..num_levels) |level_index| {
            const level: u32 = @intCast(level_index);
            const level_size = util.mip_size(size, level);
            const num_tiles = types.Extent3D{ .width = (level_size.width + tile_w - 1) / tile_w, .height = (level_size.height + tile_h - 1) / tile_h, .depth = level_size.depth };
            const host_bytes_per_layer = (num_tiles.width * num_tiles.height * num_tiles.depth) << @intCast(bpp_log2);
            copies.push(.{
                .buffer_offset = host_offset,
                .buffer_size = @as(usize, host_bytes_per_layer) * num_layers,
                .buffer_row_length = (level_size.width + tile_w - 1) / tile_w * tile_w,
                .buffer_image_height = (level_size.height + tile_h - 1) / tile_h * tile_h,
                .image_subresource = .{ .base_level = @intCast(level), .base_layer = 0, .num_layers = info.resources.layers },
                .image_offset = .{},
                .image_extent = level_size,
            });
            const block = util.mip_block_size_for_tiles(info, level, num_tiles);
            const stride_alignment = util.stride_alignment(num_tiles, info.block, bpp_log2, info.tile_width_spacing);
            var guest_layer_offset: usize = 0;
            for (0..num_layers) |_| {
                decoders.unswizzle_texture(output[host_offset..], input[guest_offset + guest_layer_offset ..], @as(u32, 1) << @intCast(bpp_log2), num_tiles.width, num_tiles.height, num_tiles.depth, block.height, block.depth, stride_alignment);
                guest_layer_offset = guest_layer_offset + layer_stride;
                host_offset = host_offset + host_bytes_per_layer;
            }
            guest_offset = guest_offset + level_sizes[level];
        }
        return copies;
    }

    fn swizzle_image(self: *TextureCache, gpu_addr: u64, info: *const ImageInfo, copies: []const types.BufferImageCopy, memory: []const u8) void {
        const bytes_per_block = surface.bytes_per_block(info.format);
        for (0..copies.len) |c| {
            const copy = copies[c];
            if (info.type == .linear) {
                const row_length = copy.image_extent.width * bytes_per_block;
                const guest_offset_x = @as(u32, @intCast(copy.image_offset.x)) * bytes_per_block;
                for (0..copy.image_extent.height) |line_index| {
                    const line: u32 = @intCast(line_index);
                    const host_offset_y = line * info.pitch;
                    const guest_offset_y = (@as(u32, @intCast(copy.image_offset.y)) + line) * info.pitch;
                    self.hooks.write_gpu(self.hooks.ctx, gpu_addr + guest_offset_x + guest_offset_y, memory[host_offset_y .. host_offset_y + row_length]);
                }
                continue;
            }
            const level: u32 = @intCast(copy.image_subresource.base_level);
            const level_size = util.mip_size(info.size, level);
            const tile_w = surface.default_block_width(info.format);
            const tile_h = surface.default_block_height(info.format);
            const num_tiles = types.Extent3D{ .width = (level_size.width + tile_w - 1) / tile_w, .height = (level_size.height + tile_h - 1) / tile_h, .depth = level_size.depth };
            const host_bytes_per_layer = num_tiles.width * num_tiles.height * num_tiles.depth * bytes_per_block;
            const block = util.mip_block_size_for_tiles(info, level, num_tiles);
            const level_sizes = util.calculate_mip_level_sizes(info);
            var guest_offset: usize = 0;
            var total: u32 = 0;
            for (0..@as(usize, @intCast(info.resources.levels))) |l| {
                if (l < level) {
                    guest_offset = guest_offset + level_sizes[l];
                }
                total = total + level_sizes[l];
            }
            const layer_stride = util.align_layer_size(total, info.size, info.block, tile_h, info.tile_width_spacing);
            var host_offset = copy.buffer_offset;
            const guest_buffer = ensure_buffer(&self.unswizzle_data_buffer, level_sizes[level]);
            for (0..@as(usize, @intCast(info.resources.layers))) |_| {
                _ = self.hooks.read_gpu(self.hooks.ctx, gpu_addr + guest_offset, guest_buffer);
                decoders.swizzle_texture(guest_buffer, memory[host_offset..], bytes_per_block, num_tiles.width, num_tiles.height, num_tiles.depth, block.height, block.depth, util.stride_alignment(num_tiles, info.block, @as(u32, @clz(bytes_per_block)) ^ 0x1F, info.tile_width_spacing));
                self.hooks.write_gpu(self.hooks.ctx, gpu_addr + guest_offset, guest_buffer);
                host_offset = host_offset + host_bytes_per_layer;
                guest_offset = guest_offset + layer_stride;
            }
        }
    }

    pub fn prepare_image(self: *TextureCache, image_id: u32, is_modification: bool, invalidate: bool) void {
        const b = self.base(image_id);
        if (invalidate) {
            b.flags = b.flags & ~(image_base.FLAG_CPU_MODIFIED | image_base.FLAG_GPU_MODIFIED);
            if ((b.flags & image_base.FLAG_TRACKED) == 0) {
                self.track_image(b, image_id);
            }
        } else {
            self.refresh_contents(image_id);
            if (self.base(image_id).aliased_images.len != 0) {
                self.synchronize_aliases(image_id);
            }
        }
        const current = self.base(image_id);
        if (is_modification) {
            self.mark_modification_image(current);
        }
        self.lru.touch(current.lru_index, self.frame_tick);
    }

    fn synchronize_aliases(self: *TextureCache, image_id: u32) void {
        const b = self.base(image_id);
        var any_modified = (b.flags & image_base.FLAG_GPU_MODIFIED) != 0;
        var most_recent_tick = b.modification_tick;
        var aliased_indices: list.List(usize) = .{};
        defer aliased_indices.deinit();
        for (0..b.aliased_images.len) |i| {
            const aliased_image = self.base(b.aliased_images.items[i].id);
            if (b.modification_tick < aliased_image.modification_tick) {
                most_recent_tick = @max(most_recent_tick, aliased_image.modification_tick);
                aliased_indices.push(i);
                any_modified = any_modified or (aliased_image.flags & image_base.FLAG_GPU_MODIFIED) != 0;
            }
        }
        if (aliased_indices.len == 0) {
            return;
        }
        b.modification_tick = most_recent_tick;
        if (any_modified) {
            b.flags = b.flags | image_base.FLAG_GPU_MODIFIED;
        }
        for (1..aliased_indices.len + 1) |i| {
            if (i >= aliased_indices.len) {
                break;
            }
            var j = i;
            for (0..aliased_indices.len) |_| {
                if (j == 0) {
                    break;
                }
                const left = self.base(b.aliased_images.items[aliased_indices.items[j - 1]].id).modification_tick;
                const right = self.base(b.aliased_images.items[aliased_indices.items[j]].id).modification_tick;
                if (left <= right) {
                    break;
                }
                const tmp = aliased_indices.items[j - 1];
                aliased_indices.items[j - 1] = aliased_indices.items[j];
                aliased_indices.items[j] = tmp;
                j = j - 1;
            }
        }
        for (0..aliased_indices.len) |i| {
            const aliased = &b.aliased_images.items[aliased_indices.items[i]];
            self.copy_image(image_id, aliased.id, aliased.copies.slice());
        }
    }

    pub fn copy_image(self: *TextureCache, dst_id: u32, src_id: u32, copies: []const types.ImageCopy) void {
        const dst = self.image(dst_id);
        const src = self.image(src_id);
        const dst_format_type = surface.get_format_type(dst.base.info.format);
        const src_format_type = surface.get_format_type(src.base.info.format);
        if (src_format_type == dst_format_type) {
            self.hooks.copy_image(self.hooks.ctx, dst.host, src.host, copies);
            return;
        }
        self.hooks.copy_image_convert(self.hooks.ctx, dst.host, src.host, &dst.base.info, &src.base.info, copies);
    }

    pub fn find_or_emplace_image_view(self: *TextureCache, image_id: u32, info: *const ImageViewInfo) u32 {
        const found = self.base(image_id);
        const existing = found.find_view(info);
        if (existing != INVALID) {
            return existing;
        }
        var view = ImageView{ .base = ImageViewBase.init(info, &found.info, image_id, found.gpu_addr) };
        view.host = self.hooks.create_host_view(self.hooks.ctx, info, &view.base, found, self.image(image_id).host);
        const view_id = self.slot_image_views.insert(view);
        self.base(image_id).insert_view(info, view_id);
        return view_id;
    }

    pub fn create_image_view(self: *TextureCache, config: *const texture.TICEntry) u32 {
        const info = ImageInfo.from_tic(config);
        if (info.type == .buffer) {
            const view_info = ImageViewInfo.from_tic(config, 0);
            var view = ImageView{ .base = ImageViewBase.init_buffer(&info, config.address()) };
            _ = view_info;
            view.host = 0;
            return self.slot_image_views.insert(view);
        }
        const layer_offset = config.base_layer() * info.layer_stride;
        const image_gpu_addr = config.address() - layer_offset;
        const image_id = self.find_or_insert_image(&info, image_gpu_addr, 0);
        if (image_id == INVALID) {
            return types.NULL_ID;
        }
        const found = self.base(image_id);
        const found_base = found.try_find_base(config.address());
        const view_info = ImageViewInfo.from_tic(config, found_base.value.layer);
        const view_id = self.find_or_emplace_image_view(image_id, &view_info);
        self.slot_image_views.get(view_id).base.flags = self.slot_image_views.get(view_id).base.flags | image_view.VIEW_FLAG_STRONG;
        self.base(image_id).flags = self.base(image_id).flags | image_base.FLAG_STRONG;
        return view_id;
    }

    // TextureCache::FindRenderTargetView.
    pub fn find_render_target_view(self: *TextureCache, info: *const ImageInfo, gpu_addr: u64) u32 {
        var image_id: u32 = INVALID;
        var delete_state = self.has_deleted_images;
        while (true) {
            self.has_deleted_images = false;
            image_id = self.find_or_insert_image(info, gpu_addr, 0);
            delete_state = delete_state or self.has_deleted_images;
            if (!self.has_deleted_images) {
                break;
            }
        }
        self.has_deleted_images = delete_state;
        if (image_id == INVALID) {
            return types.NULL_ID;
        }
        const found = self.base(image_id);
        const view_type = util.render_target_image_view_type(info);
        var base_sub = types.SubresourceBase{ .level = 0, .layer = 0 };
        if (found.info.type != .linear) {
            base_sub = found.try_find_base(gpu_addr).value;
        }
        const layers: i32 = if (found.info.type == .e3d) @intCast(info.size.depth) else info.resources.layers;
        const range = types.SubresourceRange{ .base = base_sub, .extent = .{ .levels = 1, .layers = layers } };
        const view_info = ImageViewInfo.from_type(view_type, info.format, range);
        return self.find_or_emplace_image_view(image_id, &view_info);
    }

    // TextureCache::FindColorBuffer, the register reading is done by the caller.
    pub fn find_color_buffer(self: *TextureCache, config: *const image_info.RenderTargetConfig, msaa_mode: texture.MsaaMode, gpu_addr: u64) u32 {
        if (gpu_addr == 0 or config.format == 0) {
            return types.NULL_ID;
        }
        const info = ImageInfo.from_render_target(config, msaa_mode);
        return self.find_render_target_view(&info, gpu_addr);
    }

    // TextureCache::FindDepthBuffer (the caller resolves zeta_enable and the MSAA mode).
    pub fn find_depth_buffer(self: *TextureCache, zeta: *const image_info.ZetaConfig, size: *const image_info.ZetaSize, msaa_mode: texture.MsaaMode, gpu_addr: u64) u32 {
        if (gpu_addr == 0) {
            return types.NULL_ID;
        }
        const info = ImageInfo.from_zeta(zeta, size, msaa_mode);
        return self.find_render_target_view(&info, gpu_addr);
    }

    // TextureCache::PrepareImageView.
    pub fn prepare_image_view(self: *TextureCache, view_id: u32, is_modification: bool, invalidate: bool) void {
        if (view_id == types.NULL_ID or view_id == INVALID) {
            return;
        }
        const view = &self.slot_image_views.get(view_id).base;
        if (view.is_buffer()) {
            return;
        }
        self.prepare_image(view.image_id, is_modification, invalidate);
    }

    // IsValidEntry of texture_cache/util.cpp.
    pub fn is_valid_entry(self: *TextureCache, config: *const texture.TICEntry) bool {
        const address = config.address();
        if (address == 0 or address >= (@as(u64, 1) << 40)) {
            return false;
        }
        if (self.hooks.gpu_to_cpu(self.hooks.ctx, address) != null) {
            return true;
        }
        const info = ImageInfo.from_tic(config);
        const guest_size = util.calculate_guest_size_in_bytes(&info);
        return self.hooks.gpu_to_cpu_range(self.hooks.ctx, address, guest_size) != null;
    }

    // TextureCache::VisitImageView with the descriptor already read: the TIC words are the key of
    // Eden's channel_state->image_views map. Returns NULL_ID for an invalid entry.
    pub fn visit_tic(self: *TextureCache, words: *const [8]u32) u32 {
        const config = texture.TICEntry.from_words(words);
        if (self.image_views_by_tic.get(words.*)) |existing| {
            self.prepare_image_view(existing, false, false);
            return existing;
        }
        if (!self.is_valid_entry(&config)) {
            return types.NULL_ID;
        }
        const view_id = self.create_image_view(&config);
        self.image_views_by_tic.put(words.*, view_id) catch @panic("memory error");
        self.prepare_image_view(view_id, false, false);
        return view_id;
    }

    // TextureCache::TryFindFramebufferImageView, returns the image id (the most recently modified
    // image that starts at cpu_addr and has views) or INVALID.
    pub fn try_find_framebuffer_image(self: *TextureCache, cpu_addr: u64) u32 {
        const maps = if (self.page_table.getPtr(cpu_addr >> PAGE_BITS)) |found| found else return INVALID;
        var best: u32 = INVALID;
        for (0..maps.len) |m| {
            const map = self.slot_map_views.get(maps.items[m]);
            const found = self.base(map.image_id);
            if (found.cpu_addr != cpu_addr or found.image_view_ids.len == 0) {
                continue;
            }
            if (best == INVALID or self.base(best).modification_tick < found.modification_tick) {
                best = map.image_id;
            }
        }
        return best;
    }

    pub fn image_host(self: *TextureCache, image_id: u32) usize {
        return self.image(image_id).host;
    }

    pub fn view_host(self: *TextureCache, view_id: u32) usize {
        return self.slot_image_views.get(view_id).host;
    }

    pub fn view_image_host(self: *TextureCache, view_id: u32) usize {
        return self.image(self.slot_image_views.get(view_id).base.image_id).host;
    }

    pub fn view_base(self: *TextureCache, view_id: u32) *const ImageViewBase {
        return &self.slot_image_views.get(view_id).base;
    }

    pub fn image_base_of(self: *TextureCache, image_id: u32) *ImageBase {
        return self.base(image_id);
    }

    fn register_image(self: *TextureCache, image_id: u32) void {
        const b = self.base(image_id);
        b.flags = b.flags | image_base.FLAG_REGISTERED;
        var tentative_size: u64 = @max(b.guest_size_bytes, b.unswizzled_size_bytes);
        if ((surface.is_astc(b.info.format) and (b.flags & image_base.FLAG_ACCELERATED_UPLOAD) != 0) or (b.flags & image_base.FLAG_CONVERTED) != 0) {
            tentative_size = surface.transcoded_astc_size(tentative_size, b.info.format);
        }
        self.total_used_memory = self.total_used_memory + ((tentative_size + 1023) / 1024 * 1024);
        b.lru_index = self.lru.insert(image_id, self.frame_tick);
        const gpu_first = b.gpu_addr >> PAGE_BITS;
        const gpu_last = (b.gpu_addr + b.guest_size_bytes - 1) >> PAGE_BITS;
        for (gpu_first..gpu_last + 1) |page| {
            page_list(&self.gpu_page_table, page).push(image_id);
        }
        if ((b.flags & image_base.FLAG_SPARSE) == 0) {
            const map_id = self.slot_map_views.insert(image_base.ImageMapView.init(b.gpu_addr, b.cpu_addr, b.guest_size_bytes, image_id));
            const first = b.cpu_addr >> PAGE_BITS;
            const last = (b.cpu_addr + b.guest_size_bytes - 1) >> PAGE_BITS;
            for (first..last + 1) |page| {
                page_list(&self.page_table, page).push(map_id);
            }
            b.map_view_id = map_id;
            return;
        }
        if (self.sparse_views.put(image_id, .{})) |_| {} else |_| @panic("sparse view allocation error");
    }

    fn unregister_image(self: *TextureCache, image_id: u32) void {
        const b = self.base(image_id);
        b.flags = b.flags & ~image_base.FLAG_REGISTERED;
        b.flags = b.flags & ~image_base.FLAG_BAD_OVERLAP;
        self.lru.free(b.lru_index);
        const gpu_first = b.gpu_addr >> PAGE_BITS;
        const gpu_last = (b.gpu_addr + b.guest_size_bytes - 1) >> PAGE_BITS;
        for (gpu_first..gpu_last + 1) |page| {
            if (self.gpu_page_table.getPtr(page)) |ids| {
                _ = list_remove_value(ids, image_id);
            }
        }
        if ((b.flags & image_base.FLAG_SPARSE) == 0) {
            const map_id = b.map_view_id;
            const first = b.cpu_addr >> PAGE_BITS;
            const last = (b.cpu_addr + b.guest_size_bytes - 1) >> PAGE_BITS;
            for (first..last + 1) |page| {
                if (self.page_table.getPtr(page)) |ids| {
                    _ = list_remove_value(ids, map_id);
                }
            }
            self.slot_map_views.erase(map_id);
            return;
        }
        for (gpu_first..gpu_last + 1) |page| {
            if (self.sparse_page_table.getPtr(page)) |ids| {
                _ = list_remove_value(ids, image_id);
            }
        }
        _ = self.sparse_views.remove(image_id);
    }

    fn track_image(self: *TextureCache, b: *ImageBase, image_id: u32) void {
        _ = image_id;
        b.flags = b.flags | image_base.FLAG_TRACKED;
        if ((b.flags & image_base.FLAG_SPARSE) == 0) {
            if (b.cpu_addr < ~(@as(u64, 1) << 40)) {
                self.hooks.update_pages_cached(self.hooks.ctx, b.cpu_addr, b.guest_size_bytes, 1);
            }
        }
    }

    fn untrack_image(self: *TextureCache, b: *ImageBase, image_id: u32) void {
        _ = image_id;
        b.flags = b.flags & ~image_base.FLAG_TRACKED;
        if ((b.flags & image_base.FLAG_SPARSE) == 0) {
            if (b.cpu_addr < ~(@as(u64, 1) << 40)) {
                self.hooks.update_pages_cached(self.hooks.ctx, b.cpu_addr, b.guest_size_bytes, -1);
            }
        }
    }

    fn delete_image(self: *TextureCache, image_id: u32, immediate_delete: bool) void {
        const b = self.base(image_id);
        var tentative_size: u64 = @max(b.guest_size_bytes, b.unswizzled_size_bytes);
        if ((surface.is_astc(b.info.format) and (b.flags & image_base.FLAG_ACCELERATED_UPLOAD) != 0) or (b.flags & image_base.FLAG_CONVERTED) != 0) {
            tentative_size = surface.transcoded_astc_size(tentative_size, b.info.format);
        }
        self.total_used_memory = self.total_used_memory -| ((tentative_size + 1023) / 1024 * 1024);
        const gpu_addr = b.gpu_addr;
        const alloc_id = if (self.image_allocs_table.get(gpu_addr)) |found| found else return;
        const alloc_images = &self.slot_image_allocs.get(alloc_id).images;
        if (!list_contains(alloc_images, image_id)) {
            return;
        }
        for (0..b.image_view_ids.len) |i| {
            const view_id = b.image_view_ids.items[i];
            for (0..types.NUM_RT) |rt| {
                if (self.render_targets.color_buffer_ids[rt] == view_id) {
                    self.render_targets.color_buffer_ids[rt] = INVALID;
                }
            }
            if (self.render_targets.depth_buffer_id == view_id) {
                self.render_targets.depth_buffer_id = INVALID;
            }
        }
        self.remove_image_view_references(b.image_view_ids.slice());
        for (0..b.aliased_images.len) |i| {
            const other = self.base(b.aliased_images.items[i].id);
            var j: usize = 0;
            for (0..other.aliased_images.len + 1) |_| {
                if (j >= other.aliased_images.len) {
                    break;
                }
                if (other.aliased_images.items[j].id == image_id) {
                    other.aliased_images.items[j].copies.deinit();
                    other.aliased_images.remove_at(j);
                    continue;
                }
                j = j + 1;
            }
            other.check_alias_state();
        }
        for (0..b.overlapping_images.len) |i| {
            const other = self.base(b.overlapping_images.items[i]);
            _ = list_remove_value(&other.overlapping_images, image_id);
            other.check_bad_overlap_state();
        }
        for (0..b.image_view_ids.len) |i| {
            const view_id = b.image_view_ids.items[i];
            const view = self.slot_image_views.get(view_id).*;
            if (!immediate_delete) {
                self.sentenced_image_views.push(view);
            } else {
                self.hooks.destroy_host_view(self.hooks.ctx, view.host);
            }
            self.slot_image_views.erase(view_id);
        }
        const removed = self.slot_images.get(image_id).*;
        if (!immediate_delete) {
            self.sentenced_images.push(removed);
        } else {
            self.hooks.destroy_host_image(self.hooks.ctx, removed.host);
        }
        self.slot_images.erase(image_id);
        _ = list_remove_value(alloc_images, image_id);
        if (alloc_images.len == 0) {
            _ = self.image_allocs_table.remove(gpu_addr);
        }
        self.has_deleted_images = true;
    }

    fn remove_image_view_references(self: *TextureCache, removed_views: []const u32) void {
        var keys: list.List([8]u32) = .{};
        defer keys.deinit();
        var it = self.image_views_by_tic.iterator();
        for (0..self.image_views_by_tic.count() + 1) |_| {
            const entry = if (it.next()) |found| found else break;
            for (0..removed_views.len) |i| {
                if (removed_views[i] == entry.value_ptr.*) {
                    keys.push(entry.key_ptr.*);
                    break;
                }
            }
        }
        for (0..keys.len) |i| {
            _ = self.image_views_by_tic.remove(keys.items[i]);
        }
    }
};

pub fn convert_image(input: []const u8, info: *const ImageInfo, output: []u8, copies: []types.BufferImageCopy) void {
    var output_offset: usize = 0;
    const tile_w = surface.default_block_width(info.format);
    const tile_h = surface.default_block_height(info.format);
    for (0..copies.len) |c| {
        const copy = &copies[c];
        const input_offset = input[copy.buffer_offset..];
        copy.buffer_offset = output_offset;
        const width = copy.image_extent.width;
        const height = copy.image_extent.height;
        const layers: u32 = @intCast(copy.image_subresource.num_layers);
        if (surface.is_astc(info.format)) {
            const blocks_x = (width + tile_w - 1) / tile_w;
            const blocks_y = (height + tile_h - 1) / tile_h;
            for (0..layers * copy.image_extent.depth) |slice| {
                const slice_input = input_offset[slice * blocks_x * blocks_y * 16 ..];
                const slice_output = output[output_offset + slice * width * height * 4 ..];
                for (0..blocks_y) |by| {
                    for (0..blocks_x) |bx| {
                        var pixels: [144]u32 = undefined;
                        astc.decode_block(slice_input[(by * blocks_x + bx) * 16 ..][0..16], tile_w, tile_h, &pixels);
                        for (0..tile_h) |py| {
                            const y = by * tile_h + py;
                            if (y >= height) {
                                break;
                            }
                            for (0..tile_w) |px| {
                                const x = bx * tile_w + px;
                                if (x >= width) {
                                    break;
                                }
                                std.mem.writeInt(u32, slice_output[(y * width + x) * 4 ..][0..4], pixels[py * tile_w + px], .little);
                            }
                        }
                    }
                }
            }
            output_offset = output_offset + width * height * layers * 4;
        } else {
            const out_bpp = util.converted_bytes_per_block(info.format);
            const size = width * height * layers * out_bpp;
            @memset(output[output_offset .. output_offset + size], 0);
            output_offset = output_offset + size;
        }
        copy.buffer_row_length = width;
        copy.buffer_image_height = height;
    }
}

test "analyze" {
    std.testing.refAllDecls(TextureCache);
}
