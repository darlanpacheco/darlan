const std = @import("std");
const kernel = @import("kernel.zig");
const nvdrv = @import("nvdrv.zig");
const memory_module = @import("memory.zig");
const cache_module = @import("vc_texture_cache.zig");
const vk_texture = @import("vc_vk_texture.zig");
const image_base = @import("vc_image_base.zig");
const image_view = @import("vc_image_view.zig");
const image_info = @import("vc_image_info.zig");
const types = @import("vc_types.zig");
const dev = @import("vc_device_formats.zig");
const surface = @import("vc_surface.zig");
const sync = @import("sync.zig");
const buffer_cache = @import("vc_buffer_cache.zig");
const vk_buffer = @import("vc_vk_buffer.zig");

pub var cache: cache_module.TextureCache = undefined;

var mutex: sync.Mutex = .{};
var owner: usize = 0;
var depth: u32 = 0;
extern "c" fn pthread_self() usize;

pub fn lock() void {
    const me = pthread_self();
    if (owner == me and depth > 0) {
        depth = depth + 1;
        return;
    }
    mutex.lock();
    owner = me;
    depth = 1;
}

pub fn unlock() void {
    depth = depth - 1;
    if (depth == 0) {
        owner = 0;
        mutex.unlock();
    }
}
pub var ready = false;

var internal_write = false;

fn gpu_to_cpu(ctx: usize, gpu: u64) ?u64 {
    _ = ctx;
    return nvdrv.gpu_to_cpu(gpu);
}

fn gpu_to_cpu_range(ctx: usize, gpu: u64, size: u64) ?u64 {
    _ = ctx;
    const first = if (nvdrv.gpu_to_cpu(gpu)) |value| value else return null;
    if (size <= 1) {
        return first;
    }
    const first_step: u64 = 4096 - (gpu & 4095);
    for (0..size / 4096 + 1) |step| {
        const offset: u64 = first_step + @as(u64, step) * 4096;
        if (offset >= size) {
            break;
        }
        const cpu = if (nvdrv.gpu_to_cpu(gpu + offset)) |value| value else return null;
        if (cpu != first + offset) {
            return null;
        }
    }
    return first;
}

fn is_continuous_range(ctx: usize, gpu: u64, size: u64) bool {
    return gpu_to_cpu_range(ctx, gpu, size) != null;
}

fn read_gpu(ctx: usize, gpu: u64, out: []u8) bool {
    _ = ctx;
    var done: usize = 0;
    for (0..(out.len >> 12) + 2) |_| {
        if (done >= out.len) {
            break;
        }
        const cpu = if (nvdrv.gpu_to_cpu(gpu + done)) |value| value else return false;
        const room = 4096 - ((gpu + done) & 4095);
        const part: usize = @intCast(@min(room, out.len - done));
        if (!kernel.memory.read_bytes(cpu, out[done .. done + part])) {
            return false;
        }
        done = done + part;
    }
    return true;
}

fn write_gpu(ctx: usize, gpu: u64, data: []const u8) void {
    _ = ctx;
    internal_write = true;
    defer internal_write = false;
    var done: usize = 0;
    for (0..(data.len >> 12) + 2) |_| {
        if (done >= data.len) {
            break;
        }
        const cpu = if (nvdrv.gpu_to_cpu(gpu + done)) |value| value else return;
        const room = 4096 - ((gpu + done) & 4095);
        const part: usize = @intCast(@min(room, data.len - done));
        _ = kernel.memory.write_force(cpu, data[done .. done + part]);
        done = done + part;
    }
}

fn update_pages_cached(ctx: usize, cpu_addr: u64, size: u64, delta: i32) void {
    _ = ctx;
    if (delta > 0) {
        kernel.memory.watch_range(cpu_addr, size);
    }
}

fn create_host_image(ctx: usize, base: *image_base.ImageBase) usize {
    _ = ctx;
    const host = @intFromPtr(vk_texture.create_image(&base.info));
    if (surface.is_astc(base.info.format) and !dev.is_optimal_astc_supported()) {
        base.flags = base.flags | image_base.FLAG_CONVERTED | image_base.FLAG_COSTLY_LOAD;
    }
    if (surface.is_bcn(base.info.format) and !dev.is_optimal_bcn_supported()) {
        base.flags = base.flags | image_base.FLAG_CONVERTED | image_base.FLAG_COSTLY_LOAD;
    }
    return host;
}

fn destroy_host_image(ctx: usize, host: usize) void {
    _ = ctx;
    if (host != 0) {
        vk_texture.destroy_image(@ptrFromInt(host));
    }
}

fn create_host_view(ctx: usize, info: *const image_view.ImageViewInfo, view: *const image_view.ImageViewBase, base: *const image_base.ImageBase, host_image: usize) usize {
    _ = ctx;
    _ = view;
    _ = base;
    return @intFromPtr(vk_texture.create_view(info, @ptrFromInt(host_image)));
}

fn destroy_host_view(ctx: usize, host: usize) void {
    _ = ctx;
    if (host != 0) {
        vk_texture.destroy_view(@ptrFromInt(host));
    }
}

fn upload_image(ctx: usize, host: usize, info: *const image_info.ImageInfo, copies: []const types.BufferImageCopy, data: []const u8) void {
    _ = ctx;
    _ = info;
    vk_texture.upload(@ptrFromInt(host), copies, data);
}

fn download_image(ctx: usize, host: usize, info: *const image_info.ImageInfo, copies: []const types.BufferImageCopy, out: []u8) void {
    _ = ctx;
    _ = info;
    vk_texture.download(@ptrFromInt(host), copies, out);
}

fn copy_image(ctx: usize, dst: usize, src: usize, copies: []const types.ImageCopy) void {
    _ = ctx;
    vk_texture.copy_image(@ptrFromInt(dst), @ptrFromInt(src), copies);
}

fn copy_image_convert(ctx: usize, dst: usize, src: usize, dst_info: *const image_info.ImageInfo, src_info: *const image_info.ImageInfo, copies: []const types.ImageCopy) void {
    _ = ctx;
    _ = dst_info;
    _ = src_info;
    vk_texture.copy_image_convert(@ptrFromInt(dst), @ptrFromInt(src), copies);
}

fn finish(ctx: usize) void {
    _ = ctx;
    vk_texture.finish();
}

fn on_cpu_write(page: u64) void {
    if (!ready or internal_write) {
        return;
    }
    lock();
    defer unlock();
    cache.write_memory(page, 4096);
    if (buffers_ready) {
        _ = buffers.on_cpu_write(page, 4096);
    }
}

pub fn start() void {
    dev.init();
    cache = cache_module.TextureCache.init(.{
        .ctx = 0,
        .has_broken_texture_view_formats = false,
        .has_native_bgr = true,
        .gpu_to_cpu = &gpu_to_cpu,
        .gpu_to_cpu_range = &gpu_to_cpu_range,
        .is_continuous_range = &is_continuous_range,
        .read_gpu = &read_gpu,
        .write_gpu = &write_gpu,
        .update_pages_cached = &update_pages_cached,
        .create_host_image = &create_host_image,
        .destroy_host_image = &destroy_host_image,
        .create_host_view = &create_host_view,
        .destroy_host_view = &destroy_host_view,
        .upload_image = &upload_image,
        .download_image = &download_image,
        .copy_image = &copy_image,
        .copy_image_convert = &copy_image_convert,
        .finish = &finish,
    });
    ready = true;
}

pub var buffers: buffer_cache.BufferCache = undefined;
pub var buffers_ready = false;
pub var regs: *const [0x1000]u32 = undefined;
pub var cbuf_address_fn: *const fn (stage: u32, index: u32) u64 = undefined;
pub var draw_indexed = false;

fn bc_read_block(ctx: usize, address: u64, out: []u8) void {
    _ = ctx;
    if (!kernel.memory.read_bytes(address, out)) {
        @memset(out, 0);
    }
}

fn bc_write_block(ctx: usize, address: u64, data: []const u8) void {
    _ = ctx;
    internal_write = true;
    defer internal_write = false;
    _ = kernel.memory.write_force(address, data);
}

fn bc_read_gpu_u64(ctx: usize, gpu: u64) u64 {
    var bytes: [8]u8 = undefined;
    if (!read_gpu(ctx, gpu, &bytes)) {
        return 0;
    }
    return std.mem.readInt(u64, &bytes, .little);
}

fn bc_layout_size(ctx: usize, gpu: u64) u64 {
    _ = ctx;
    return nvdrv.gpu_layout_size(gpu);
}

fn bc_within(ctx: usize, gpu: u64) bool {
    _ = ctx;
    return nvdrv.gpu_to_cpu(gpu) != null;
}

fn bc_max_continuous(ctx: usize, gpu: u64, size: u64) u64 {
    _ = ctx;
    return @min(size, nvdrv.gpu_layout_size(gpu));
}

fn bc_vertex_stream(ctx: usize, index: u32) buffer_cache.VertexStream {
    _ = ctx;
    const r = regs;
    const word = r[0x700 + index * 4];
    return .{
        .address = (@as(u64, r[0x701 + index * 4]) << 32) | r[0x702 + index * 4],
        .limit_address = (@as(u64, r[0x7C0 + index * 2]) << 32) | r[0x7C1 + index * 2],
        .enable = ((word >> 12) & 1) != 0,
        .stride = word & 0xFFF,
    };
}

fn bc_index_state(ctx: usize) buffer_cache.IndexState {
    _ = ctx;
    const r = regs;
    const format = r[0x5F6];
    return .{
        .start_address = (@as(u64, r[0x5F2]) << 32) | r[0x5F3],
        .end_address = (@as(u64, r[0x5F4]) << 32) | r[0x5F5],
        .count = if (draw_indexed) r[0x5F8] else r[0x35E],
        .first = if (draw_indexed) r[0x5F7] else r[0x35D],
        .format_size = if (format == 0) 1 else if (format == 1) 2 else 4,
        .format = format,
        .topology = r[0x586] & 0xFFFF,
    };
}

fn bc_transform_feedback(ctx: usize, index: u32) buffer_cache.TransformFeedbackState {
    _ = ctx;
    _ = index;
    return .{};
}

fn bc_false(ctx: usize) bool {
    _ = ctx;
    return false;
}

fn bc_zero64(ctx: usize) u64 {
    _ = ctx;
    return 0;
}

fn bc_create_buffer(ctx: usize, cpu_addr: u64, size: u64) usize {
    _ = ctx;
    return vk_buffer.create_buffer(cpu_addr, size);
}

fn bc_destroy_buffer(ctx: usize, handle: usize) void {
    _ = ctx;
    vk_buffer.destroy_buffer(handle);
}

fn bc_tick_frame(ctx: usize) void {
    _ = ctx;
    vk_buffer.tick_frame();
}

fn bc_current_tick(ctx: usize) u64 {
    _ = ctx;
    return vk_buffer.current_tick();
}

fn bc_is_free(ctx: usize, tick: u64) bool {
    _ = ctx;
    return vk_buffer.is_free(tick);
}

fn bc_wait(ctx: usize, tick: u64) void {
    _ = ctx;
    vk_buffer.wait(tick);
}

fn bc_finish(ctx: usize) void {
    _ = ctx;
    vk_buffer.finish();
}

fn bc_uniform_alignment(ctx: usize) u32 {
    _ = ctx;
    return vk_buffer.uniform_buffer_alignment();
}

fn bc_storage_alignment(ctx: usize) u32 {
    _ = ctx;
    return vk_buffer.storage_buffer_alignment();
}

fn bc_upload_staging(ctx: usize, size: u64) buffer_cache.Staging {
    _ = ctx;
    return vk_buffer.upload_staging(size);
}

fn bc_download_staging(ctx: usize, size: u64, deferred: bool) buffer_cache.Staging {
    _ = ctx;
    return vk_buffer.download_staging(size, deferred);
}

fn bc_free_deferred(ctx: usize, staging: buffer_cache.Staging) void {
    _ = ctx;
    vk_buffer.free_deferred_staging(staging);
}

fn bc_can_reorder(ctx: usize, handle: usize, copies: []const buffer_cache.BufferCopy) bool {
    _ = ctx;
    _ = handle;
    _ = copies;
    return false;
}

fn bc_barrier(ctx: usize) void {
    _ = ctx;
    vk_buffer.pre_copy_barrier();
}

fn bc_copy_buffer(ctx: usize, dst: usize, src: usize, copies: []const buffer_cache.BufferCopy, barrier: bool, can_reorder: bool) void {
    _ = ctx;
    _ = barrier;
    _ = can_reorder;
    vk_buffer.copy_buffer(dst, src, copies);
}

fn bc_clear_buffer(ctx: usize, handle: usize, offset: u64, size: u64, value: u32) void {
    _ = ctx;
    vk_buffer.clear_buffer(handle, offset, size, value);
}

fn bc_bind_index(ctx: usize, state: buffer_cache.IndexState, handle: usize, offset: u32, size: u32) void {
    _ = ctx;
    vk_buffer.bind_index_buffer(state, handle, offset, size);
}

fn bc_bind_quad(ctx: usize, topology: u32, first: u32, count: u32) void {
    _ = ctx;
    vk_buffer.bind_quad_index_buffer(topology, first, count);
}

fn bc_bind_vertex(ctx: usize, bindings: *const buffer_cache.HostBindings) void {
    _ = ctx;
    vk_buffer.bind_vertex_buffers(bindings);
}

fn bc_bind_feedback(ctx: usize, bindings: *const buffer_cache.HostBindings) void {
    _ = ctx;
    _ = bindings;
}

fn bc_bind_mapped(ctx: usize, stage: u32, binding_index: u32, size: u32) []u8 {
    _ = ctx;
    return vk_buffer.bind_mapped_uniform_buffer(stage, binding_index, size);
}

fn bc_bind_uniform(ctx: usize, handle: usize, offset: u32, size: u32) void {
    _ = ctx;
    vk_buffer.bind_uniform_buffer(handle, offset, size);
}

fn bc_bind_storage(ctx: usize, handle: usize, offset: u32, size: u32, is_written: bool) void {
    _ = ctx;
    vk_buffer.bind_storage_buffer(handle, offset, size, is_written);
}

fn bc_bind_texture(ctx: usize, handle: usize, offset: u32, size: u32, format: u32) void {
    _ = ctx;
    vk_buffer.bind_texture_buffer(handle, offset, size, format);
}

fn bc_cbuf_address(ctx: usize, stage: u32, index: u32) u64 {
    _ = ctx;
    return cbuf_address_fn(stage, index);
}

fn bc_compute_cbuf(ctx: usize, index: u32) ?buffer_cache.ComputeCbuf {
    _ = ctx;
    _ = index;
    return null;
}

fn bc_indirect(ctx: usize) ?buffer_cache.DrawIndirect {
    _ = ctx;
    return null;
}

pub fn start_buffers(cbuf_address: *const fn (stage: u32, index: u32) u64) void {
    cbuf_address_fn = cbuf_address;
    vk_buffer.init();
    buffers.init(.{
        .ctx = 0,
        .read_block = &bc_read_block,
        .write_block = &bc_write_block,
        .gpu_to_cpu = &gpu_to_cpu,
        .read_gpu_u64 = &bc_read_gpu_u64,
        .memory_layout_size = &bc_layout_size,
        .is_within_gpu_address_range = &bc_within,
        .max_continuous_range = &bc_max_continuous,
        .vertex_stream = &bc_vertex_stream,
        .index_state = &bc_index_state,
        .transform_feedback = &bc_transform_feedback,
        .transform_feedback_enabled = &bc_false,
        .create_buffer = &bc_create_buffer,
        .destroy_buffer = &bc_destroy_buffer,
        .tick_frame = &bc_tick_frame,
        .current_tick = &bc_current_tick,
        .is_free = &bc_is_free,
        .wait = &bc_wait,
        .finish = &bc_finish,
        .can_report_memory_usage = &bc_false,
        .device_local_memory = &bc_zero64,
        .device_memory_usage = &bc_zero64,
        .uniform_buffer_alignment = &bc_uniform_alignment,
        .storage_buffer_alignment = &bc_storage_alignment,
        .upload_staging = &bc_upload_staging,
        .download_staging = &bc_download_staging,
        .free_deferred_staging = &bc_free_deferred,
        .can_reorder_upload = &bc_can_reorder,
        .pre_copy_barrier = &bc_barrier,
        .post_copy_barrier = &bc_barrier,
        .copy_buffer = &bc_copy_buffer,
        .clear_buffer = &bc_clear_buffer,
        .bind_index_buffer = &bc_bind_index,
        .bind_quad_index_buffer = &bc_bind_quad,
        .bind_vertex_buffers = &bc_bind_vertex,
        .bind_transform_feedback_buffers = &bc_bind_feedback,
        .bind_mapped_uniform_buffer = &bc_bind_mapped,
        .bind_uniform_buffer = &bc_bind_uniform,
        .bind_storage_buffer = &bc_bind_storage,
        .bind_texture_buffer = &bc_bind_texture,
        .graphics_cbuf_address = &bc_cbuf_address,
        .compute_cbuf = &bc_compute_cbuf,
        .current_draw_indirect = &bc_indirect,
    }, .{ .ctx = 0, .update_pages_cached = &update_pages_cached });
    buffers_ready = true;
}

pub fn hook_cpu_writes() void {
    memory_module.watch_hook = &on_cpu_write;
}

pub fn notify_cpu_write(page: u64) void {
    on_cpu_write(page);
}

test "analyze" {
    std.testing.refAllDecls(@This());
}
