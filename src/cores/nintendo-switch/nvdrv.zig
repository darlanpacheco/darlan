const kernel = @import("kernel.zig");
const ipc = @import("ipc.zig");

pub const OK: u32 = 0;
pub const NOT_IMPLEMENTED: u32 = 1;
pub const BAD_PARAMETER: u32 = 4;
pub const BAD_FD: u32 = 9;
pub const TIMEOUT: u32 = 5;

pub const NVMAP: u32 = 1;
pub const CTRL: u32 = 2;
pub const GPU: u32 = 3;
pub const AS_GPU: u32 = 4;
pub const CTRL_GPU: u32 = 5;
pub const DISP: u32 = 6;
pub const OTHER: u32 = 7;

pub const MAX_FDS: usize = 64;
pub const MAX_MAPS: usize = 256;
pub const MAX_UNKNOWN: usize = 64;

pub const Map = struct {
    used: bool = false,
    size: u32 = 0,
    align_: u32 = 0,
    kind: u8 = 0,
    address: u64 = 0,
    allocated: bool = false,
    flags: u32 = 0,
};

pub const Unknown = struct { device: u32 = 0, command: u32 = 0 };

pub var fds: [MAX_FDS]u32 = @splat(0);
pub var maps: [MAX_MAPS]Map = @splat(.{});
pub var unknown: [MAX_UNKNOWN]Unknown = @splat(.{});
pub var unknown_count: usize = 0;
pub var dbg: [8]u64 = @splat(0);
pub var ioctl_log: [1024][3]u32 = @splat(@splat(0));
pub var ioctl_count: usize = 0;
fn a64ring_stop() void {
    @import("cpu/x86_64/a64.zig").ring_on = false;
}
pub var chain_at: usize = 0xFFFFFFFF;
pub var ring_start_at: usize = 0xFFFFFFFF;
pub var chain: [24]u64 = @splat(0);
pub var ioctl_trace: [1024]usize = @splat(0);
pub var fence_log: [64][4]u32 = @splat(@splat(0));
pub var fence_count: usize = 0;

pub const MAX_MAPPINGS: usize = 4096;
pub const SMALL_START: u64 = 0x04000000;
pub const BIG_START: u64 = 0x400000000;
pub const VA_END: u64 = 0x2000000000;
pub var big_page_size: u32 = 0x10000;
pub const Mapping = struct { used: bool = false, gpu: u64 = 0, size: u64 = 0, cpu: u64 = 0 };
pub var mappings: [MAX_MAPPINGS]Mapping = @splat(.{});
var small_next: u64 = SMALL_START;
var big_next: u64 = BIG_START;
pub var syncpoint: [64]u32 = @splat(0);
pub var sync_min: [64]u32 = @splat(0);
var event_slots: u32 = 0;
pub var slot_event: [64]u32 = @splat(0);
pub var slot_valid: [64]bool = @splat(false);
pub var slot_due: [64]u64 = @splat(0);
pub var slot_pending: [64]bool = @splat(false);
pub var gpu_channel_syncpoint: u32 = 1;
pub var submits: u64 = 0;
pub var submit_hook: ?*const fn ([]const u64) void = null;

pub const MAX_PENDING: usize = 64;
pub var pending_entries: [MAX_PENDING][30]u64 = @splat(@splat(0));
pub var pending_count: [MAX_PENDING]usize = @splat(0);
pub var pending_increment: [MAX_PENDING]u32 = @splat(0);
pub var pending_due: [MAX_PENDING]u64 = @splat(0);
pub var pending_head: usize = 0;
pub var pending_tail: usize = 0;
pub var slot_threshold: [64]u32 = @splat(0);
pub var slot_id: [64]u32 = @splat(0);
pub var slot_wait: [64]bool = @splat(false);
pub const GPU_LATENCY: u64 = 20000;

fn queue_submit(entries: []const u64, increment: u32) void {
    if (pending_tail - pending_head >= MAX_PENDING) {
        run_one_pending();
    }
    const index = pending_tail % MAX_PENDING;
    for (0..entries.len) |i| {
        pending_entries[index][i] = entries[i];
    }
    pending_count[index] = entries.len;
    pending_increment[index] = increment;
    pending_due[index] = kernel.ticks + GPU_LATENCY;
    pending_tail = pending_tail + 1;
}

fn run_one_pending() void {
    const index = pending_head % MAX_PENDING;
    if (submit_hook) |hook| {
        hook(pending_entries[index][0..pending_count[index]]);
    }
    sync_min[gpu_channel_syncpoint] = sync_min[gpu_channel_syncpoint] + pending_increment[index];
    pending_head = pending_head + 1;
    for (0..64) |slot| {
        if (slot_wait[slot] and sync_min[slot_id[slot]] >= slot_threshold[slot]) {
            slot_wait[slot] = false;
            if (slot_valid[slot]) {
                kernel.events[slot_event[slot]].signaled = true;
            } else {
                slot_pending[slot] = true;
                slot_due[slot] = 0;
            }
        }
    }
}

pub fn run_due_submits() void {
    for (0..MAX_PENDING) |_| {
        if (pending_head >= pending_tail or pending_due[pending_head % MAX_PENDING] > kernel.ticks) {
            break;
        }
        run_one_pending();
    }
}


pub fn gpu_to_cpu(address: u64) ?u64 {
    for (0..MAX_MAPPINGS) |i| {
        if (mappings[i].used and address >= mappings[i].gpu and address < mappings[i].gpu + mappings[i].size) {
            return mappings[i].cpu + (address - mappings[i].gpu);
        }
    }
    return null;
}

fn add_mapping(gpu: u64, size: u64, cpu: u64) void {
    for (0..MAX_MAPPINGS) |i| {
        if (!mappings[i].used) {
            mappings[i] = .{ .used = true, .gpu = gpu, .size = size, .cpu = cpu };
            return;
        }
    }
}

fn remove_mapping(gpu: u64) void {
    for (0..MAX_MAPPINGS) |i| {
        if (mappings[i].used and mappings[i].gpu == gpu) {
            mappings[i].used = false;
        }
    }
}

fn va_allocate(size: u64, page_size: u64) u64 {
    const align_ = if (page_size < 0x1000) 0x1000 else page_size;
    const rounded = (size + align_ - 1) & ~(align_ - 1);
    if (align_ > 0x1000) {
        const start = (big_next + align_ - 1) & ~(align_ - 1);
        big_next = start + rounded;
        return start;
    }
    const start = (small_next + align_ - 1) & ~(align_ - 1);
    small_next = start + rounded;
    return start;
}
var scratch_in: [512]u8 = @splat(0);
var scratch_inline: [512]u8 = @splat(0);
var inline_length: usize = 0;
var scratch_out: [512]u8 = @splat(0);

fn get32(buffer: []const u8, offset: usize) u32 {
    return @as(u32, buffer[offset]) | (@as(u32, buffer[offset + 1]) << 8) | (@as(u32, buffer[offset + 2]) << 16) | (@as(u32, buffer[offset + 3]) << 24);
}

fn put32(buffer: []u8, offset: usize, value: u32) void {
    buffer[offset] = @truncate(value);
    buffer[offset + 1] = @truncate(value >> 8);
    buffer[offset + 2] = @truncate(value >> 16);
    buffer[offset + 3] = @truncate(value >> 24);
}

fn get64(buffer: []const u8, offset: usize) u64 {
    return @as(u64, get32(buffer, offset)) | (@as(u64, get32(buffer, offset + 4)) << 32);
}

fn note_unknown(device: u32, command: u32) void {
    for (0..unknown_count) |i| {
        if (unknown[i].device == device and unknown[i].command == command) {
            return;
        }
    }
    if (unknown_count < MAX_UNKNOWN) {
        unknown[unknown_count] = .{ .device = device, .command = command };
        unknown_count = unknown_count + 1;
    }
}

fn path_matches(path: []const u8, text: []const u8) bool {
    if (path.len < text.len) {
        return false;
    }
    for (0..text.len) |i| {
        if (path[i] != text[i]) {
            return false;
        }
    }
    return path.len == text.len or path[text.len] == 0;
}

fn device_for_path(path: []const u8) u32 {
    if (path_matches(path, "/dev/nvmap")) {
        return NVMAP;
    }
    if (path_matches(path, "/dev/nvhost-ctrl-gpu")) {
        return CTRL_GPU;
    }
    if (path_matches(path, "/dev/nvhost-ctrl")) {
        return CTRL;
    }
    if (path_matches(path, "/dev/nvhost-gpu")) {
        return GPU;
    }
    if (path_matches(path, "/dev/nvhost-as-gpu")) {
        return AS_GPU;
    }
    if (path_matches(path, "/dev/nvdisp-disp0")) {
        return DISP;
    }
    return 0;
}

fn nvmap_ioctl(command: u32, input: []const u8, output: []u8) u32 {
    const nr = command & 0xFF;
    switch (nr) {
        0x01 => {
            for (1..MAX_MAPS) |i| {
                if (!maps[i].used) {
                    maps[i] = .{ .used = true, .size = get32(input, 0) };
                    put32(output, 4, @intCast(i));
                    return OK;
                }
            }
            return BAD_PARAMETER;
        },
        0x03 => {
            const id = get32(input, 0);
            if (id == 0 or id >= MAX_MAPS or !maps[id].used) {
                return BAD_PARAMETER;
            }
            put32(output, 4, id);
            return OK;
        },
        0x04 => {
            const handle = get32(input, 0);
            if (handle == 0 or handle >= MAX_MAPS or !maps[handle].used) {
                return BAD_PARAMETER;
            }
            maps[handle].flags = get32(input, 8);
            maps[handle].align_ = get32(input, 12);
            maps[handle].kind = input[16];
            maps[handle].address = get64(input, 24);
            maps[handle].allocated = true;
            return OK;
        },
        0x05 => {
            const handle = get32(input, 0);
            if (handle == 0 or handle >= MAX_MAPS or !maps[handle].used) {
                return BAD_PARAMETER;
            }
            put64(output, 8, maps[handle].address);
            put32(output, 16, maps[handle].size);
            put32(output, 20, maps[handle].flags);
            maps[handle] = .{};
            return OK;
        },
        0x09 => {
            const handle = get32(input, 0);
            if (handle == 0 or handle >= MAX_MAPS or !maps[handle].used) {
                return BAD_PARAMETER;
            }
            const map = &maps[handle];
            const value: u32 = switch (get32(input, 4)) {
                1 => map.size,
                2 => map.align_,
                3 => @truncate(map.address),
                4 => 0x40000000,
                5 => map.kind,
                6 => 0,
                else => 0,
            };
            put32(output, 8, value);
            return OK;
        },
        0x0E => {
            const handle = get32(input, 4);
            if (handle == 0 or handle >= MAX_MAPS or !maps[handle].used) {
                return BAD_PARAMETER;
            }
            put32(output, 0, handle);
            return OK;
        },
        else => {
            note_unknown(NVMAP, command);
            return NOT_IMPLEMENTED;
        },
    }
}

fn put64(buffer: []u8, offset: usize, value: u64) void {
    put32(buffer, offset, @truncate(value));
    put32(buffer, offset + 4, @truncate(value >> 32));
}

fn ctrl_gpu_ioctl(command: u32, input: []const u8, output: []u8) u32 {
    const nr = command & 0xFF;
    switch (nr) {
        0x01 => put32(output, 0, 1),
        0x02 => {
            const values = [10]u32{ 0x20, 0x20, 0x400, 0x800, 0x20, 0x20, 0xC0, 0x20, 0x40, 0x10 };
            for (0..10) |i| {
                put32(output, i * 4, values[i]);
            }
        },
        0x03, 0x04, 0x07 => {},
        0x05 => {
            put64(output, 0, 0xA0);
            put64(output, 8, 0xDEADBEEF);
            const gc = output[16..];
            put32(gc, 0, 0x120);
            put32(gc, 4, 0xB);
            put32(gc, 8, 0xA1);
            put32(gc, 12, 1);
            put64(gc, 16, 0x40000);
            put64(gc, 24, 0);
            put32(gc, 32, 2);
            put32(gc, 36, 0x20);
            put32(gc, 40, 0x20000);
            put32(gc, 44, 0x20000);
            put32(gc, 48, 0x1B);
            put32(gc, 52, 0x30000);
            put32(gc, 56, 1);
            put32(gc, 60, 0x503);
            put32(gc, 64, 0x503);
            put32(gc, 68, 0x80);
            put32(gc, 72, 0x28);
            put64(gc, 80, 0x55);
            put32(gc, 88, 0x902D);
            put32(gc, 92, 0xB197);
            put32(gc, 96, 0xB1C0);
            put32(gc, 100, 0xB06F);
            put32(gc, 104, 0xA140);
            put32(gc, 108, 0xB0B5);
            put32(gc, 112, 1);
            put32(gc, 120, 2);
            put32(gc, 124, 1);
            put32(gc, 132, 1);
            put32(gc, 136, 0x21D70);
            put64(gc, 144, 0x6230326D67);
        },
        0x06 => {
            if (get32(input, 0) != 0) {
                put32(output, 16, 3);
            }
        },
        0x14 => {
            put32(output, 0, 7);
            put32(output, 4, 1);
        },
        0x15 => put32(output, 0, 100),
        0x1C => put64(output, 0, kernel.now_ns()),
        else => {
            note_unknown(CTRL_GPU, command);
            return NOT_IMPLEMENTED;
        },
    }
    return OK;
}

fn as_gpu_ioctl(command: u32, input: []const u8, output: []u8) u32 {
    const nr = command & 0xFF;
    switch (nr) {
        0x01, 0x03 => {},
        0x09 => {
            const size = get32(input, 8);
            if (size != 0) {
                big_page_size = size;
            }
        },
        0x02 => {
            const pages: u64 = get32(input, 0);
            const page_size: u64 = get32(input, 4);
            if ((get32(input, 8) & 1) == 0) {
                put64(output, 16, va_allocate(pages * page_size, page_size));
            }
        },
        0x05 => remove_mapping(get64(input, 0)),
        0x06 => {
            if ((get32(input, 0) & 0x100) != 0) {
                const base = get64(input, 32);
                const remap_size = get64(input, 24);
                for (0..MAX_MAPPINGS) |i| {
                    if (mappings[i].used and mappings[i].gpu == base and mappings[i].size >= remap_size) {
                        return OK;
                    }
                }
                return BAD_PARAMETER;
            }
            const handle = get32(input, 8);
            if (handle == 0 or handle >= MAX_MAPS or !maps[handle].used) {
                return BAD_PARAMETER;
            }
            const map = &maps[handle];
            const buffer_offset = get64(input, 16);
            var size = get64(input, 24);
            if (size == 0) {
                size = map.size;
            }
            var gpu = get64(input, 32);
            if ((get32(input, 0) & 1) == 0) {
                gpu = va_allocate(size, get32(input, 12));
            }
            add_mapping(gpu, size, map.address + buffer_offset);
            put64(output, 32, gpu);
        },
        0x08 => {
            put64(output, 16, SMALL_START);
            put32(output, 24, 0x1000);
            put64(output, 32, (BIG_START - SMALL_START) / 0x1000);
            put64(output, 40, BIG_START);
            put32(output, 48, big_page_size);
            put64(output, 56, (VA_END - BIG_START) / big_page_size);
        },
        0x14 => {
            for (0..25) |entry| {
                const offset = entry * 20;
                if (offset + 20 > input.len) {
                    break;
                }
                const handle = get32(input, offset + 4);
                const gpu = @as(u64, get32(input, offset + 12)) * 0x20000;
                const size = @as(u64, get32(input, offset + 16)) * 0x20000;
                if (size == 0) {
                    break;
                }
                if (handle == 0) {
                    remove_mapping(gpu);
                } else if (handle < MAX_MAPS and maps[handle].used) {
                    add_mapping(gpu, size, maps[handle].address + @as(u64, get32(input, offset + 8)) * 0x20000);
                }
            }
        },
        else => {
            note_unknown(AS_GPU, command);
            return NOT_IMPLEMENTED;
        },
    }
    return OK;
}

fn gpu_ioctl(command: u32, input: []const u8, output: []u8) u32 {
    const nr = command & 0xFF;
    const group = (command >> 8) & 0xFF;
    if (group == 0) {
        if (nr == 0x03) {
            put32(output, 4, 0);
            return OK;
        }
        note_unknown(GPU, command);
        return NOT_IMPLEMENTED;
    }
    switch (nr) {
        0x01, 0x03, 0x09, 0x0B, 0x0C, 0x0D, 0x1D, 0x14, 0x15 => {},
        0x18, 0x1A => {
            put32(output, 12, gpu_channel_syncpoint);
            put32(output, 16, sync_min[gpu_channel_syncpoint]);
        },
        0x08, 0x1B => {
            submits = submits + 1;
            const flags = get32(input, 12);
            if (fence_count < 64) {
                fence_log[fence_count] = .{ 4, get32(input, 8), @intCast(inline_length), flags };
                fence_count = fence_count + 1;
            }
            const count: usize = @min(get32(input, 8), 30);
            var entries: [30]u64 = undefined;
            for (0..count) |i| {
                if (inline_length != 0) {
                    entries[i] = get64(scratch_inline[0..], i * 8);
                } else {
                    entries[i] = get64(input, 24 + i * 8);
                }
            }
            var increment: u32 = 0;
            if ((flags & 2) != 0) {
                increment = 2;
            }
            if ((flags & 0x100) != 0) {
                increment = increment + get32(input, 20);
            }
            syncpoint[gpu_channel_syncpoint] = syncpoint[gpu_channel_syncpoint] + increment;
            queue_submit(entries[0..count], increment);
            put32(output, 12, 0);
            put32(output, 16, gpu_channel_syncpoint);
            put32(output, 20, syncpoint[gpu_channel_syncpoint]);
            if (fence_count < 64) {
                fence_log[fence_count] = .{ 1, flags, get32(input, 20), syncpoint[gpu_channel_syncpoint] };
                fence_count = fence_count + 1;
            }
        },
        else => {
            note_unknown(GPU, command);
            return NOT_IMPLEMENTED;
        },
    }
    return OK;
}

fn ctrl_ioctl(command: u32, input: []const u8, output: []u8) u32 {
    const nr = command & 0xFF;
    switch (nr) {
        0x1B => return 0x30006,
        0x1C, 0x1F, 0x20, 0x21 => {},
        0x1D, 0x1E => {
            const id = get32(input, 0);
            const threshold = get32(input, 4);
            if (id >= 64) {
                return BAD_PARAMETER;
            }
            if (threshold == 0 or sync_min[id] >= threshold) {
                put32(output, 12, sync_min[id]);
                return OK;
            }
            var slot = get32(input, 12) & 0xFFFF;
            if (nr == 0x1D) {
                slot = event_slots;
                event_slots = event_slots + 1;
                put32(output, 12, slot | (id << 16) | (1 << 28));
            } else {
                put32(output, 12, slot | (id << 28));
            }
            if (fence_count < 64) {
                fence_log[fence_count] = .{ 3, slot, @intFromBool(slot < 64 and slot_valid[slot]), threshold };
                fence_count = fence_count + 1;
            }
            if (slot < 64) {
                slot_wait[slot] = true;
                slot_id[slot] = id;
                slot_threshold[slot] = threshold;
            }
            return TIMEOUT;
        },
        else => {
            note_unknown(CTRL, command);
            return NOT_IMPLEMENTED;
        },
    }
    return OK;
}

fn device_ioctl(device: u32, command: u32, input: []const u8, output: []u8) u32 {
    switch (device) {
        NVMAP => return nvmap_ioctl(command, input, output),
        CTRL_GPU => return ctrl_gpu_ioctl(command, input, output),
        AS_GPU => return as_gpu_ioctl(command, input, output),
        GPU => return gpu_ioctl(command, input, output),
        CTRL => return ctrl_ioctl(command, input, output),
        else => {
            note_unknown(device, command);
            return NOT_IMPLEMENTED;
        },
    }
}

pub fn open(request: *ipc.Request, response: *ipc.Response) void {
    var path: [64]u8 = @splat(0);
    if (request.a_count != 0) {
        const length: usize = @intCast(@min(request.a[0].size, 63));
        _ = kernel.memory.read_bytes(request.a[0].address, path[0..length]);
    }
    const device = device_for_path(&path);
    if (device == 0) {
        note_unknown(OTHER, 0);
        response.push32(0xFFFFFFFF);
        response.push32(2);
        return;
    }
    for (1..MAX_FDS) |i| {
        if (fds[i] == 0) {
            fds[i] = device;
            response.push32(@intCast(i));
            response.push32(OK);
            return;
        }
    }
    response.push32(0xFFFFFFFF);
    response.push32(BAD_PARAMETER);
}

pub fn ioctl(request: *ipc.Request, response: *ipc.Response) void {
    const fd = request.u32_at(request.param(0));
    const command = request.u32_at(request.param(4));
    if (fd == 0 or fd >= MAX_FDS or fds[fd] == 0) {
        response.push32(BAD_FD);
        return;
    }
    dbg = .{ request.a_count, request.b_count, request.c_count, request.x_count, request.a[0].size, request.b[0].size, request.c[0].size, request.x[0].size };
    var in_length: usize = 0;
    var out_length: usize = 0;
    var in_buffer: ipc.Descriptor = .{};
    var out_buffer: ipc.Descriptor = .{};
    if (request.a_count != 0 and request.a[0].size != 0) {
        in_buffer = request.a[0];
    } else if (request.x_count != 0) {
        in_buffer = request.x[0];
    }
    if (request.b_count != 0 and request.b[0].size != 0) {
        out_buffer = request.b[0];
    } else if (request.c_count != 0) {
        out_buffer = request.c[0];
    }
    in_length = @intCast(@min(in_buffer.size, scratch_in.len));
    _ = kernel.memory.read_bytes(in_buffer.address, scratch_in[0..in_length]);
    out_length = @intCast(@min(out_buffer.size, scratch_out.len));
    inline_length = 0;
    if (request.command == 11) {
        var extra: ipc.Descriptor = .{};
        if (request.a_count > 1 and request.a[1].size != 0) {
            extra = request.a[1];
        } else if (request.x_count > 1) {
            extra = request.x[1];
        }
        inline_length = @intCast(@min(extra.size, scratch_inline.len));
        _ = kernel.memory.read_bytes(extra.address, scratch_inline[0..inline_length]);
    }
    @memset(&scratch_out, 0);
    @memcpy(scratch_out[0..in_length], scratch_in[0..in_length]);
    const result = device_ioctl(fds[fd], command, scratch_in[0..], scratch_out[0..]);
    if (ioctl_count == ring_start_at) {
        kernel.hist_on = true;
        const a64m = @import("cpu/x86_64/a64.zig");
        a64m.ring_n = 0;
        a64m.ring_on = true;
    }
    if (ioctl_count == chain_at) {
        kernel.hist_on = false;
        a64ring_stop();
        var fp = kernel.threads[kernel.current].core.x[29];
        for (0..24) |i| {
            chain[i] = kernel.memory.read(fp + 8, 8);
            fp = kernel.memory.read(fp, 8);
        }
    }
    if (ioctl_count < 1024) {
        ioctl_log[ioctl_count] = .{ fds[fd], command, result };
        ioctl_trace[ioctl_count] = kernel.trace_count;
    }
    ioctl_count = ioctl_count + 1;
    if (out_length != 0) {
        _ = kernel.memory.write_bytes(out_buffer.address, scratch_out[0..out_length]);
    }
    if (request.command == 12 and command == 0xC0B04705) {
        var extra: ipc.Descriptor = .{};
        if (request.b_count > 1 and request.b[1].size != 0) {
            extra = request.b[1];
        } else if (request.c_count > 1) {
            extra = request.c[1];
        }
        if (extra.size != 0) {
            _ = kernel.memory.write_bytes(extra.address, scratch_out[16 .. 16 + @min(@as(usize, 0xA0), @as(usize, @intCast(extra.size)))]);
        }
    }
    response.push32(result);
}

pub fn close(request: *ipc.Request, response: *ipc.Response) void {
    const fd = request.u32_at(request.param(0));
    if (fd == 0 or fd >= MAX_FDS or fds[fd] == 0) {
        response.push32(BAD_FD);
        return;
    }
    fds[fd] = 0;
    response.push32(OK);
}

pub fn signal_due_events() void {
    for (0..64) |slot| {
        if (slot_pending[slot] and slot_valid[slot] and kernel.ticks >= slot_due[slot]) {
            slot_pending[slot] = false;
            kernel.events[slot_event[slot]].signaled = true;
        }
    }
}

pub fn advance_to_due_event() bool {
    if (pending_head < pending_tail) {
        const due = pending_due[pending_head % MAX_PENDING];
        if (due > kernel.ticks) {
            kernel.ticks = due;
        }
        run_due_submits();
        signal_due_events();
        return true;
    }
    var best: u64 = 0xFFFFFFFFFFFFFFFF;
    for (0..64) |slot| {
        if (slot_pending[slot] and slot_valid[slot] and slot_due[slot] < best) {
            best = slot_due[slot];
        }
    }
    if (best == 0xFFFFFFFFFFFFFFFF) {
        return false;
    }
    if (best > kernel.ticks) {
        kernel.ticks = best;
    }
    signal_due_events();
    return true;
}
