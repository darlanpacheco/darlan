// Glue between the faithful texture cache (vc_texture_cache.zig) and this emulator: guest memory,
// GPU address space (nvdrv), CPU write tracking (memory.zig watches) and the Vulkan runtime
// (vc_vk_texture.zig). In Eden this is the rasterizer + GPUMemory + DeviceMemoryManager side.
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
const sync = @import("sync.zig");

pub var cache: cache_module.TextureCache = undefined;

// Eden guards the texture cache with a mutex (TextureCache::mutex). The guest CPU thread reaches the
// cache through the write watch while the GPU thread draws; the owner check makes it re-entrant.
var mutex: sync.Mutex = .{};
var owner: usize = 0;
var depth: u32 = 0;
extern "c" fn pthread_self() usize;

pub fn lock() void {
    const me = pthread_self();
    if (owner == me and depth > 0) {
        depth += 1;
        return;
    }
    mutex.lock();
    owner = me;
    depth = 1;
}

pub fn unlock() void {
    depth -= 1;
    if (depth == 0) {
        owner = 0;
        mutex.unlock();
    }
}
pub var ready = false;

// Writes that come from the cache itself (downloads) must not invalidate the cache.
var internal_write = false;

fn gpu_to_cpu(ctx: usize, gpu: u64) ?u64 {
    _ = ctx;
    return nvdrv.gpu_to_cpu(gpu);
}

// GpuToCpuAddress(addr, size): the CPU address only when the whole range is contiguous in the host view.
fn gpu_to_cpu_range(ctx: usize, gpu: u64, size: u64) ?u64 {
    _ = ctx;
    const first = nvdrv.gpu_to_cpu(gpu) orelse return null;
    if (size <= 1) {
        return first;
    }
    var offset: u64 = 4096 - (gpu & 4095);
    while (offset < size) : (offset += 4096) {
        const cpu = nvdrv.gpu_to_cpu(gpu + offset) orelse return null;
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
    while (done < out.len) {
        const cpu = nvdrv.gpu_to_cpu(gpu + done) orelse return false;
        const room = 4096 - ((gpu + done) & 4095);
        const part: usize = @intCast(@min(room, out.len - done));
        if (!kernel.memory.read_bytes(cpu, out[done .. done + part])) {
            return false;
        }
        done += part;
    }
    return true;
}

fn write_gpu(ctx: usize, gpu: u64, data: []const u8) void {
    _ = ctx;
    internal_write = true;
    defer internal_write = false;
    var done: usize = 0;
    while (done < data.len) {
        const cpu = nvdrv.gpu_to_cpu(gpu + done) orelse return;
        const room = 4096 - ((gpu + done) & 4095);
        const part: usize = @intCast(@min(room, data.len - done));
        _ = kernel.memory.write_force(cpu, data[done .. done + part]);
        done += part;
    }
}

// UpdatePagesCachedCount: arm the write watch of the range. memory.zig watches are one shot per
// page and re-armed by the next call, which RefreshContents/TrackImage make after every upload.
fn update_pages_cached(ctx: usize, cpu_addr: u64, size: u64, delta: i32) void {
    _ = ctx;
    if (delta > 0) {
        kernel.memory.watch_range(cpu_addr, size);
    }
}

fn create_host_image(ctx: usize, base: *image_base.ImageBase) usize {
    _ = ctx;
    return @intFromPtr(vk_texture.create_image(&base.info));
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

// Copies between formats of different type (color <-> depth) are blit/compute passes in Eden
// (ConvertImage); not ported yet, listed in EDEN.md.
fn copy_image_convert(ctx: usize, dst: usize, src: usize, dst_info: *const image_info.ImageInfo, src_info: *const image_info.ImageInfo, copies: []const types.ImageCopy) void {
    _ = ctx;
    _ = dst;
    _ = src;
    _ = dst_info;
    _ = src_info;
    _ = copies;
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

pub fn hook_cpu_writes() void {
    // render.zig owns memory_module.watch_hook while it is the active renderer; once it is replaced
    // this becomes the only hook. Until then render.zig calls on_cpu_write below.
    memory_module.watch_hook = &on_cpu_write;
}

pub fn notify_cpu_write(page: u64) void {
    on_cpu_write(page);
}

test "analyze" {
    std.testing.refAllDecls(@This());
}
