const kernel = @import("kernel.zig");
const ipc = @import("ipc.zig");
const Event = @import("service_event.zig").Event;

pub const Success: u32 = 0x0;
pub const NotImplemented: u32 = 0x1;
pub const NotSupported: u32 = 0x2;
pub const NotInitialized: u32 = 0x3;
pub const BadParameter: u32 = 0x4;
pub const Timeout: u32 = 0x5;
pub const InsufficientMemory: u32 = 0x6;
pub const InvalidState: u32 = 0x8;
pub const InvalidSize: u32 = 0xA;
pub const BadValue: u32 = 0xB;
pub const AlreadyAllocated: u32 = 0xD;
pub const Busy: u32 = 0xE;
pub const AccessDenied: u32 = 0x30010;
pub const FileOperationFailed: u32 = 0x30003;
pub const ConfigVarNotFound: u32 = 0x30006;

const PAGE_SIZE: u64 = 0x1000;
const INVALID_FD: u32 = 0xFFFFFFFF;

fn align_up(value: u64, alignment: u64) u64 {
    return (value + alignment - 1) / alignment * alignment;
}

fn is_aligned(value: u64, alignment: u64) bool {
    return value % alignment == 0;
}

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

fn put64(buffer: []u8, offset: usize, value: u64) void {
    put32(buffer, offset, @truncate(value));
    put32(buffer, offset + 4, @truncate(value >> 32));
}

pub const MAX_HANDLES: usize = 1024;

pub const Handle = struct {
    used: bool = false,
    id: u32 = 0,
    align_: u64 = 0,
    size: u64 = 0,
    aligned_size: u64 = 0,
    orig_size: u64 = 0,
    dupes: i32 = 1,
    internal_dupes: i32 = 0,
    pins: i64 = 0,
    flags: u32 = 0,
    address: u64 = 0,
    is_shared_mem_mapped: bool = false,
    kind: u8 = 0,
    allocated: bool = false,
    session: u32 = 0,
};

pub var handles: [MAX_HANDLES]Handle = @splat(.{});
var next_handle_id: u32 = 4;

pub fn handle_find(id: u32) ?*Handle {
    if (id == 0) {
        return null;
    }
    for (0..MAX_HANDLES) |i| {
        if (handles[i].used and handles[i].id == id) {
            return &handles[i];
        }
    }
    return null;
}

pub fn handle_address(id: u32) ?u64 {
    const handle = if (handle_find(id)) |found| found else return null;
    return handle.address;
}

fn handle_create(size: u64) ?*Handle {
    if (size == 0) {
        return null;
    }
    for (0..MAX_HANDLES) |i| {
        if (!handles[i].used) {
            handles[i] = .{ .used = true, .id = next_handle_id, .size = size, .aligned_size = size, .orig_size = size };
            next_handle_id = next_handle_id + 4;
            return &handles[i];
        }
    }
    return null;
}

fn handle_alloc(handle: *Handle, flags: u32, align_in: u32, kind: u8, address: u64, session: u32) u32 {
    if (handle.allocated) {
        return AccessDenied;
    }
    handle.flags = flags;
    handle.kind = kind;
    handle.align_ = if (align_in < PAGE_SIZE) PAGE_SIZE else align_in;
    handle.session = session;
    if (address != 0) {
        handle.flags = handle.flags & ~@as(u32, 4);
    }
    handle.size = align_up(handle.size, PAGE_SIZE);
    handle.aligned_size = align_up(handle.size, handle.align_);
    handle.address = address;
    handle.allocated = true;
    return Success;
}

fn handle_duplicate(handle: *Handle, internal: bool) u32 {
    if (!handle.allocated) {
        return BadValue;
    }
    if (internal) {
        handle.internal_dupes = handle.internal_dupes + 1;
    } else {
        handle.dupes = handle.dupes + 1;
    }
    return Success;
}

pub fn handle_pin(id: u32) u64 {
    const handle = if (handle_find(id)) |found| found else return 0;
    handle.pins = handle.pins + 1;
    return handle.address;
}

pub fn handle_unpin(id: u32) void {
    const handle = if (handle_find(id)) |found| found else return;
    handle.pins = handle.pins - 1;
}

const FreeInfo = struct { address: u64, size: u64, was_uncached: bool, can_unlock: bool };

fn handle_free(id: u32, internal: bool) ?FreeInfo {
    const handle = if (handle_find(id)) |found| found else return null;
    if (internal) {
        handle.internal_dupes = handle.internal_dupes - 1;
    } else {
        handle.dupes = handle.dupes - 1;
        if (handle.dupes == 0) {
            handle.pins = 0;
        }
    }
    var info: FreeInfo = .{ .address = handle.address, .size = handle.size, .was_uncached = (handle.flags & 1) != 0, .can_unlock = false };
    if (handle.dupes == 0 and handle.internal_dupes == 0) {
        handle.* = .{};
        info.can_unlock = true;
    }
    return info;
}

fn handles_unmap_all(session: u32) void {
    for (0..MAX_HANDLES) |i| {
        if (handles[i].used and handles[i].session == session and handles[i].dupes > 0) {
            _ = handle_free(handles[i].id, false);
        }
    }
}

pub const SYNCPOINT_COUNT: usize = 192;
const CHANNEL_SYNCPOINT_VIC: u32 = 0xC;
const CHANNEL_SYNCPOINT_NVDEC: u32 = 0x36;
const CHANNEL_SYNCPOINT_NVJPG: u32 = 0x37;

const Syncpoint = struct { min: u32 = 0, max: u32 = 0, interface_managed: bool = false, reserved: bool = false };

var syncpoints: [SYNCPOINT_COUNT]Syncpoint = @splat(.{});
var host_value: [SYNCPOINT_COUNT]u32 = @splat(0);
var syncpoints_ready: bool = false;

const MAX_ACTIONS: usize = 256;
const Action = struct { used: bool = false, syncpoint: u32 = 0, value: u32 = 0, ctrl: u32 = 0, slot: u32 = 0 };
var actions: [MAX_ACTIONS]Action = @splat(.{});

fn sync_reserve(id: u32, client_managed: bool) u32 {
    if (syncpoints[id].reserved) {
        return 0;
    }
    syncpoints[id].reserved = true;
    syncpoints[id].interface_managed = client_managed;
    return id;
}

fn sync_ensure() void {
    if (syncpoints_ready) {
        return;
    }
    syncpoints_ready = true;
    _ = sync_reserve(26, true);
    _ = sync_reserve(27, true);
    _ = sync_reserve(CHANNEL_SYNCPOINT_VIC, false);
    _ = sync_reserve(CHANNEL_SYNCPOINT_NVDEC, false);
    _ = sync_reserve(CHANNEL_SYNCPOINT_NVJPG, false);
}

fn sync_allocate(client_managed: bool) u32 {
    sync_ensure();
    for (1..SYNCPOINT_COUNT) |i| {
        if (!syncpoints[i].reserved) {
            return sync_reserve(@intCast(i), client_managed);
        }
    }
    return 0;
}

fn sync_free(id: u32) void {
    syncpoints[id].reserved = false;
}

fn sync_is_allocated(id: u32) bool {
    return id < SYNCPOINT_COUNT and syncpoints[id].reserved;
}

fn sync_has_expired(id: u32, threshold: u32) bool {
    const syncpoint = syncpoints[id];
    if (!syncpoint.reserved) {
        return false;
    }
    if (syncpoint.interface_managed) {
        return @as(i32, @bitCast(syncpoint.min -% threshold)) >= 0;
    }
    return (syncpoint.max -% threshold) >= (syncpoint.min -% threshold);
}

fn sync_increment_max(id: u32, amount: u32) u32 {
    if (!syncpoints[id].reserved) {
        return 0;
    }
    syncpoints[id].max = syncpoints[id].max +% amount;
    return syncpoints[id].max;
}

fn sync_read_min(id: u32) u32 {
    if (!syncpoints[id].reserved) {
        return 0;
    }
    return syncpoints[id].min;
}

fn sync_update_min(id: u32) u32 {
    if (!syncpoints[id].reserved) {
        return 0;
    }
    syncpoints[id].min = host_value[id];
    return syncpoints[id].min;
}

const Fence = struct { id: i32, value: u32 };

fn sync_fence(id: u32) Fence {
    if (!syncpoints[id].reserved) {
        return .{ .id = 0, .value = 0 };
    }
    return .{ .id = @intCast(id), .value = syncpoints[id].max };
}

fn fence_signalled(fence: Fence) bool {
    if (fence.id < 0 or fence.id >= SYNCPOINT_COUNT) {
        return false;
    }
    return sync_has_expired(@intCast(fence.id), fence.value);
}

pub fn host_increment(id: u32) void {
    if (id >= SYNCPOINT_COUNT) {
        return;
    }
    host_value[id] = host_value[id] +% 1;
    for (0..MAX_ACTIONS) |i| {
        if (actions[i].used and actions[i].syncpoint == id and actions[i].value <= host_value[id]) {
            const action = actions[i];
            actions[i].used = false;
            ctrl_action(action.ctrl, action.slot);
        }
    }
}

fn host_register_action(id: u32, value: u32, ctrl: u32, slot: u32) ?u32 {
    if (host_value[id] >= value) {
        ctrl_action(ctrl, slot);
        return null;
    }
    for (0..MAX_ACTIONS) |i| {
        if (!actions[i].used) {
            actions[i] = .{ .used = true, .syncpoint = id, .value = value, .ctrl = ctrl, .slot = slot };
            return @intCast(i);
        }
    }
    return null;
}

fn host_deregister_action(handle: u32) void {
    if (handle < MAX_ACTIONS) {
        actions[handle].used = false;
    }
}

fn host_wait(id: u32, value: u32) void {
    for (0..MAX_PENDING * 2) |_| {
        if (host_value[id] >= value or pending_head >= pending_tail) {
            return;
        }
        run_one_pending();
    }
}

pub const MAX_SESSIONS: usize = 8;
const Session = struct { active: bool = false, ref_count: u32 = 0 };
var sessions: [MAX_SESSIONS]Session = @splat(.{});

fn session_open() u32 {
    for (0..MAX_SESSIONS) |i| {
        if (sessions[i].active) {
            sessions[i].ref_count = sessions[i].ref_count + 1;
            return @intCast(i);
        }
    }
    for (0..MAX_SESSIONS) |i| {
        if (!sessions[i].active) {
            sessions[i] = .{ .active = true, .ref_count = 1 };
            return @intCast(i);
        }
    }
    return 0;
}

fn session_close(id: u32) void {
    if (id >= MAX_SESSIONS or !sessions[id].active) {
        return;
    }
    sessions[id].ref_count = sessions[id].ref_count - 1;
    if (sessions[id].ref_count > 0) {
        return;
    }
    handles_unmap_all(id);
    sessions[id].active = false;
}

const MAX_RANGES: usize = 4096;

const Allocator = struct {
    start: u32 = 0,
    limit: u32 = 0,
    linear_end: u32 = 0,
    count: usize = 0,
    begin: [MAX_RANGES]u32 = @splat(0),
    end: [MAX_RANGES]u32 = @splat(0),

    fn init(self: *Allocator, start: u32, limit: u32) void {
        self.start = start;
        self.limit = limit;
        self.linear_end = start;
        self.count = 0;
    }

    fn remove(self: *Allocator, virt: u32, size: u32) void {
        const stop = virt +% size;
        var write: usize = 0;
        var tail_begin: u32 = 0;
        var tail_end: u32 = 0;
        var has_tail = false;
        for (0..self.count) |i| {
            const b = self.begin[i];
            const e = self.end[i];
            if (e <= virt or b >= stop) {
                self.begin[write] = b;
                self.end[write] = e;
                write = write + 1;
                continue;
            }
            if (b < virt) {
                self.begin[write] = b;
                self.end[write] = virt;
                write = write + 1;
            }
            if (e > stop) {
                has_tail = true;
                tail_begin = stop;
                tail_end = e;
            }
        }
        if (has_tail and write < MAX_RANGES) {
            self.begin[write] = tail_begin;
            self.end[write] = tail_end;
            write = write + 1;
        }
        self.count = write;
    }

    fn insert(self: *Allocator, virt: u32, size: u32) void {
        if (self.count >= MAX_RANGES) {
            return;
        }
        var index: usize = self.count;
        for (0..self.count) |i| {
            if (self.begin[i] > virt) {
                index = i;
                break;
            }
        }
        var i: usize = self.count;
        for (0..self.count - index) |_| {
            self.begin[i] = self.begin[i - 1];
            self.end[i] = self.end[i - 1];
            i = i - 1;
        }
        self.begin[index] = virt;
        self.end[index] = virt + size;
        self.count = self.count + 1;
    }

    fn overlap_end(self: *Allocator, virt: u32, size: u32) u32 {
        const stop = @as(u64, virt) + size;
        for (0..self.count) |i| {
            if (self.end[i] > virt and self.begin[i] < stop) {
                return self.end[i];
            }
        }
        return 0;
    }

    fn allocate(self: *Allocator, size: u32) u32 {
        var candidate: u32 = self.linear_end;
        var found = false;
        for (0..self.count + 2) |_| {
            if (@as(u64, candidate) + size > self.limit) {
                break;
            }
            const blocked = self.overlap_end(candidate, size);
            if (blocked == 0) {
                found = true;
                break;
            }
            candidate = blocked;
        }
        if (!found) {
            candidate = self.start;
            for (0..self.count + 2) |_| {
                if (@as(u64, candidate) + size > self.limit) {
                    return 0;
                }
                const blocked = self.overlap_end(candidate, size);
                if (blocked == 0) {
                    found = true;
                    break;
                }
                candidate = blocked;
            }
            if (!found) {
                return 0;
            }
        } else {
            self.linear_end = candidate + size;
        }
        self.insert(candidate, size);
        return candidate;
    }

    fn allocate_fixed(self: *Allocator, virt: u32, size: u32) void {
        self.remove(virt, size);
        self.insert(virt, size);
    }

    fn free(self: *Allocator, virt: u32, size: u32) void {
        self.remove(virt, size);
    }
};

pub const MAX_MAPPINGS: usize = 4096;
pub const Mapping = struct { used: bool = false, space: u32 = 0, gpu: u64 = 0, size: u64 = 0, cpu: u64 = 0 };
pub var mappings: [MAX_MAPPINGS]Mapping = @splat(.{});
pub var bound_space: u32 = 0;

pub fn gpu_to_cpu(address: u64) ?u64 {
    for (0..MAX_MAPPINGS) |i| {
        if (mappings[i].used and mappings[i].space == bound_space and address >= mappings[i].gpu and address < mappings[i].gpu + mappings[i].size) {
            return mappings[i].cpu + (address - mappings[i].gpu);
        }
    }
    return null;
}

pub fn gpu_layout_size(address: u64) u64 {
    for (0..MAX_MAPPINGS) |i| {
        if (mappings[i].used and mappings[i].space == bound_space and address >= mappings[i].gpu and address < mappings[i].gpu + mappings[i].size) {
            return mappings[i].gpu + mappings[i].size - address;
        }
    }
    return 0;
}

fn gmmu_unmap(space: u32, gpu: u64, size: u64) void {
    const stop = gpu + size;
    for (0..MAX_MAPPINGS) |i| {
        if (!mappings[i].used or mappings[i].space != space) {
            continue;
        }
        const m = mappings[i];
        const m_stop = m.gpu + m.size;
        if (m_stop <= gpu or m.gpu >= stop) {
            continue;
        }
        mappings[i].used = false;
        if (m.gpu < gpu) {
            gmmu_add(space, m.gpu, gpu - m.gpu, m.cpu);
        }
        if (m_stop > stop) {
            gmmu_add(space, stop, m_stop - stop, m.cpu + (stop - m.gpu));
        }
    }
}

fn gmmu_add(space: u32, gpu: u64, size: u64, cpu: u64) void {
    for (0..MAX_MAPPINGS) |i| {
        if (!mappings[i].used) {
            mappings[i] = .{ .used = true, .space = space, .gpu = gpu, .size = size, .cpu = cpu };
            return;
        }
    }
}

fn gmmu_map(space: u32, gpu: u64, size: u64, cpu: u64) void {
    gmmu_unmap(space, gpu, size);
    gmmu_add(space, gpu, size, cpu);
}

pub const MAX_NV_EVENTS: usize = 64;
const EVENT_AVAILABLE: u32 = 0;
const EVENT_WAITING: u32 = 1;
const EVENT_CANCELLING: u32 = 2;
const EVENT_CANCELLED: u32 = 3;
const EVENT_SIGNALLING: u32 = 4;
const EVENT_SIGNALLED: u32 = 5;

const NvEvent = struct {
    registered: bool = false,
    status: u32 = EVENT_AVAILABLE,
    fails: u32 = 0,
    assigned_syncpt: u32 = 0,
    assigned_value: u32 = 0,
    wait_handle: ?u32 = null,
    kevent: Event = .{},

    fn being_used(self: *const NvEvent) bool {
        return self.status == EVENT_WAITING or self.status == EVENT_CANCELLING or self.status == EVENT_SIGNALLING;
    }
};

const Ctrl = struct { used: bool = false, events: [MAX_NV_EVENTS]NvEvent = @splat(.{}) };
const MAX_CTRL: usize = 4;
var ctrls: [MAX_CTRL]Ctrl = @splat(.{});

fn ctrl_action(ctrl: u32, slot: u32) void {
    const event = &ctrls[ctrl].events[slot];
    const previous = event.status;
    event.status = EVENT_SIGNALLING;
    if (previous == EVENT_WAITING) {
        event.kevent.signal();
    }
    event.status = EVENT_SIGNALLED;
}

const CtrlGpu = struct {
    used: bool = false,
    error_notifier: Event = .{},
    unknown: Event = .{},
    colors: [64][10]u32 = @splat(@splat(0)),
    color_count: usize = 0,
    depths: [64][3]u32 = @splat(@splat(0)),
    depth_count: usize = 0,
};
const MAX_CTRL_GPU: usize = 4;
var ctrl_gpus: [MAX_CTRL_GPU]CtrlGpu = @splat(.{});

const VM_PAGE_SIZE: u32 = 0x1000;
const VM_PAGE_BITS: u5 = 12;
const SUPPORTED_BIG_PAGE_SIZES: u32 = 0x30000;
const DEFAULT_BIG_PAGE_SIZE: u32 = 0x20000;
const VA_START_SHIFT: u6 = 10;
const DEFAULT_VA_SPLIT: u64 = 1 << 34;
const DEFAULT_VA_RANGE: u64 = 1 << 37;

const MAX_ALLOCATIONS: usize = 256;
const MAX_MAPPING_ENTRIES: usize = 2048;
const AllocationEntry = struct { used: bool = false, offset: u64 = 0, size: u64 = 0, page_size: u32 = 0, sparse: bool = false, big_pages: bool = false, mapping_count: usize = 0, mappings: [16]u64 = @splat(0) };
const MappingEntry = struct { used: bool = false, handle: u32 = 0, ptr: u64 = 0, offset: u64 = 0, size: u64 = 0, fixed: bool = false, big_page: bool = false, sparse_alloc: bool = false, from_map_buffer: bool = false };

const AddressSpace = struct {
    used: bool = false,
    initialised: bool = false,
    big_page_size: u32 = DEFAULT_BIG_PAGE_SIZE,
    big_page_size_bits: u6 = 17,
    va_range_start: u64 = @as(u64, DEFAULT_BIG_PAGE_SIZE) << VA_START_SHIFT,
    va_range_split: u64 = DEFAULT_VA_SPLIT,
    va_range_end: u64 = DEFAULT_VA_RANGE,
    small: Allocator = .{},
    big: Allocator = .{},
    allocations: [MAX_ALLOCATIONS]AllocationEntry = @splat(.{}),
    map_entries: [MAX_MAPPING_ENTRIES]MappingEntry = @splat(.{}),
};
const MAX_SPACES: usize = 2;
var spaces: [MAX_SPACES]AddressSpace = @splat(.{});

const CTX_CLASSES = [6]u32{ 0x902D, 0xB197, 0xB1C0, 0xA140, 0xB0B5, 0xB06F };

const GpuChannel = struct {
    used: bool = false,
    syncpoint: u32 = 0,
    sm_int_event: Event = .{},
    sm_pause_event: Event = .{},
    error_event: Event = .{},
    nvmap_fd: u32 = 0,
    user_data: u64 = 0,
    zcull: [24]u8 = @splat(0),
    ctx_allocated: [6]bool = @splat(false),
    ctx_data: [6][16]u8 = @splat(@splat(0)),
    priority: u32 = 0,
    timeslice: u32 = 0,
    initialized: bool = false,
    space: u32 = 0xFFFFFFFF,
    session: u32 = 0,
};
const MAX_CHANNELS: usize = 4;
var channels: [MAX_CHANNELS]GpuChannel = @splat(.{});

const Decoder = struct { used: bool = false, nvmap_fd: u32 = 0, syncpoint: u32 = 0, vic: bool = false, session: u32 = 0 };
const MAX_DECODERS: usize = 8;
var decoders: [MAX_DECODERS]Decoder = @splat(.{});
var syncpoints_accumulated: [MAX_DECODERS]u32 = @splat(0);
var syncpoints_accumulated_count: usize = 0;

const KIND_NONE: u32 = 0;
const KIND_NVMAP: u32 = 1;
const KIND_CTRL: u32 = 2;
const KIND_CTRL_GPU: u32 = 3;
const KIND_AS_GPU: u32 = 4;
const KIND_GPU: u32 = 5;
const KIND_DISP0: u32 = 6;
const KIND_NVDEC: u32 = 7;
const KIND_VIC: u32 = 8;
const KIND_NVJPG: u32 = 9;

const MAX_FDS: usize = 128;
const FileEntry = struct { used: bool = false, kind: u32 = KIND_NONE, instance: u32 = 0, session: u32 = 0 };
var files: [MAX_FDS]FileEntry = @splat(.{});
var next_fd: u32 = 1;

const MAX_PENDING: usize = 64;
const MAX_PENDING_ENTRIES: usize = 512;
const JOB_GPFIFO: u32 = 0;
const JOB_INLINE: u32 = 1;
const JOB_INCREMENT: u32 = 2;
pub var pending_kind: [MAX_PENDING]u32 = @splat(0);
pub var pending_entries: [MAX_PENDING][MAX_PENDING_ENTRIES]u64 = @splat(@splat(0));
pub var pending_words: [MAX_PENDING][16]u32 = @splat(@splat(0));
pub var pending_count: [MAX_PENDING]usize = @splat(0);
pub var pending_syncpoint: [MAX_PENDING]u32 = @splat(0);
pub var pending_due: [MAX_PENDING]u64 = @splat(0);
pub var pending_head: usize = 0;
pub var pending_tail: usize = 0;
pub const GPU_LATENCY: u64 = 20000;
pub var submit_hook: ?*const fn ([]const u64) void = null;
pub var inline_hook: ?*const fn ([]const u32) void = null;

fn queue_job(kind: u32) usize {
    if (pending_tail - pending_head >= MAX_PENDING) {
        run_one_pending();
    }
    const index = pending_tail % MAX_PENDING;
    pending_kind[index] = kind;
    pending_due[index] = kernel.ticks + GPU_LATENCY;
    pending_tail = pending_tail + 1;
    return index;
}

fn push_entries(entries: []const u64) void {
    var offset: usize = 0;
    for (0..entries.len / MAX_PENDING_ENTRIES + 1) |_| {
        if (offset >= entries.len and offset != 0) {
            break;
        }
        const count = @min(MAX_PENDING_ENTRIES, entries.len - offset);
        const index = queue_job(JOB_GPFIFO);
        for (0..count) |i| {
            pending_entries[index][i] = entries[offset + i];
        }
        pending_count[index] = count;
        offset = offset + count;
        if (offset >= entries.len) {
            break;
        }
    }
}

fn push_words(words: []const u32) void {
    const index = queue_job(JOB_INLINE);
    for (0..words.len) |i| {
        pending_words[index][i] = words[i];
    }
    pending_count[index] = words.len;
}

fn push_increments(id: u32, count: u32) void {
    const index = queue_job(JOB_INCREMENT);
    pending_syncpoint[index] = id;
    pending_count[index] = count;
}

fn run_one_pending() void {
    const index = pending_head % MAX_PENDING;
    pending_head = pending_head + 1;
    switch (pending_kind[index]) {
        JOB_GPFIFO => {
            if (submit_hook) |hook| {
                hook(pending_entries[index][0..pending_count[index]]);
            }
        },
        JOB_INLINE => {
            if (inline_hook) |hook| {
                hook(pending_words[index][0..pending_count[index]]);
            }
        },
        else => {
            for (0..pending_count[index]) |_| {
                host_increment(pending_syncpoint[index]);
            }
        },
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

pub fn signal_due_events() void {}

pub fn advance_to_due_event() bool {
    if (pending_head < pending_tail) {
        const due = pending_due[pending_head % MAX_PENDING];
        if (due > kernel.ticks) {
            kernel.ticks = due;
        }
        run_due_submits();
        return true;
    }
    return false;
}

fn command_header(method: u32, count: u32, mode: u32) u32 {
    return method | (count << 16) | (mode << 29);
}

const SUBMISSION_INCREASING: u32 = 1;
const METHOD_SYNCPOINT_PAYLOAD: u32 = 0x1C;
const METHOD_SYNCPOINT_OPERATION: u32 = 0x1D;
const METHOD_WAIT_FOR_IDLE: u32 = 0x1E;

fn fence_action(operation: u32, id: u32) u32 {
    return operation | (id << 8);
}

fn gpu_ioctl_wait_list(fence: Fence) void {
    var words: [4]u32 = undefined;
    words[0] = command_header(METHOD_SYNCPOINT_PAYLOAD, 1, SUBMISSION_INCREASING);
    words[1] = fence.value;
    words[2] = command_header(METHOD_SYNCPOINT_OPERATION, 1, SUBMISSION_INCREASING);
    words[3] = fence_action(0, @intCast(fence.id));
    push_words(&words);
}

fn gpu_ioctl_increment_list(fence: Fence, wfi: bool) void {
    var words: [8]u32 = undefined;
    var count: usize = 0;
    if (wfi) {
        words[count] = command_header(METHOD_WAIT_FOR_IDLE, 1, SUBMISSION_INCREASING);
        words[count + 1] = 0;
        count = count + 2;
    }
    words[count] = command_header(METHOD_SYNCPOINT_PAYLOAD, 1, SUBMISSION_INCREASING);
    words[count + 1] = 0;
    count = count + 2;
    for (0..2) |_| {
        words[count] = command_header(METHOD_SYNCPOINT_OPERATION, 1, SUBMISSION_INCREASING);
        words[count + 1] = fence_action(1, @intCast(fence.id));
        count = count + 2;
    }
    push_words(words[0..count]);
}

const NvArgs = struct {
    input: []const u8,
    in_len: usize,
    inline_input: []const u8,
    output: []u8,
    inline_output: []u8,
    fd: u32,
    command: u32,
    ioctl2: bool,
};

fn cmd_of(command: u32) u32 {
    return command & 0xFF;
}

fn group_of(command: u32) u32 {
    return (command >> 8) & 0xFF;
}

fn nvmap_ioctl(a: *NvArgs, instance: u32) u32 {
    _ = instance;
    const session = files[a.fd].session;
    if (group_of(a.command) != 1) {
        return NotImplemented;
    }
    switch (cmd_of(a.command)) {
        0x1 => {
            const size = get32(a.input, 0);
            const handle = if (handle_create(align_up(size, PAGE_SIZE))) |found| found else return BadValue;
            handle.orig_size = size;
            put32(a.output, 4, handle.id);
            return Success;
        },
        0x3 => {
            const id = get32(a.input, 0);
            if (id == 0) {
                return BadValue;
            }
            const handle = if (handle_find(id)) |found| found else return BadValue;
            const result = handle_duplicate(handle, false);
            if (result != Success) {
                return result;
            }
            put32(a.output, 4, handle.id);
            return Success;
        },
        0x4 => {
            const id = get32(a.input, 0);
            var align_in = get32(a.input, 12);
            if (id == 0) {
                return BadValue;
            }
            if (((align_in -% 1) & align_in) != 0) {
                return BadValue;
            }
            if (align_in < PAGE_SIZE) {
                align_in = @intCast(PAGE_SIZE);
            }
            put32(a.output, 12, align_in);
            const handle = if (handle_find(id)) |found| found else return BadValue;
            if (handle.allocated) {
                return InsufficientMemory;
            }
            return handle_alloc(handle, get32(a.input, 8), align_in, a.input[16], get64(a.input, 24), session);
        },
        0x5 => {
            const id = get32(a.input, 0);
            if (id == 0) {
                return Success;
            }
            if (handle_free(id, false)) |info| {
                put64(a.output, 8, info.address);
                put32(a.output, 16, @truncate(info.size));
                put32(a.output, 20, if (info.was_uncached) 1 else 0);
            }
            return Success;
        },
        0x9 => {
            const id = get32(a.input, 0);
            if (id == 0) {
                return BadValue;
            }
            const handle = if (handle_find(id)) |found| found else return BadValue;
            switch (get32(a.input, 4)) {
                1 => put32(a.output, 8, @truncate(handle.orig_size)),
                2 => put32(a.output, 8, @truncate(handle.align_)),
                3 => put32(a.output, 8, @bitCast(@as(i32, -22))),
                4 => put32(a.output, 8, if (handle.allocated) 0x40000000 else 0),
                5 => put32(a.output, 8, handle.kind),
                6 => put32(a.output, 8, if (handle.is_shared_mem_mapped) 1 else 0),
                else => return BadValue,
            }
            return Success;
        },
        0xE => {
            const id = get32(a.input, 4);
            if (id == 0) {
                return BadValue;
            }
            const handle = if (handle_find(id)) |found| found else return AccessDenied;
            put32(a.output, 0, handle.id);
            return Success;
        },
        else => return NotImplemented,
    }
}

fn ctrl_find_free_event(ctrl: *Ctrl, syncpoint_id: u32) u32 {
    var slot: u32 = MAX_NV_EVENTS;
    var free_slot: u32 = MAX_NV_EVENTS;
    for (0..MAX_NV_EVENTS) |i| {
        const event = &ctrl.events[i];
        if (event.registered) {
            if (!event.being_used()) {
                slot = @intCast(i);
                if (event.assigned_syncpt == syncpoint_id) {
                    return slot;
                }
            }
        } else if (free_slot == MAX_NV_EVENTS) {
            free_slot = @intCast(i);
        }
    }
    if (free_slot < MAX_NV_EVENTS) {
        ctrl_create_event(ctrl, free_slot);
        return free_slot;
    }
    if (slot < MAX_NV_EVENTS) {
        return slot;
    }
    return 0;
}

fn ctrl_create_event(ctrl: *Ctrl, slot: u32) void {
    const event = &ctrl.events[slot];
    event.kevent = .{};
    event.kevent.ensure();
    event.status = EVENT_AVAILABLE;
    event.registered = true;
    event.fails = 0;
    event.assigned_syncpt = 0;
}

fn ctrl_free_event_object(ctrl: *Ctrl, slot: u32) void {
    const event = &ctrl.events[slot];
    event.kevent.destroy();
    event.status = EVENT_AVAILABLE;
    event.registered = false;
}

fn ctrl_free_event(ctrl: *Ctrl, slot: u32) u32 {
    if (slot >= MAX_NV_EVENTS) {
        return BadParameter;
    }
    const event = &ctrl.events[slot];
    if (!event.registered) {
        return Success;
    }
    if (event.being_used()) {
        return Busy;
    }
    ctrl_free_event_object(ctrl, slot);
    return Success;
}

fn ctrl_event_wait(a: *NvArgs, ctrl_index: u32, is_allocation: bool) u32 {
    const ctrl = &ctrls[ctrl_index];
    var must_unmark_fail = !is_allocation;
    const fence_id: i32 = @bitCast(get32(a.input, 0));
    const fence_value = get32(a.input, 4);
    const timeout = get32(a.input, 8);
    var value_raw = get32(a.input, 12);
    const event_id = value_raw;
    sync_ensure();
    var result: u32 = Success;
    var done = false;
    if (fence_id < 0 or fence_id >= SYNCPOINT_COUNT) {
        result = BadParameter;
        done = true;
    }
    const id: u32 = @intCast(if (fence_id < 0) 0 else fence_id);
    if (!done and fence_value == 0) {
        if (sync_is_allocated(id)) {
            value_raw = sync_read_min(id);
        }
        done = true;
    }
    const fence: Fence = .{ .id = fence_id, .value = fence_value };
    if (!done and fence_signalled(fence)) {
        value_raw = sync_read_min(id);
        done = true;
    }
    if (!done) {
        const new_value = sync_update_min(id);
        if (fence_signalled(fence)) {
            value_raw = new_value;
            done = true;
        }
    }
    if (!done) {
        var slot: u32 = undefined;
        if (is_allocation) {
            value_raw = 0;
            slot = ctrl_find_free_event(ctrl, id);
        } else {
            slot = value_raw;
        }
        must_unmark_fail = false;
        if (slot >= MAX_NV_EVENTS) {
            result = BadParameter;
            done = true;
        } else {
            const event = &ctrl.events[slot];
            if (timeout == 0) {
                if (event.fails > 2) {
                    host_wait(id, fence_value);
                    value_raw = fence_value;
                    event.fails = 0;
                    result = Success;
                } else {
                    result = Timeout;
                }
                done = true;
            } else if (!event.registered) {
                result = BadParameter;
                done = true;
            } else if (event.being_used()) {
                result = BadParameter;
                done = true;
            } else if (event.fails > 2) {
                host_wait(id, fence_value);
                value_raw = fence_value;
                event.fails = 0;
                result = Success;
                done = true;
            } else {
                value_raw = 0;
                event.status = EVENT_WAITING;
                event.assigned_syncpt = id;
                event.assigned_value = fence_value;
                if (is_allocation) {
                    value_raw = (id & 0xFFF) << 16;
                    value_raw = value_raw | (1 << 28);
                } else {
                    value_raw = id << 4;
                }
                value_raw = value_raw | slot;
                event.wait_handle = host_register_action(id, fence_value, ctrl_index, slot);
                result = Timeout;
                done = true;
            }
        }
    }
    put32(a.output, 12, value_raw);
    if (must_unmark_fail and event_id < MAX_NV_EVENTS) {
        ctrl.events[event_id].fails = 0;
    }
    return result;
}

fn ctrl_ioctl(a: *NvArgs, instance: u32) u32 {
    const ctrl = &ctrls[instance];
    if (group_of(a.command) != 0) {
        return NotImplemented;
    }
    switch (cmd_of(a.command)) {
        0x1B => return ConfigVarNotFound,
        0x1C => {
            const slot = get32(a.input, 0) & 0xFFFF;
            if (slot >= MAX_NV_EVENTS) {
                return BadParameter;
            }
            const event = &ctrl.events[slot];
            const previous = event.status;
            event.status = EVENT_CANCELLING;
            if (previous == EVENT_WAITING) {
                if (event.wait_handle) |handle| {
                    host_deregister_action(handle);
                }
                _ = sync_update_min(event.assigned_syncpt);
                event.wait_handle = null;
            }
            event.fails = event.fails + 1;
            event.status = EVENT_CANCELLED;
            event.kevent.clear();
            return Success;
        },
        0x1D => return ctrl_event_wait(a, instance, true),
        0x1E => return ctrl_event_wait(a, instance, false),
        0x1F => {
            const slot = get32(a.input, 0);
            if (slot >= MAX_NV_EVENTS) {
                return BadParameter;
            }
            if (ctrl.events[slot].registered) {
                const result = ctrl_free_event(ctrl, slot);
                if (result != Success) {
                    return result;
                }
            }
            ctrl_create_event(ctrl, slot);
            return Success;
        },
        0x20 => return ctrl_free_event(ctrl, get32(a.input, 0) & 0xFF),
        0x21 => {
            var mask = get64(a.input, 0);
            for (0..64) |bit| {
                if (mask == 0) {
                    break;
                }
                if ((mask >> @as(u6, @intCast(bit))) & 1 != 0) {
                    mask = mask & ~(@as(u64, 1) << @as(u6, @intCast(bit)));
                    const result = ctrl_free_event(ctrl, @intCast(bit));
                    if (result != Success) {
                        return result;
                    }
                }
            }
            return Success;
        },
        else => return NotImplemented,
    }
}

fn ctrl_query_event(instance: u32, event_id: u32) ?*Event {
    const ctrl = &ctrls[instance];
    const allocated = ((event_id >> 28) & 1) != 0;
    const slot: u32 = if (allocated) event_id & 0xF else event_id & 0xFFFF;
    if (slot >= MAX_NV_EVENTS) {
        return null;
    }
    const syncpoint_id: u32 = if (allocated) (event_id >> 16) & 0xFFF else event_id >> 4;
    const event = &ctrl.events[slot];
    if (event.registered and event.assigned_syncpt == syncpoint_id) {
        return &event.kevent;
    }
    return null;
}

fn write_characteristics(gc: []u8) void {
    @memset(gc, 0);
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
    put32(gc, 76, 0);
    put64(gc, 80, 0x55);
    put32(gc, 88, 0x902D);
    put32(gc, 92, 0xB197);
    put32(gc, 96, 0xB1C0);
    put32(gc, 100, 0xB06F);
    put32(gc, 104, 0xA140);
    put32(gc, 108, 0xB0B5);
    put32(gc, 112, 1);
    put32(gc, 116, 0);
    put32(gc, 120, 2);
    put32(gc, 124, 1);
    put32(gc, 128, 0);
    put32(gc, 132, 1);
    put32(gc, 136, 0x21D70);
    put32(gc, 140, 0);
    put64(gc, 144, 0x6230326D67);
    put64(gc, 152, 0);
}

fn ctrl_gpu_ioctl(a: *NvArgs, instance: u32) u32 {
    const device = &ctrl_gpus[instance];
    if (group_of(a.command) != 'G') {
        return NotImplemented;
    }
    switch (cmd_of(a.command)) {
        0x1 => {
            put32(a.output, 0, 1);
            return Success;
        },
        0x2 => {
            const values = [10]u32{ 0x20, 0x20, 0x400, 0x800, 0x20, 0x20, 0xC0, 0x20, 0x40, 0x10 };
            for (0..10) |i| {
                put32(a.output, i * 4, values[i]);
            }
            return Success;
        },
        0x3 => {
            const kind = get32(a.input, 40);
            if (kind > 2) {
                return BadParameter;
            }
            if (kind == 1) {
                var entry: [10]u32 = undefined;
                for (0..8) |i| {
                    entry[i] = get32(a.input, i * 4);
                }
                entry[8] = get32(a.input, 36);
                entry[9] = 1;
                for (0..device.color_count) |i| {
                    var same = device.colors[i][8] == entry[8];
                    for (0..8) |k| {
                        if (device.colors[i][k] != entry[k]) {
                            same = false;
                        }
                    }
                    if (same) {
                        device.colors[i][9] = device.colors[i][9] + 1;
                        return Success;
                    }
                }
                if (device.color_count < 64) {
                    device.colors[device.color_count] = entry;
                    device.color_count = device.color_count + 1;
                }
            } else if (kind == 2) {
                const depth = get32(a.input, 32);
                const format = get32(a.input, 36);
                for (0..device.depth_count) |i| {
                    if (device.depths[i][0] == depth and device.depths[i][1] == format) {
                        device.depths[i][2] = device.depths[i][2] + 1;
                        return Success;
                    }
                }
                if (device.depth_count < 64) {
                    device.depths[device.depth_count] = .{ depth, format, 1 };
                    device.depth_count = device.depth_count + 1;
                }
            }
            return Success;
        },
        0x4 => {
            const kind = get32(a.input, 52);
            if (kind > 2) {
                return BadParameter;
            }
            const index = get32(a.input, 56);
            if (kind == 1) {
                if (index >= device.color_count) {
                    return BadParameter;
                }
                const entry = device.colors[index];
                for (0..8) |i| {
                    put32(a.output, i * 4, entry[i]);
                }
                put32(a.output, 32, 0);
                put32(a.output, 36, entry[9]);
                put32(a.output, 40, entry[8]);
                put32(a.output, 56, @intCast(device.color_count));
            } else if (kind == 2) {
                if (index >= device.depth_count) {
                    return BadParameter;
                }
                const entry = device.depths[index];
                for (0..8) |i| {
                    put32(a.output, i * 4, 0);
                }
                put32(a.output, 32, entry[0]);
                put32(a.output, 36, entry[2]);
                put32(a.output, 40, entry[1]);
                put32(a.output, 56, @intCast(device.depth_count));
            }
            return Success;
        },
        0x5 => {
            write_characteristics(a.output[16..][0..0xA0]);
            put64(a.output, 0, 0xA0);
            put64(a.output, 8, 0xDEADBEEF);
            if (a.inline_output.len >= 0xA0) {
                write_characteristics(a.inline_output[0..0xA0]);
            }
            return Success;
        },
        0x6 => {
            if (get32(a.input, 0) != 0) {
                put32(a.output, 16, 3);
            }
            if (a.inline_output.len >= 4) {
                put32(a.inline_output, 0, get32(a.output, 16));
            }
            return Success;
        },
        0x7 => return Success,
        0x14 => {
            put32(a.output, 0, 7);
            put32(a.output, 4, 1);
            return Success;
        },
        0x15 => {
            put32(a.output, 0, 100);
            return Success;
        },
        0x1C => {
            put64(a.output, 0, kernel.now_ns());
            return Success;
        },
        else => return NotImplemented,
    }
}

fn ctrl_gpu_query_event(instance: u32, event_id: u32) ?*Event {
    switch (event_id) {
        1 => return &ctrl_gpus[instance].error_notifier,
        2 => return &ctrl_gpus[instance].unknown,
        else => return null,
    }
}

fn space_alloc_as_ex(space: *AddressSpace, a: *NvArgs) u32 {
    if (space.initialised) {
        return InvalidState;
    }
    const big_page_size = get32(a.input, 8);
    if (big_page_size != 0) {
        if ((big_page_size & (big_page_size -% 1)) != 0) {
            return BadValue;
        }
        if ((big_page_size & SUPPORTED_BIG_PAGE_SIZES) == 0) {
            return BadValue;
        }
        space.big_page_size = big_page_size;
        space.big_page_size_bits = @intCast(@ctz(big_page_size));
        space.va_range_start = @as(u64, big_page_size) << VA_START_SHIFT;
    }
    const range_start = get64(a.input, 16);
    if (range_start != 0) {
        space.va_range_start = range_start;
        space.va_range_split = get64(a.input, 32);
        space.va_range_end = get64(a.input, 24);
    }
    const start_pages: u32 = @intCast(space.va_range_start >> VM_PAGE_BITS);
    const end_pages: u32 = @intCast(space.va_range_split >> VM_PAGE_BITS);
    space.small.init(start_pages, end_pages);
    const start_big: u32 = @intCast(space.va_range_split >> space.big_page_size_bits);
    const end_big: u32 = @intCast((space.va_range_end - space.va_range_split) >> space.big_page_size_bits);
    space.big.init(start_big, end_big);
    space.initialised = true;
    return Success;
}

fn space_find_allocation(space: *AddressSpace, offset: u64, size: u64) ?*AllocationEntry {
    for (0..MAX_ALLOCATIONS) |i| {
        const entry = &space.allocations[i];
        if (entry.used and offset >= entry.offset and (offset - entry.offset) + size <= entry.size) {
            return entry;
        }
    }
    return null;
}

fn space_find_mapping(space: *AddressSpace, offset: u64) ?*MappingEntry {
    for (0..MAX_MAPPING_ENTRIES) |i| {
        if (space.map_entries[i].used and space.map_entries[i].offset == offset) {
            return &space.map_entries[i];
        }
    }
    return null;
}

fn space_new_mapping(space: *AddressSpace, entry: MappingEntry) void {
    if (space_find_mapping(space, entry.offset)) |existing| {
        existing.* = entry;
        return;
    }
    for (0..MAX_MAPPING_ENTRIES) |i| {
        if (!space.map_entries[i].used) {
            space.map_entries[i] = entry;
            return;
        }
    }
}

fn space_free_mapping(space_index: u32, space: *AddressSpace, offset: u64) bool {
    const mapping = if (space_find_mapping(space, offset)) |found| found else return false;
    const copy = mapping.*;
    if (!copy.fixed) {
        const allocator = if (copy.big_page) &space.big else &space.small;
        const bits: u6 = if (copy.big_page) space.big_page_size_bits else VM_PAGE_BITS;
        const page_size: u64 = if (copy.big_page) space.big_page_size else VM_PAGE_SIZE;
        const aligned_size = align_up(copy.size, page_size);
        allocator.free(@intCast(copy.offset >> bits), @intCast(aligned_size >> bits));
    }
    handle_unpin(copy.handle);
    gmmu_unmap(space_index, offset, copy.size);
    mapping.used = false;
    return true;
}

fn as_gpu_ioctl(a: *NvArgs, instance: u32) u32 {
    const space = &spaces[instance];
    if (group_of(a.command) != 'A') {
        return NotImplemented;
    }
    switch (cmd_of(a.command)) {
        0x1 => {
            const channel_fd = get32(a.input, 0);
            if (channel_fd >= MAX_FDS or !files[channel_fd].used or files[channel_fd].kind != KIND_GPU) {
                return BadParameter;
            }
            channels[files[channel_fd].instance].space = instance;
            bound_space = instance;
            return Success;
        },
        0x2 => {
            if (!space.initialised) {
                return BadValue;
            }
            const pages = get32(a.input, 0);
            const page_size = get32(a.input, 4);
            const flags = get32(a.input, 8);
            if (page_size != VM_PAGE_SIZE and page_size != space.big_page_size) {
                return BadValue;
            }
            if (page_size != space.big_page_size and (flags & 2) != 0) {
                return NotImplemented;
            }
            const big = page_size != VM_PAGE_SIZE;
            const bits: u6 = if (big) space.big_page_size_bits else VM_PAGE_BITS;
            const allocator = if (big) &space.big else &space.small;
            var offset = get64(a.input, 16);
            if ((flags & 1) != 0) {
                allocator.allocate_fixed(@intCast(offset >> bits), pages);
            } else {
                offset = @as(u64, allocator.allocate(pages)) << bits;
                if (offset == 0) {
                    return InsufficientMemory;
                }
            }
            put64(a.output, 16, offset);
            const size = @as(u64, pages) * page_size;
            for (0..MAX_ALLOCATIONS) |i| {
                if (!space.allocations[i].used) {
                    space.allocations[i] = .{ .used = true, .offset = offset, .size = size, .page_size = page_size, .sparse = (flags & 2) != 0, .big_pages = big };
                    break;
                }
            }
            return Success;
        },
        0x3 => {
            if (!space.initialised) {
                return BadValue;
            }
            const offset = get64(a.input, 0);
            const pages = get32(a.input, 8);
            const page_size = get32(a.input, 12);
            for (0..MAX_ALLOCATIONS) |i| {
                const entry = &space.allocations[i];
                if (entry.used and entry.offset == offset) {
                    if (entry.page_size != page_size or entry.size != @as(u64, pages) * page_size) {
                        return BadValue;
                    }
                    for (0..entry.mapping_count) |k| {
                        if (!space_free_mapping(instance, space, entry.mappings[k])) {
                            return BadValue;
                        }
                    }
                    if (entry.sparse) {
                        gmmu_unmap(instance, offset, entry.size);
                    }
                    const allocator = if (page_size == VM_PAGE_SIZE) &space.small else &space.big;
                    const bits: u6 = if (page_size == VM_PAGE_SIZE) VM_PAGE_BITS else space.big_page_size_bits;
                    allocator.free(@intCast(offset >> bits), @intCast(entry.size >> bits));
                    entry.used = false;
                    return Success;
                }
            }
            return BadValue;
        },
        0x5 => {
            const offset = get64(a.input, 0);
            if (space_find_mapping(space, offset)) |mapping| {
                if (mapping.from_map_buffer) {
                    if (!space.initialised) {
                        return BadValue;
                    }
                    const copy = mapping.*;
                    if (!copy.fixed) {
                        const allocator = if (copy.big_page) &space.big else &space.small;
                        const bits: u6 = if (copy.big_page) space.big_page_size_bits else VM_PAGE_BITS;
                        allocator.free(@intCast(copy.offset >> bits), @intCast(copy.size >> bits));
                    }
                    gmmu_unmap(instance, offset, copy.size);
                    handle_unpin(copy.handle);
                    mapping.used = false;
                }
            }
            return Success;
        },
        0x6 => return map_buffer_ex(a, instance, space),
        0x8 => {
            if (!space.initialised) {
                return BadValue;
            }
            put32(a.output, 8, 0x30);
            const small_start: u64 = @as(u64, space.small.start) << VM_PAGE_BITS;
            put64(a.output, 16, small_start);
            put32(a.output, 24, VM_PAGE_SIZE);
            put64(a.output, 32, @as(u64, space.small.limit) - space.small.start);
            const big_start: u64 = @as(u64, space.big.start) << space.big_page_size_bits;
            put64(a.output, 40, big_start);
            put32(a.output, 48, space.big_page_size);
            put64(a.output, 56, @as(u64, space.big.limit) - space.big.start);
            if (a.inline_output.len >= 0x30) {
                put64(a.inline_output, 0, small_start);
                put32(a.inline_output, 8, VM_PAGE_SIZE);
                put64(a.inline_output, 16, @as(u64, space.small.limit) - space.small.start);
                put64(a.inline_output, 24, big_start);
                put32(a.inline_output, 32, space.big_page_size);
                put64(a.inline_output, 40, @as(u64, space.big.limit) - space.big.start);
            }
            return Success;
        },
        0x9 => return space_alloc_as_ex(space, a),
        0x14 => {
            if (!space.initialised) {
                return BadValue;
            }
            const count = a.in_len / 20;
            for (0..count) |i| {
                const base = i * 20;
                const handle_id = get32(a.input, base + 4);
                const handle_offset_big = get32(a.input, base + 8);
                const as_offset_big = get32(a.input, base + 12);
                const big_pages = get32(a.input, base + 16);
                const virtual_address = @as(u64, as_offset_big) << space.big_page_size_bits;
                const size = @as(u64, big_pages) << space.big_page_size_bits;
                const allocation = if (space_find_allocation(space, virtual_address, size)) |found| found else return BadValue;
                if (!allocation.sparse) {
                    return BadValue;
                }
                if (handle_id == 0) {
                    gmmu_unmap(instance, virtual_address, size);
                } else {
                    const handle = if (handle_find(handle_id)) |found| found else return BadValue;
                    const base_address = handle_pin(handle_id);
                    const cpu = base_address + (@as(u64, handle_offset_big) << space.big_page_size_bits);
                    _ = handle;
                    gmmu_map(instance, virtual_address, size, cpu);
                }
            }
            return Success;
        },
        else => return NotImplemented,
    }
}

fn map_buffer_ex(a: *NvArgs, instance: u32, space: *AddressSpace) u32 {
    if (!space.initialised) {
        return BadValue;
    }
    const flags = get32(a.input, 0);
    const kind = get32(a.input, 4);
    _ = kind;
    const handle_id = get32(a.input, 8);
    const buffer_offset: i64 = @bitCast(get64(a.input, 16));
    const mapping_size = get64(a.input, 24);
    const offset_in: i64 = @bitCast(get64(a.input, 32));
    var offset: u64 = @bitCast(offset_in);
    if ((flags & 0x100) != 0) {
        const mapping = if (space_find_mapping(space, offset)) |found| found else return BadValue;
        if (mapping.size < mapping_size) {
            return BadValue;
        }
        const gpu_address = offset +% @as(u64, @bitCast(buffer_offset));
        const device_address = mapping.ptr +% @as(u64, @bitCast(buffer_offset));
        gmmu_map(instance, gpu_address, mapping_size, device_address);
        return Success;
    }
    const handle = if (handle_find(handle_id)) |found| found else return BadValue;
    const device_address = handle_pin(handle_id) +% @as(u64, @bitCast(buffer_offset));
    const size = if (mapping_size != 0) mapping_size else handle.orig_size;
    const big_page = is_aligned(handle.align_, space.big_page_size);
    if ((flags & 1) != 0) {
        const allocation = if (space_find_allocation(space, offset, size)) |found| found else return BadValue;
        const use_big = allocation.big_pages and big_page;
        gmmu_map(instance, offset, size, device_address);
        if (allocation.mapping_count < 16) {
            allocation.mappings[allocation.mapping_count] = offset;
            allocation.mapping_count = allocation.mapping_count + 1;
        }
        space_new_mapping(space, .{ .used = true, .handle = handle_id, .ptr = device_address, .offset = offset, .size = size, .fixed = true, .big_page = use_big, .sparse_alloc = allocation.sparse, .from_map_buffer = true });
    } else {
        const allocator = if (big_page) &space.big else &space.small;
        const page_size: u64 = if (big_page) space.big_page_size else VM_PAGE_SIZE;
        const bits: u6 = if (big_page) space.big_page_size_bits else VM_PAGE_BITS;
        offset = @as(u64, allocator.allocate(@intCast(align_up(size, page_size) >> bits))) << bits;
        if (offset == 0) {
            return InsufficientMemory;
        }
        gmmu_map(instance, offset, align_up(size, page_size), device_address);
        space_new_mapping(space, .{ .used = true, .handle = handle_id, .ptr = device_address, .offset = offset, .size = size, .fixed = false, .big_page = big_page, .sparse_alloc = false, .from_map_buffer = true });
    }
    put64(a.output, 32, offset);
    return Success;
}

fn channel_init(channel: *GpuChannel) void {
    channel.initialized = true;
}

fn gpu_alloc_gpfifo(a: *NvArgs, instance: u32) u32 {
    const channel = &channels[instance];
    if (channel.initialized) {
        return AlreadyAllocated;
    }
    if (channel.space != 0xFFFFFFFF) {
        channel_init(channel);
    }
    const fence = sync_fence(channel.syncpoint);
    put32(a.output, 12, @bitCast(fence.id));
    put32(a.output, 16, fence.value);
    return Success;
}

fn gpu_submit(a: *NvArgs, instance: u32, kickoff: bool, inline_source: bool) u32 {
    const channel = &channels[instance];
    const address = get64(a.input, 0);
    const num_entries = get32(a.input, 8);
    var flags = get32(a.input, 12);
    var fence: Fence = .{ .id = @bitCast(get32(a.input, 16)), .value = get32(a.input, 20) };
    var entries: [MAX_PENDING_ENTRIES * 8]u64 = undefined;
    const available = if (inline_source) a.inline_input.len / 8 else (a.in_len -| 24) / 8;
    if (num_entries > available or num_entries > entries.len) {
        return InvalidSize;
    }
    for (0..num_entries) |i| {
        if (kickoff and !inline_source) {
            entries[i] = kernel.memory.read(address + i * 8, 8);
        } else if (inline_source) {
            entries[i] = get64(a.inline_input, i * 8);
        } else {
            entries[i] = get64(a.input, 24 + i * 8);
        }
    }
    if (!channel.initialized and channel.space != 0xFFFFFFFF) {
        channel_init(channel);
    }
    const fence_wait = (flags & 1) != 0;
    const fence_increment = (flags & 2) != 0;
    const suppress_wfi = (flags & 0x10) != 0;
    const increment_value = (flags & 0x100) != 0;
    if (fence_wait) {
        if (increment_value) {
            return BadParameter;
        }
        if (!fence_signalled(fence)) {
            gpu_ioctl_wait_list(fence);
        }
    }
    fence.id = @intCast(channel.syncpoint);
    const increment: u32 = (if (fence_increment) @as(u32, 2) else 0) + (if (increment_value) fence.value else 0);
    fence.value = sync_increment_max(channel.syncpoint, increment);
    push_entries(entries[0..num_entries]);
    if (fence_increment) {
        gpu_ioctl_increment_list(fence, !suppress_wfi);
    }
    flags = 0;
    put32(a.output, 12, flags);
    put32(a.output, 16, @bitCast(fence.id));
    put32(a.output, 20, fence.value);
    return Success;
}

fn gpu_ioctl(a: *NvArgs, instance: u32) u32 {
    const channel = &channels[instance];
    const group = group_of(a.command);
    if (group == 0) {
        if (cmd_of(a.command) == 0x3) {
            put32(a.output, 4, 0);
            return Success;
        }
        return NotImplemented;
    }
    if (group == 'G') {
        switch (cmd_of(a.command)) {
            0x14 => {
                channel.user_data = get64(a.input, 0);
                return Success;
            },
            0x15 => {
                put64(a.output, 0, channel.user_data);
                return Success;
            },
            else => return NotImplemented,
        }
    }
    if (group != 'H') {
        return NotImplemented;
    }
    switch (cmd_of(a.command)) {
        0x1 => {
            channel.nvmap_fd = get32(a.input, 0);
            return Success;
        },
        0x3 => return Success,
        0x8 => return gpu_submit(a, instance, false, false),
        0x9 => {
            const class_num = get32(a.input, 0);
            var index: usize = 6;
            for (0..6) |i| {
                if (CTX_CLASSES[i] == class_num) {
                    index = i;
                }
            }
            if (get32(a.input, 4) != 0) {
                put32(a.output, 4, 0);
            }
            if (index == 6) {
                return BadParameter;
            }
            if (channel.ctx_allocated[index]) {
                return AlreadyAllocated;
            }
            channel.ctx_allocated[index] = true;
            return Success;
        },
        0xB => {
            for (0..16) |i| {
                channel.zcull[i] = a.input[i];
            }
            return Success;
        },
        0xC => return Success,
        0xD => {
            channel.priority = get32(a.input, 0);
            switch (channel.priority) {
                0x32 => channel.timeslice = 1300,
                0x64 => channel.timeslice = 2600,
                0x96 => channel.timeslice = 5200,
                else => return BadParameter,
            }
            return Success;
        },
        0x18, 0x1A => return gpu_alloc_gpfifo(a, instance),
        0x1B => return gpu_submit(a, instance, true, a.ioctl2),
        0x1D => {
            const timeslice = get32(a.input, 0);
            if (timeslice < 1000 or timeslice > 5000) {
                return BadParameter;
            }
            channel.timeslice = timeslice;
            return Success;
        },
        else => return NotImplemented,
    }
}

fn gpu_query_event(instance: u32, event_id: u32) ?*Event {
    switch (event_id) {
        1 => return &channels[instance].sm_int_event,
        2 => return &channels[instance].sm_pause_event,
        3 => return &channels[instance].error_event,
        else => return null,
    }
}

fn decoder_ioctl(a: *NvArgs, instance: u32) u32 {
    const decoder = &decoders[instance];
    const group = group_of(a.command);
    if (group == 'H' and cmd_of(a.command) == 0x1) {
        decoder.nvmap_fd = get32(a.input, 0);
        return Success;
    }
    if (group != 0) {
        return NotImplemented;
    }
    switch (cmd_of(a.command)) {
        0x01 => return decoder_submit(a, decoder),
        0x02 => {
            put32(a.output, 4, decoder.syncpoint);
            return Success;
        },
        0x03 => {
            put32(a.output, 4, 0);
            return Success;
        },
        0x07 => {
            if (decoder.vic) {
                return NotImplemented;
            }
            return Success;
        },
        0x09 => {
            const count = @min(get32(a.input, 0), (a.in_len -| 12) / 8);
            for (0..count) |i| {
                const base = 12 + i * 8;
                const address = handle_pin(get32(a.input, base));
                put32(a.output, base + 4, @truncate(address));
            }
            return Success;
        },
        0x0A => {
            const count = @min(get32(a.input, 0), (a.in_len -| 12) / 8);
            for (0..count) |i| {
                const base = 12 + i * 8;
                handle_unpin(get32(a.input, base));
                put32(a.output, base, 0);
                put32(a.output, base + 4, 0);
            }
            put32(a.output, 0, 0);
            put32(a.output, 4, 0);
            put32(a.output, 8, 0);
            return Success;
        },
        0x23 => {
            if (decoder.vic) {
                return NotImplemented;
            }
            put32(a.output, 0, 614400000);
            put32(a.output, 4, 0);
            return Success;
        },
        else => return NotImplemented,
    }
}

fn decoder_submit(a: *NvArgs, decoder: *Decoder) u32 {
    const cmd_buffer_count = get32(a.input, 0);
    const relocation_count = get32(a.input, 4);
    const syncpoint_count = get32(a.input, 8);
    const fence_count = get32(a.input, 12);
    var offset: usize = 16 + cmd_buffer_count * 12 + relocation_count * 16 + relocation_count * 4;
    const syncpoint_base = offset;
    offset = offset + syncpoint_count * 20;
    const fence_base = offset;
    if (fence_base + fence_count * 4 > a.in_len) {
        return Success;
    }
    for (0..syncpoint_count) |i| {
        const id = get32(a.input, syncpoint_base + i * 20);
        const increments = get32(a.input, syncpoint_base + i * 20 + 4);
        const threshold = sync_increment_max(id, increments);
        if (i < fence_count) {
            put32(a.output, fence_base + i * 4, threshold);
        }
        push_increments(id, increments);
    }
    _ = decoder;
    return Success;
}

fn disp0_ioctl(a: *NvArgs, instance: u32) u32 {
    _ = a;
    _ = instance;
    return NotImplemented;
}

fn nvjpg_ioctl(a: *NvArgs, instance: u32) u32 {
    _ = instance;
    if (group_of(a.command) == 'H' and cmd_of(a.command) == 0x1) {
        return Success;
    }
    return NotImplemented;
}

fn path_equals(path: []const u8, text: []const u8) bool {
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

fn kind_for_path(path: []const u8) u32 {
    if (path_equals(path, "/dev/nvhost-as-gpu")) {
        return KIND_AS_GPU;
    }
    if (path_equals(path, "/dev/nvhost-gpu")) {
        return KIND_GPU;
    }
    if (path_equals(path, "/dev/nvhost-ctrl-gpu")) {
        return KIND_CTRL_GPU;
    }
    if (path_equals(path, "/dev/nvmap")) {
        return KIND_NVMAP;
    }
    if (path_equals(path, "/dev/nvdisp_disp0")) {
        return KIND_DISP0;
    }
    if (path_equals(path, "/dev/nvhost-ctrl")) {
        return KIND_CTRL;
    }
    if (path_equals(path, "/dev/nvhost-nvdec")) {
        return KIND_NVDEC;
    }
    if (path_equals(path, "/dev/nvhost-nvjpg")) {
        return KIND_NVJPG;
    }
    if (path_equals(path, "/dev/nvhost-vic")) {
        return KIND_VIC;
    }
    return KIND_NONE;
}

fn decoder_syncpoint() u32 {
    if (syncpoints_accumulated_count != 0) {
        syncpoints_accumulated_count = syncpoints_accumulated_count - 1;
        return syncpoints_accumulated[syncpoints_accumulated_count];
    }
    return sync_allocate(false);
}

fn create_instance(kind: u32, session: u32) ?u32 {
    sync_ensure();
    switch (kind) {
        KIND_CTRL => {
            for (0..MAX_CTRL) |i| {
                if (!ctrls[i].used) {
                    ctrls[i] = .{ .used = true };
                    return @intCast(i);
                }
            }
        },
        KIND_CTRL_GPU => {
            for (0..MAX_CTRL_GPU) |i| {
                if (!ctrl_gpus[i].used) {
                    ctrl_gpus[i] = .{ .used = true };
                    return @intCast(i);
                }
            }
        },
        KIND_AS_GPU => {
            for (0..MAX_SPACES) |i| {
                if (!spaces[i].used) {
                    spaces[i] = .{ .used = true };
                    return @intCast(i);
                }
            }
        },
        KIND_GPU => {
            for (0..MAX_CHANNELS) |i| {
                if (!channels[i].used) {
                    channels[i] = .{ .used = true, .session = session };
                    channels[i].syncpoint = sync_allocate(false);
                    return @intCast(i);
                }
            }
        },
        KIND_NVDEC, KIND_VIC => {
            for (0..MAX_DECODERS) |i| {
                if (!decoders[i].used) {
                    decoders[i] = .{ .used = true, .vic = kind == KIND_VIC, .session = session, .syncpoint = decoder_syncpoint() };
                    return @intCast(i);
                }
            }
        },
        else => return 0,
    }
    return null;
}

fn destroy_instance(kind: u32, instance: u32) void {
    switch (kind) {
        KIND_CTRL => {
            for (0..MAX_NV_EVENTS) |i| {
                if (ctrls[instance].events[i].registered) {
                    ctrl_free_event_object(&ctrls[instance], @intCast(i));
                }
            }
            ctrls[instance].used = false;
        },
        KIND_CTRL_GPU => ctrl_gpus[instance].used = false,
        KIND_AS_GPU => spaces[instance].used = false,
        KIND_GPU => {
            sync_free(channels[instance].syncpoint);
            channels[instance].used = false;
        },
        KIND_NVDEC, KIND_VIC => {
            if (syncpoints_accumulated_count < MAX_DECODERS) {
                syncpoints_accumulated[syncpoints_accumulated_count] = decoders[instance].syncpoint;
                syncpoints_accumulated_count = syncpoints_accumulated_count + 1;
            }
            decoders[instance].used = false;
        },
        else => {},
    }
}

var initialized: bool = false;
var session_id: u32 = 0;

const SCRATCH: usize = 0x10000;
var scratch_in: [SCRATCH]u8 = @splat(0);
var scratch_out: [SCRATCH]u8 = @splat(0);
var scratch_inline_in: [SCRATCH]u8 = @splat(0);
var scratch_inline_out: [SCRATCH]u8 = @splat(0);

pub fn initialize(request: *ipc.Request, response: *ipc.Response) void {
    _ = request;
    if (!initialized) {
        session_id = session_open();
        initialized = true;
    }
    response.push32(Success);
}

pub fn open(request: *ipc.Request, response: *ipc.Response) void {
    var path: [64]u8 = @splat(0);
    if (request.a_count != 0) {
        const length: usize = @intCast(@min(request.a[0].size, 63));
        _ = kernel.memory.read_bytes(request.a[0].address, path[0..length]);
    }
    if (!initialized) {
        response.push32(INVALID_FD);
        response.push32(NotInitialized);
        return;
    }
    const kind = kind_for_path(&path);
    if (kind == KIND_NONE) {
        response.push32(INVALID_FD);
        response.push32(FileOperationFailed);
        return;
    }
    const instance = if (create_instance(kind, session_id)) |found| found else {
        response.push32(INVALID_FD);
        response.push32(FileOperationFailed);
        return;
    };
    for (0..MAX_FDS) |_| {
        const fd = next_fd % MAX_FDS;
        next_fd = next_fd + 1;
        if (fd != 0 and !files[fd].used) {
            files[fd] = .{ .used = true, .kind = kind, .instance = instance, .session = session_id };
            response.push32(@intCast(fd));
            response.push32(Success);
            return;
        }
    }
    destroy_instance(kind, instance);
    response.push32(INVALID_FD);
    response.push32(FileOperationFailed);
}

pub fn ioctl(request: *ipc.Request, response: *ipc.Response) void {
    if (!initialized) {
        response.push32(NotInitialized);
        return;
    }
    const fd = request.u32_at(request.param(0));
    const command = request.u32_at(request.param(4));
    if (fd == 0 or fd >= MAX_FDS or !files[fd].used) {
        response.push32(NotImplemented);
        return;
    }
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
    const in_length: usize = @intCast(@min(in_buffer.size, SCRATCH));
    const out_length: usize = @intCast(@min(out_buffer.size, SCRATCH));
    @memset(&scratch_in, 0);
    @memset(&scratch_out, 0);
    @memset(&scratch_inline_in, 0);
    @memset(&scratch_inline_out, 0);
    _ = kernel.memory.read_bytes(in_buffer.address, scratch_in[0..in_length]);
    @memcpy(scratch_out[0..in_length], scratch_in[0..in_length]);
    var inline_in_length: usize = 0;
    if (request.command == 11) {
        var extra: ipc.Descriptor = .{};
        if (request.a_count > 1 and request.a[1].size != 0) {
            extra = request.a[1];
        } else if (request.x_count > 1) {
            extra = request.x[1];
        }
        inline_in_length = @intCast(@min(extra.size, SCRATCH));
        _ = kernel.memory.read_bytes(extra.address, scratch_inline_in[0..inline_in_length]);
    }
    var extra_out: ipc.Descriptor = .{};
    if (request.command == 12) {
        if (request.b_count > 1 and request.b[1].size != 0) {
            extra_out = request.b[1];
        } else if (request.c_count > 1) {
            extra_out = request.c[1];
        }
    }
    const extra_out_length: usize = @intCast(@min(extra_out.size, SCRATCH));
    var args: NvArgs = .{
        .input = &scratch_in,
        .in_len = in_length,
        .inline_input = scratch_inline_in[0..inline_in_length],
        .output = &scratch_out,
        .inline_output = scratch_inline_out[0..extra_out_length],
        .fd = fd,
        .command = command,
        .ioctl2 = request.command == 11,
    };
    const file = files[fd];
    var result: u32 = NotImplemented;
    switch (file.kind) {
        KIND_NVMAP => result = nvmap_ioctl(&args, file.instance),
        KIND_CTRL => result = ctrl_ioctl(&args, file.instance),
        KIND_CTRL_GPU => result = ctrl_gpu_ioctl(&args, file.instance),
        KIND_AS_GPU => result = as_gpu_ioctl(&args, file.instance),
        KIND_GPU => result = gpu_ioctl(&args, file.instance),
        KIND_DISP0 => result = disp0_ioctl(&args, file.instance),
        KIND_NVDEC, KIND_VIC => result = decoder_ioctl(&args, file.instance),
        KIND_NVJPG => result = nvjpg_ioctl(&args, file.instance),
        else => {},
    }
    if (out_length != 0) {
        _ = kernel.memory.write_bytes(out_buffer.address, scratch_out[0..out_length]);
    }
    if (extra_out_length != 0) {
        _ = kernel.memory.write_bytes(extra_out.address, scratch_inline_out[0..extra_out_length]);
    }
    response.push32(result);
}

pub fn close(request: *ipc.Request, response: *ipc.Response) void {
    if (!initialized) {
        response.push32(NotInitialized);
        return;
    }
    const fd = request.u32_at(request.param(0));
    if (fd == 0 or fd >= MAX_FDS or !files[fd].used) {
        response.push32(NotImplemented);
        return;
    }
    destroy_instance(files[fd].kind, files[fd].instance);
    files[fd] = .{};
    response.push32(Success);
}

pub fn query_event(request: *ipc.Request, response: *ipc.Response) void {
    if (!initialized) {
        response.push32(NotInitialized);
        return;
    }
    const fd = request.u32_at(request.param(0));
    const event_id = request.u32_at(request.param(4));
    if (fd == 0 or fd >= MAX_FDS or !files[fd].used) {
        response.push32(NotImplemented);
        return;
    }
    const file = files[fd];
    var found: ?*Event = null;
    switch (file.kind) {
        KIND_CTRL => found = ctrl_query_event(file.instance, event_id),
        KIND_CTRL_GPU => found = ctrl_gpu_query_event(file.instance, event_id),
        KIND_GPU => found = gpu_query_event(file.instance, event_id),
        else => {},
    }
    const event = if (found) |value| value else {
        response.push32(BadParameter);
        return;
    };
    response.add_copy(event.handle());
    response.push32(Success);
}
