const std = @import("std");
pub const a64 = @import("cpu.zig").a64;
const sync = @import("sync.zig");
const memory_module = @import("memory.zig");
const k_page_table_base = @import("k_page_table_base.zig");
const bm = @import("k_memory_block_manager.zig");
const kb = @import("k_memory_block.zig");
const kt = @import("k_thread.zig");
const ks = @import("k_scheduler.zig");
const kht = @import("k_handle_table.zig");
const ksync = @import("k_synchronization_object.zig");
const karb = @import("k_address_arbiter.zig");
const kcv = @import("k_condition_variable.zig");
const krl = @import("k_resource_limit.zig");
const ksess = @import("k_session.zig");
const kproc = @import("k_process.zig");
const results = @import("svc_results.zig");
const npdm_module = @import("npdm.zig");
const asi = @import("k_address_space_info.zig");
const nso = @import("nso.zig");
const pfs = @import("pfs.zig");

const Memory = memory_module.Memory;

pub const R_SUCCESS: u64 = 0;
pub const R_NOT_IMPLEMENTED: u64 = 0x4201;
pub const R_INVALID_ARGUMENT: u64 = 0x1C01;
pub const R_INVALID_SIZE: u64 = 0xCA01;
pub const R_INVALID_ADDRESS: u64 = 0xCC01;
pub const R_OUT_OF_RESOURCE: u64 = 0xCE01;
pub const R_OUT_OF_MEMORY: u64 = 0xD001;
pub const R_OUT_OF_HANDLES: u64 = 0xD201;
pub const R_INVALID_CURRENT_MEMORY: u64 = 0xD401;
pub const R_INVALID_PRIORITY: u64 = 0xE001;
pub const R_INVALID_CORE_ID: u64 = 0xE201;
pub const R_INVALID_HANDLE: u64 = 0xE401;
pub const R_INVALID_COMBINATION: u64 = 0xE801;
pub const R_TIMED_OUT: u64 = 0xEA01;
pub const R_CANCELLED: u64 = 0xEC01;
pub const R_INVALID_ENUM_VALUE: u64 = 0xF001;
pub const R_NOT_FOUND: u64 = 0xF201;
pub const R_INVALID_STATE: u64 = 0xFA01;
pub const R_NO_SYNC_OBJECT: u64 = 0x7201;

pub const HEAP_BASE: u64 = 0x2000000000;
pub const HEAP_SIZE_LIMIT: u64 = 0x200000000;
pub const ALIAS_BASE: u64 = 0x1000000000;
pub const ALIAS_SIZE: u64 = 0x1000000000;
pub const STACK_BASE: u64 = 0x3000000000;
pub const STACK_REGION_SIZE: u64 = 0x80000000;
pub const TLS_BASE: u64 = 0x7000000000;
pub const CODE_BASE: u64 = 0x8000000;
pub const ASLR_SIZE: u64 = 0x7FF8000000;

pub const CURRENT_THREAD: u32 = 0xFFFF8000;
pub const CURRENT_PROCESS: u32 = 0xFFFF8001;
pub const SYNC_EVENT_BASE: u32 = kt.SYNC_EVENT_BASE;
pub const SYNC_PROCESS: u32 = 448;
pub const NUM_CORES: usize = 4;

pub const MAX_THREADS: usize = 64;
pub const MAX_HANDLES: usize = 4096;
pub const MAX_EVENTS: usize = 256;
pub const MAX_SESSIONS: usize = 128;
pub const TICKS_PER_SECOND: u64 = 19200000;
pub const INSTRUCTIONS_PER_TICK: u64 = 64;

pub const Kind = enum(u8) { none, process, thread, event, session, shared_memory, transfer_memory, resource_limit, writable_event, code_memory, device_address_space, client_session, server_session, client_port, server_port, light_client_session, light_server_session };
pub const Pending = enum(u8) { none, wait_sync, wait_result, sleep, reply_receive, light_receive, light_request };

pub const Thread = struct {
    core: a64.Core = undefined,
    id: u32 = 0,
    handle: u32 = 0,
    tls: u64 = 0,
    pending: Pending = .none,
    handle_closed: bool = false,
    cpu_time: u64 = 0,
    rr_handles: [64]u32 = @splat(0),
    rr_count: u32 = 0,
    rr_message: u64 = 0,
    rr_size: u64 = 0,
    rr_timeout: i64 = 0,
    rr_server: u32 = 0,
    light_reply: [7]u64 = @splat(0),
    executing: bool = false,
};

pub const HandleEntry = struct {
    kind: Kind = .none,
    index: u32 = 0,
};

pub const Event = struct {
    used: bool = false,
    references: u32 = 0,
};

pub const Session = struct {
    used: bool = false,
    service: u32 = 0,
    name: [16]u8 = @splat(0),
    object: u32 = 0,
    table: u32 = NO_TABLE,
};

pub const NO_TABLE: u32 = 0xFFFFFFFF;

pub const TransferMemory = struct {
    used: bool = false,
    address: u64 = 0,
    size: u64 = 0,
    owner_permission: u8 = 0,
    mapped: bool = false,
};

pub const CodeMemory = struct {
    used: bool = false,
    address: u64 = 0,
    size: u64 = 0,
    mapped: bool = false,
    owner_mapped: bool = false,
};

pub const DeviceAddressSpace = struct {
    used: bool = false,
    address: u64 = 0,
    size: u64 = 0,
};

pub const MAX_DEVICE_ADDRESS_SPACES: usize = 16;
pub var device_address_spaces: [MAX_DEVICE_ADDRESS_SPACES]DeviceAddressSpace = @splat(.{});
pub const MAX_TRANSFER_MEMORIES: usize = 64;
pub const MAX_CODE_MEMORIES: usize = 16;
pub var transfer_memories: [MAX_TRANSFER_MEMORIES]TransferMemory = @splat(.{});
pub var code_memories: [MAX_CODE_MEMORIES]CodeMemory = @splat(.{});

pub const TraceEntry = struct {
    number: u32 = 0,
    thread: u32 = 0,
    x0: u64 = 0,
    x1: u64 = 0,
    x2: u64 = 0,
    result: u64 = 0,
};

pub var memory: Memory = undefined;
pub var page_table: k_page_table_base.PageTable = .{};
pub var npdm: npdm_module.Npdm = .{};
pub var threads: [MAX_THREADS]Thread = @splat(.{});
pub var kern: kt.Kernel = .{};
pub var resource_limit: krl.ResourceLimit = .{};
pub var process: kproc.Process = .{};
pub const TOTAL_PHYSICAL_MEMORY: u64 = 0xCD500000;
pub var handle_table: kht.HandleTable = .{};
pub var events: [MAX_EVENTS]Event = @splat(.{});
pub var sessions: [MAX_SESSIONS]Session = @splat(.{});
pub const SHARED_POOL: u64 = 0x4000000000;
pub const MAX_SHARED: usize = 16;
pub const Shared = struct { used: bool = false, base: u64 = 0, size: u64 = 0, owner_permission: u8 = 0, user_permission: u8 = 1 };
pub var shared: [MAX_SHARED]Shared = @splat(.{});
var shared_cursor: u64 = 0;

pub fn shared_create(size: u64) ?u32 {
    const rounded = (size + 0xFFF) & ~@as(u64, 0xFFF);
    for (0..MAX_SHARED) |i| {
        if (!shared[i].used) {
            const base = SHARED_POOL + shared_cursor;
            if (!page_table.map_new(base, rounded, memory_module.PERM_READ | memory_module.PERM_WRITE, memory_module.STATE_SHARED)) {
                return null;
            }
            shared_cursor = shared_cursor + rounded;
            shared[i] = .{ .used = true, .base = base, .size = rounded };
            return handle_add(.shared_memory, @intCast(i));
        }
    }
    return null;
}

fn svc_map_shared_memory(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const address = core.x[1];
    const size = core.x[2];
    const map_perm: u8 = @truncate(core.x[3]);
    if ((address & 0xFFF) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if ((size & 0xFFF) != 0 or size == 0) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    if (address + size <= address) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if (map_perm != 1 and map_perm != 3) {
        core.x[0] = results.INVALID_NEW_MEMORY_PERMISSION;
        return;
    }
    const entry = if (handle_get(handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    if (entry.kind != .shared_memory) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    const block = shared[entry.index];
    if (block.size != size) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    if (map_perm != block.user_permission) {
        core.x[0] = results.INVALID_NEW_MEMORY_PERMISSION;
        return;
    }
    const added = process.add_shared_memory(entry.index);
    if (added != results.SUCCESS) {
        core.x[0] = added;
        return;
    }
    const mapped = page_table.map_page_group(address, block.base, size, kb.STATE_SHARED, map_perm);
    if (mapped != results.SUCCESS) {
        process.remove_shared_memory(entry.index);
    }
    core.x[0] = mapped;
}

fn svc_unmap_shared_memory(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const address = core.x[1];
    const size = core.x[2];
    if ((address & 0xFFF) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if ((size & 0xFFF) != 0 or size == 0) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    if (address + size <= address) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    const entry = if (handle_get(handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    if (entry.kind != .shared_memory) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if (shared[entry.index].size != size) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    const unmapped = page_table.unmap_page_group(address, size, kb.STATE_SHARED);
    if (unmapped == results.SUCCESS) {
        process.remove_shared_memory(entry.index);
    }
    core.x[0] = unmapped;
}

pub var current: usize = 0;
threadlocal var tls_thread: usize = 0;
threadlocal var tls_core: usize = 0;
pub var ticks: u64 = 0;
pub var instruction_remainder: u64 = 0;
pub var heap_size: u64 = 0;
pub var next_thread_id: u32 = 1;
pub var tls_slots: u32 = 0;
pub var stack_cursor: u64 = STACK_BASE;
pub var tls_base: u64 = TLS_BASE;
pub var alias_start: u64 = ALIAS_BASE;
pub var alias_size: u64 = ALIAS_SIZE;
pub var aslr_start: u64 = CODE_BASE;
pub var aslr_size: u64 = ASLR_SIZE;
pub var stack_region_start: u64 = STACK_BASE;
pub var stack_region_size: u64 = STACK_REGION_SIZE;
pub var exited: bool = false;
pub var fatal: bool = false;
pub var unimplemented_svc: u32 = 0;
pub var unimplemented_ipc: bool = false;
pub var last_core: usize = 0;
pub var next_preemption_ns: u64 = 0;
pub var yield_requested: bool = false;
pub var program_id: u64 = 0;
pub var code_end: u64 = 0;
pub var debug_text: [4096]u8 = @splat(0);
pub var debug_length: usize = 0;
pub var trace: [262144]TraceEntry = @splat(.{});
pub var trace_count: usize = 0;
pub var idle_hook: ?*const fn () bool = null;
pub var periodic_hook: ?*const fn () void = null;
pub var ipc_hook: ?*const fn (u32, u64) bool = null;
pub var process_hook: ?*const fn () void = null;

pub var watch_lo: u64 = 0;
pub var watch_hi: u64 = 0;
pub var watch_log: [64][3]u64 = @splat(@splat(0));
pub var watch_count: usize = 0;
pub var hist_on: bool = false;
pub var hist_addr: [8192]u64 = @splat(0);
pub var hist_count: [8192]u32 = @splat(0);
pub var hist_pc: [8192]u64 = @splat(0);
pub var hist_val: [8192]u64 = @splat(0);

fn bus_read(address: u64, size: u32) u64 {
    const value = memory.read(address, size);
    if (hist_on and tls_thread == 0) {
        var slot: usize = @intCast((address >> 2) % 8192);
        for (0..8192) |_| {
            if (hist_addr[slot] == address or hist_addr[slot] == 0) {
                break;
            }
            slot = (slot + 1) % 8192;
        }
        if (hist_addr[slot] == 0) {
            hist_addr[slot] = address;
            hist_pc[slot] = threads[tls_thread].core.pc;
        }
        hist_count[slot] = hist_count[slot] + 1;
        hist_val[slot] = value;
    }
    if (address >= watch_lo and address < watch_hi and watch_count < 64) {
        watch_log[watch_count] = .{ threads[tls_thread].core.pc, address, value };
        watch_count = watch_count + 1;
    }
    if (memory.faulted) {
        threads[tls_thread].core.halted = true;
    }
    return value;
}

pub var wwatch_lo: u64 = 0;
pub var wwatch_hi: u64 = 0;
pub var wwatch_log: [64][4]u64 = @splat(@splat(0));
pub var wwatch_count: usize = 0;

fn bus_write(address: u64, size: u32, value: u64) void {
    memory.write(address, size, value);
    if (address >= wwatch_lo and address < wwatch_hi and wwatch_count < 64) {
        wwatch_log[wwatch_count] = .{ threads[tls_thread].core.pc, address, value, threads[tls_thread].id };
        wwatch_count = wwatch_count + 1;
    }
    if (memory.faulted) {
        threads[tls_thread].core.halted = true;
    }
}

fn bus_read128(address: u64) u128 {
    return memory.read128(address);
}

fn bus_write128(address: u64, value: u128) void {
    memory.write128(address, value);
}

fn bus_cas(address: u64, size: u32, expected: u64, new: u64) u64 {
    return memory.cas(address, size, expected, new);
}

fn bus_cas_pair(address: u64, expected: *const [2]u64, new: *const [2]u64, old: *[2]u64) void {
    memory.cas_pair(address, expected, new, old);
}

const bus: a64.Bus = .{ .read = &bus_read, .write = &bus_write, .read128 = &bus_read128, .write128 = &bus_write128, .svc = &svc_entry, .cas = &bus_cas, .cas_pair = &bus_cas_pair };

pub fn now_ns() u64 {
    return ticks / 12 * 625 + (ticks % 12) * 625 / 12;
}

fn deadline_after(ns: u64) u64 {
    const now = now_ns();
    if (ns > 0xFFFFFFFFFFFFFFFF - now) {
        return 0xFFFFFFFFFFFFFFFF;
    }
    return now + ns;
}

fn align_up(value: u64, alignment: u64) u64 {
    return (value + alignment - 1) & ~(alignment - 1);
}

pub fn handle_add(kind: Kind, index: u32) u32 {
    var handle: u32 = 0;
    if (handle_table.add(&handle, .{ .kind = @backingInt(kind), .index = index }) != results.SUCCESS) {
        return 0;
    }
    return handle;
}

pub fn handle_get(handle: u32) ?HandleEntry {
    if (handle_table.get_object_without_pseudo_handle(handle)) |object| {
        return .{ .kind = @fromBackingInt(@intCast(object.kind)), .index = object.index };
    }
    return null;
}

pub fn handle_close(handle: u32) bool {
    const entry = if (handle_get(handle)) |found| found else return false;
    if (entry.kind == .shared_memory) {
        shared[entry.index].used = false;
    }
    if (entry.kind == .client_session or entry.kind == .light_client_session) {
        ksess.close_client(&kern, entry.index);
        resource_limit.release(krl.SESSION_COUNT_MAX, 1);
    } else if (entry.kind == .server_session or entry.kind == .light_server_session) {
        ksess.close_server(&kern, entry.index);
    } else if (entry.kind == .client_port) {
        ksess.close_client_port(&kern, entry.index);
    } else if (entry.kind == .server_port) {
        ksess.close_server_port(&kern, entry.index);
    }
    if (entry.kind == .device_address_space) {
        device_address_spaces[entry.index].used = false;
    }
    if (entry.kind == .transfer_memory) {
        const object = &transfer_memories[entry.index];
        if (!object.mapped) {
            _ = page_table.unlock_for_transfer_memory(object.address, object.size);
        }
        object.used = false;
        resource_limit.release(krl.TRANSFER_MEMORY_COUNT_MAX, 1);
    } else if (entry.kind == .code_memory) {
        const object = &code_memories[entry.index];
        if (!object.mapped and !object.owner_mapped) {
            _ = page_table.unlock_for_code_memory(object.address, object.size);
        }
        object.used = false;
    }
    if (entry.kind == .session) {
        sessions[entry.index].used = false;
        resource_limit.release(krl.SESSION_COUNT_MAX, 1);
    } else if (entry.kind == .event or entry.kind == .writable_event) {
        events[entry.index].references = events[entry.index].references - 1;
        if (events[entry.index].references == 0) {
            events[entry.index].used = false;
            resource_limit.release(krl.EVENT_COUNT_MAX, 1);
            kern.sync_objects[SYNC_EVENT_BASE + entry.index] = .{};
        }
    } else if (entry.kind == .thread) {
        threads[entry.index].handle_closed = true;
    }
    return handle_table.remove(handle);
}

pub fn event_signal(index: u32) void {
    kern.sync_objects[SYNC_EVENT_BASE + index].signaled = true;
    kern.notify_available_object(SYNC_EVENT_BASE + index);
}

pub fn event_clear(index: u32) void {
    kern.sync_objects[SYNC_EVENT_BASE + index].signaled = false;
}

pub fn event_signaled(index: u32) bool {
    return kern.sync_objects[SYNC_EVENT_BASE + index].signaled;
}

pub fn event_create() ?u32 {
    for (0..MAX_EVENTS) |i| {
        if (!events[i].used) {
            if (!resource_limit.reserve(krl.EVENT_COUNT_MAX, 1)) {
                return null;
            }
            events[i] = .{ .used = true, .references = 1 };
            kern.sync_objects[SYNC_EVENT_BASE + i] = .{ .used = true };
            return @intCast(i);
        }
    }
    return null;
}

fn thread_alloc() ?usize {
    for (0..MAX_THREADS) |i| {
        if (!kern.thread(@intCast(i)).used) {
            return i;
        }
    }
    return null;
}

fn tls_alloc() u64 {
    const slot = tls_slots;
    tls_slots = tls_slots + 1;
    const address = tls_base + @as(u64, slot) * 0x200;
    if ((slot % 8) == 0) {
        _ = page_table.map_new(address, 0x1000, memory_module.PERM_READ | memory_module.PERM_WRITE, memory_module.STATE_THREAD_LOCAL);
    }
    return address;
}

fn thread_create(entry: u64, argument: u64, stack_top: u64, priority: u8, core_id: u32) ?usize {
    const index = if (thread_alloc()) |found| found else return null;
    const t = &threads[index];
    t.* = .{};
    t.core = .{ .bus = &bus };
    t.id = next_thread_id;
    next_thread_id = next_thread_id + 1;
    kern.initialize_thread(@intCast(index), priority, @intCast(core_id & 3), true);
    kern.sync_objects[index] = .{ .used = true };
    t.tls = tls_alloc();
    t.core.tpidrro_el0 = t.tls;
    t.core.pc = entry;
    t.core.sp = stack_top;
    t.core.x[0] = argument;
    t.handle = handle_add(.thread, @intCast(index));
    t.core.x[1] = t.handle;
    return index;
}

fn map_module(data: []const u8, base: u64) ?u64 {
    const header = if (nso.parse(data)) |found| found else return null;
    const size = nso.image_size(&header);
    const image = if (std.heap.page_allocator.alloc(u8, size)) |bytes| bytes else |_| return null;
    if (!nso.load(data, &header, image)) {
        return null;
    }
    const text = header.segments[0];
    const ro = header.segments[1];
    const dat = header.segments[2];
    const text_size = align_up(text.size, 0x1000);
    const ro_start: u64 = ro.memory_offset;
    const ro_size = align_up(ro.size, 0x1000);
    const data_start: u64 = dat.memory_offset;
    const data_size = align_up(@as(u64, dat.size) + header.bss_size, 0x1000);
    const code_perm = memory_module.PERM_READ | memory_module.PERM_EXEC;
    const rw = memory_module.PERM_READ | memory_module.PERM_WRITE;
    if (!page_table.map_new(base + text.memory_offset, text_size, code_perm, memory_module.STATE_CODE)) {
        return null;
    }
    if (ro_size != 0 and !page_table.map_new(base + ro_start, ro_size, memory_module.PERM_READ, memory_module.STATE_CODE)) {
        return null;
    }
    if (data_size != 0 and !page_table.map_new(base + data_start, data_size, rw, memory_module.STATE_CODE_DATA)) {
        return null;
    }
    _ = memory.write_force(base + text.memory_offset, image[text.memory_offset .. text.memory_offset + text.size]);
    _ = memory.write_force(base + ro_start, image[ro_start .. ro_start + ro.size]);
    _ = memory.write_force(base + data_start, image[data_start .. data_start + dat.size]);
    std.heap.page_allocator.free(image);
    return base + align_up(size, 0x1000);
}

fn apply_address_space_layout() void {
    stack_cursor = STACK_BASE;
    tls_base = TLS_BASE;
    alias_start = ALIAS_BASE;
    alias_size = ALIAS_SIZE;
    aslr_start = CODE_BASE;
    aslr_size = ASLR_SIZE;
    stack_region_start = STACK_BASE;
    stack_region_size = STACK_REGION_SIZE;
    if (npdm.address_space == npdm_module.ADDRESS_SPACE_39) {
        return;
    }
    const width: u32 = if (npdm.address_space == npdm_module.ADDRESS_SPACE_36) 36 else 32;
    const code_start = asi.get_address_space_start(width, .map_small);
    const code_size = asi.get_address_space_size(width, .map_small);
    const code_region_end = code_start + code_size;
    const end: u64 = @as(u64, 1) << @intCast(width);
    var alias_bytes = asi.get_address_space_size(width, .alias);
    var heap_bytes = asi.get_address_space_size(width, .heap);
    if (npdm.address_space == npdm_module.ADDRESS_SPACE_32_NO_MAP) {
        heap_bytes = heap_bytes + alias_bytes;
        alias_bytes = 0;
    }
    page_table.address_space_end = end;
    aslr_start = code_start;
    aslr_size = code_size;
    stack_region_start = code_start;
    stack_region_size = code_size;
    tls_base = align_up(code_end, 0x10000) + 0x10000;
    stack_cursor = tls_base + 0x100000;
    alias_start = code_region_end;
    alias_size = alias_bytes;
    page_table.alias_region_start = alias_start;
    page_table.heap_region_start = alias_start + alias_bytes;
    page_table.heap_region_end = page_table.heap_region_start + heap_bytes;
    page_table.current_heap_end = page_table.heap_region_start;
    page_table.max_heap_size = heap_bytes;
}

pub fn boot(exefs: *const pfs.Container) bool {
    memory = Memory.init(std.heap.page_allocator);
    kern.memory = &memory;
    process = .{};
    ksess.reset();
    named_ports = @splat(.{});
    resource_limit = krl.create_for_process(@intCast(TOTAL_PHYSICAL_MEMORY));
    page_table.initialize(&memory, 0, @as(u64, 1) << 39);
    page_table.heap_region_start = HEAP_BASE;
    page_table.heap_region_end = HEAP_BASE + HEAP_SIZE_LIMIT;
    page_table.current_heap_end = HEAP_BASE;
    page_table.max_heap_size = HEAP_SIZE_LIMIT;
    page_table.alias_region_start = ALIAS_BASE;
    a64.jit_module.generation_source = &memory_module.code_generation;
    a64.jit_module.fastmem_base = memory_module.arena;
    const npdm_index = if (exefs.find("main.npdm")) |found| found else return false;
    npdm = if (npdm_module.parse(exefs.bytes(npdm_index))) |found| found else return false;
    program_id = npdm.title_id;
    _ = handle_table.initialize(@intCast(npdm.handle_table_size));
    const modules = [_][]const u8{ "rtld", "main", "subsdk0", "subsdk1", "subsdk2", "subsdk3", "subsdk4", "subsdk5", "subsdk6", "subsdk7", "subsdk8", "subsdk9", "sdk" };
    var next = CODE_BASE;
    for (modules) |name| {
        const index = if (exefs.find(name)) |found| found else continue;
        next = if (map_module(exefs.bytes(index), next)) |end| end else return false;
    }
    code_end = next;
    apply_address_space_layout();
    var stack_size: u64 = align_up(npdm.main_stack_size, 0x1000);
    if (stack_size == 0) {
        stack_size = 0x100000;
    }
    const rw = memory_module.PERM_READ | memory_module.PERM_WRITE;
    if (!page_table.map_new(stack_cursor, stack_size, rw, memory_module.STATE_STACK)) {
        return false;
    }
    const top = stack_cursor + stack_size;
    stack_cursor = top + 0x10000;
    const main_index = if (thread_create(CODE_BASE, 0, top, npdm.main_thread_priority, npdm.main_thread_core)) |found| found else return false;
    threads[main_index].core.x[0] = 0;
    _ = kern.run(@intCast(main_index));
    current = main_index;
    return true;
}

fn trace_add(number: u32, x0: u64, x1: u64, x2: u64, result: u64) void {
    trace[trace_count % trace.len] = .{ .number = number, .thread = threads[current].id, .x0 = x0, .x1 = x1, .x2 = x2, .result = result };
    trace_count = trace_count + 1;
}

fn timeout_to_tick(timeout_ns: i64) i64 {
    if (timeout_ns > 0) {
        const tick: i64 = @bitCast(now_ns() +% @as(u64, @intCast(timeout_ns)) +% 2);
        if (tick <= 0) {
            return std.math.maxInt(i64);
        }
        return tick;
    }
    return timeout_ns;
}

fn block_current(core: *a64.Core, pending: Pending) void {
    threads[current].pending = pending;
    core.halted = true;
    yield_requested = true;
}

fn finish_with(core: *a64.Core, result: u32, pending: Pending) void {
    if (result == kt.BLOCKED) {
        block_current(core, pending);
    } else {
        core.x[0] = result;
    }
}

fn read32(address: u64) u32 {
    return @truncate(memory.read(address, 4));
}

fn write32(address: u64, value: u32) void {
    memory.write(address, 4, value);
}

fn is_kernel_address(address: u64) bool {
    return address >= (@as(u64, 1) << 39);
}

fn thread_object(handle: u32) ?u32 {
    if (handle == CURRENT_THREAD) {
        return @intCast(current);
    }
    const entry = if (handle_get(handle)) |found| found else return null;
    if (entry.kind != .thread) {
        return null;
    }
    return entry.index;
}

fn sync_object_of(handle: u32) ?u32 {
    const entry = if (handle_get(handle)) |found| found else return null;
    switch (entry.kind) {
        .thread => return entry.index,
        .event => return SYNC_EVENT_BASE + entry.index,
        .process => return SYNC_PROCESS,
        .server_session, .light_server_session => return ksess.SYNC_SERVER_SESSION_BASE + entry.index,
        .server_port => return ksess.SYNC_SERVER_PORT_BASE + entry.index,
        else => return null,
    }
}

fn svc_arbitrate_lock(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const address = core.x[1];
    const tag: u32 = @truncate(core.x[2]);
    if (is_kernel_address(address)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if ((address & 3) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    var owner: u32 = kt.NONE;
    if (thread_object(handle)) |found| {
        if (handle != CURRENT_THREAD) {
            owner = found;
        }
    }
    finish_with(core, kcv.wait_for_address(&kern, owner, handle, address, tag), .wait_result);
}

fn svc_arbitrate_unlock(core: *a64.Core) void {
    const address = core.x[0];
    if (is_kernel_address(address)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if ((address & 3) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    core.x[0] = kcv.signal_to_address(&kern, address);
}

fn svc_wait_process_wide_key(core: *a64.Core) void {
    const address = core.x[0];
    const key = core.x[1];
    const tag: u32 = @truncate(core.x[2]);
    const timeout_ns: i64 = @bitCast(core.x[3]);
    if (is_kernel_address(address)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if ((address & 3) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    finish_with(core, kcv.wait(&kern, address, key & ~@as(u64, 3), tag, timeout_to_tick(timeout_ns)), .wait_result);
}

fn cv_owner_of_handle(context: *anyopaque, handle: u32) u32 {
    _ = context;
    if (thread_object(handle)) |found| {
        if (handle != CURRENT_THREAD) {
            return found;
        }
    }
    return kt.NONE;
}

fn svc_signal_process_wide_key(core: *a64.Core) void {
    const key = core.x[0];
    const count: i32 = @bitCast(@as(u32, @truncate(core.x[1])));
    var unused: u8 = 0;
    kcv.signal(&kern, key & ~@as(u64, 3), count, .{ .context = &unused, .lookup = &cv_owner_of_handle });
}

fn svc_wait_synchronization(core: *a64.Core) void {
    const pointer = core.x[1];
    const count: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    const timeout: i64 = @bitCast(core.x[3]);
    if (count < 0 or count > 0x40) {
        core.x[0] = results.OUT_OF_RANGE;
        return;
    }
    var objects: [64]u32 = @splat(0);
    const total: usize = @intCast(count);
    for (0..total) |i| {
        const handle = read32(pointer + i * 4);
        objects[i] = if (sync_object_of(handle)) |found| found else {
            core.x[0] = results.INVALID_HANDLE;
            core.x[1] = 0;
            return;
        };
    }
    var index: i32 = 0;
    const result = ksync.wait(&kern, &index, objects[0..total], timeout_to_tick(timeout));
    if (result == kt.BLOCKED) {
        block_current(core, .wait_sync);
        return;
    }
    core.x[0] = if (result == results.SESSION_CLOSED) results.SUCCESS else result;
    core.x[1] = @as(u32, @bitCast(index));
}

fn svc_cancel_synchronization(core: *a64.Core) void {
    const index = if (thread_object(@truncate(core.x[0]))) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    kern.wait_cancel(index);
    core.x[0] = results.SUCCESS;
}

fn svc_sleep_thread(core: *a64.Core) void {
    const ns: i64 = @bitCast(core.x[0]);
    if (ns > 0) {
        const cur: u32 = @intCast(current);
        _ = kern.sleep(cur, @intCast(timeout_to_tick(ns)));
        if (kern.get_state(cur) == ks.STATE_WAITING) {
            block_current(core, .sleep);
        }
    } else if (ns == 0) {
        kern.scheduler.yield_without_core_migration();
        core.halted = true;
        yield_requested = true;
    } else if (ns == -1) {
        kern.scheduler.yield_with_core_migration();
        core.halted = true;
        yield_requested = true;
    } else if (ns == -2) {
        kern.scheduler.yield_to_any_thread();
        core.halted = true;
        yield_requested = true;
    }
}

fn svc_set_heap_size(core: *a64.Core) void {
    const size = core.x[1];
    if ((size & 0x1FFFFF) != 0) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    var address: u64 = 0;
    var reserved: i64 = 0;
    if (size > heap_size) {
        reserved = @intCast(size - heap_size);
        if (!resource_limit.reserve(krl.PHYSICAL_MEMORY_MAX, reserved)) {
            core.x[0] = results.LIMIT_REACHED;
            return;
        }
    }
    const result = page_table.set_heap_size(&address, size);
    core.x[0] = result;
    core.x[1] = address;
    if (result == results.SUCCESS) {
        if (size < heap_size) {
            resource_limit.release(krl.PHYSICAL_MEMORY_MAX, @intCast(heap_size - size));
        }
        heap_size = size;
    } else if (reserved > 0) {
        resource_limit.release(krl.PHYSICAL_MEMORY_MAX, reserved);
    }
}

fn svc_query_memory(core: *a64.Core) void {
    query_memory_into(core, core.x[0], core.x[2]);
}

fn svc_query_process_memory(core: *a64.Core) void {
    if (!process_handle_valid(@truncate(core.x[2]))) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    query_memory_into(core, core.x[0], core.x[3]);
}

fn query_memory_into(core: *a64.Core, info: u64, address: u64) void {
    var block: bm.Info = undefined;
    var page: k_page_table_base.PageInfo = .{};
    const result = page_table.query_info(&block, &page, address);
    memory.write(info + 0, 8, block.address);
    memory.write(info + 8, 8, block.size);
    memory.write(info + 16, 4, block.state & 0xFF);
    memory.write(info + 20, 4, block.attribute);
    memory.write(info + 24, 4, block.permission & kb.PERM_USER_MASK);
    memory.write(info + 28, 4, block.ipc_lock_count);
    memory.write(info + 32, 4, block.device_use_count);
    memory.write(info + 36, 4, 0);
    core.x[0] = result;
    core.x[1] = page.flags;
}

fn used_memory() u64 {
    return (code_end - CODE_BASE) + heap_size + 0x100000;
}

fn process_handle_valid(handle: u32) bool {
    if (handle == CURRENT_PROCESS) {
        return true;
    }
    if (handle_get(handle)) |entry| {
        return entry.kind == .process;
    }
    return false;
}

fn svc_get_info(core: *a64.Core) void {
    const kind: u32 = @truncate(core.x[1]);
    const handle: u32 = @truncate(core.x[2]);
    const subtype = core.x[3];
    var value: u64 = 0;
    switch (kind) {
        0, 1, 2, 3, 4, 5, 6, 7, 12, 13, 14, 15, 16, 17, 18, 20, 21, 22, 23, 24, 28 => {
            if (subtype != 0) {
                core.x[0] = results.INVALID_ENUM_VALUE;
                return;
            }
            if (!process_handle_valid(handle)) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            switch (kind) {
                0 => value = npdm.core_mask,
                1 => value = npdm.priority_mask,
                2 => value = alias_start,
                3 => value = alias_size,
                4 => value = page_table.heap_region_start,
                5 => value = page_table.heap_region_end - page_table.heap_region_start,
                6 => value = @intCast(resource_limit.get_limit_value(krl.PHYSICAL_MEMORY_MAX)),
                7 => value = @intCast(resource_limit.get_current_value(krl.PHYSICAL_MEMORY_MAX)),
                12 => value = aslr_start,
                13 => value = aslr_size,
                14 => value = stack_region_start,
                15 => value = stack_region_size,
                16 => value = npdm.system_resource_size,
                17 => value = 0,
                18 => value = program_id,
                20 => value = threads[current].tls + 0x200,
                21 => value = @intCast(resource_limit.get_limit_value(krl.PHYSICAL_MEMORY_MAX)),
                22 => value = @intCast(resource_limit.get_current_value(krl.PHYSICAL_MEMORY_MAX)),
                23 => value = 1,
                24 => value = @intCast(resource_limit.get_free_value(krl.THREAD_COUNT_MAX)),
                else => value = 0,
            }
        },
        8 => value = 0,
        9 => {
            if (handle != 0) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            if (subtype != 0) {
                core.x[0] = results.INVALID_COMBINATION;
                return;
            }
            const created = handle_add(.resource_limit, 0);
            if (created == 0) {
                core.x[0] = results.OUT_OF_HANDLES;
                return;
            }
            value = created;
        },
        10 => {
            if (subtype != 0xFFFFFFFFFFFFFFFF and subtype != kern.scheduler.current_core) {
                core.x[0] = results.INVALID_COMBINATION;
                return;
            }
            if (handle != 0) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            value = 0;
        },
        11 => {
            if (handle != 0) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            if (subtype >= 4) {
                core.x[0] = results.INVALID_COMBINATION;
                return;
            }
            const table = [4]u64{ 0x1234567812345678, 0x2345678923456789, 0x3456789A3456789A, 0x456789AB456789AB };
            value = table[subtype];
        },
        19 => {
            if (handle != 0) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            if (subtype == 0) {
                value = 0;
            } else if (subtype == 1) {
                value = 64;
            } else {
                core.x[0] = results.INVALID_COMBINATION;
                return;
            }
        },
        25 => {
            if (subtype != 0xFFFFFFFFFFFFFFFF and subtype >= NUM_CORES) {
                core.x[0] = results.INVALID_COMBINATION;
                return;
            }
            const index = if (thread_object(handle)) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            if (index == current and (subtype == 0xFFFFFFFFFFFFFFFF or subtype == kern.scheduler.current_core)) {
                value = threads[index].cpu_time;
            }
        },
        37, 38 => value = 0,
        65000 => {
            if (handle != 0) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            if (subtype == 0) {
                value = 0x1A2;
            } else if (subtype == 1 or subtype == 2) {
                value = 0;
            } else {
                core.x[0] = results.INVALID_COMBINATION;
                return;
            }
        },
        65001 => {
            if (handle != 0) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            if (subtype != 0) {
                core.x[0] = results.INVALID_COMBINATION;
                return;
            }
            const created = handle_add(.process, 0);
            if (created == 0) {
                core.x[0] = results.OUT_OF_HANDLES;
                return;
            }
            value = created;
        },
        else => {
            core.x[0] = results.INVALID_ENUM_VALUE;
            return;
        },
    }
    core.x[0] = results.SUCCESS;
    core.x[1] = value;
}

fn svc_create_thread(core: *a64.Core) void {
    const entry = core.x[1];
    const argument = core.x[2];
    const stack_top = core.x[3];
    const priority: i32 = @bitCast(@as(u32, @truncate(core.x[4])));
    var core_id: i32 = @bitCast(@as(u32, @truncate(core.x[5])));
    if (core_id == -2) {
        core_id = npdm.main_thread_core;
    }
    if (core_id < 0 or core_id >= NUM_CORES) {
        core.x[0] = results.INVALID_CORE_ID;
        return;
    }
    if (((@as(u64, 1) << @intCast(core_id)) & npdm.core_mask) == 0) {
        core.x[0] = results.INVALID_CORE_ID;
        return;
    }
    if (priority < kt.HIGHEST_THREAD_PRIORITY or priority > kt.LOWEST_THREAD_PRIORITY) {
        core.x[0] = results.INVALID_PRIORITY;
        return;
    }
    if (((@as(u64, 1) << @intCast(priority)) & npdm.priority_mask) == 0) {
        core.x[0] = results.INVALID_PRIORITY;
        return;
    }
    if (!resource_limit.reserve(krl.THREAD_COUNT_MAX, 1)) {
        core.x[0] = results.LIMIT_REACHED;
        return;
    }
    const index = if (thread_create(entry, argument, stack_top, @intCast(priority), @intCast(core_id))) |found| found else {
        resource_limit.release(krl.THREAD_COUNT_MAX, 1);
        core.x[0] = results.OUT_OF_RESOURCE;
        return;
    };
    memory.write(threads[index].tls + 0x110, 4, threads[index].handle);
    core.x[0] = results.SUCCESS;
    core.x[1] = threads[index].handle;
}

fn svc_start_thread(core: *a64.Core) void {
    const index = if (thread_object(@truncate(core.x[0]))) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    core.x[0] = kern.run(index);
}

fn thread_from_handle(handle: u32) ?usize {
    if (thread_object(handle)) |found| {
        return found;
    }
    return null;
}

fn memory_arguments_valid(core: *a64.Core, address: u64, size: u64) bool {
    if ((address & 0xFFF) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return false;
    }
    if ((size & 0xFFF) != 0 or size == 0) {
        core.x[0] = results.INVALID_SIZE;
        return false;
    }
    if (address + size <= address) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return false;
    }
    return true;
}

fn transfer_memory_object(handle: u32) ?u32 {
    const entry = if (handle_get(handle)) |found| found else return null;
    if (entry.kind != .transfer_memory) {
        return null;
    }
    return entry.index;
}

fn svc_create_transfer_memory(core: *a64.Core) void {
    const address = core.x[1];
    const size = core.x[2];
    const permission: u8 = @truncate(core.x[3]);
    if (!memory_arguments_valid(core, address, size)) {
        return;
    }
    if (permission != 0 and permission != 1 and permission != 3) {
        core.x[0] = results.INVALID_NEW_MEMORY_PERMISSION;
        return;
    }
    if (!resource_limit.reserve(krl.TRANSFER_MEMORY_COUNT_MAX, 1)) {
        core.x[0] = results.LIMIT_REACHED;
        return;
    }
    if (!page_table.contains(address, size)) {
        resource_limit.release(krl.TRANSFER_MEMORY_COUNT_MAX, 1);
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    for (0..MAX_TRANSFER_MEMORIES) |i| {
        if (!transfer_memories[i].used) {
            const locked = page_table.lock_for_transfer_memory(address, size, permission);
            if (locked != results.SUCCESS) {
                resource_limit.release(krl.TRANSFER_MEMORY_COUNT_MAX, 1);
                core.x[0] = locked;
                return;
            }
            const handle = handle_add(.transfer_memory, @intCast(i));
            if (handle == 0) {
                _ = page_table.unlock_for_transfer_memory(address, size);
                resource_limit.release(krl.TRANSFER_MEMORY_COUNT_MAX, 1);
                core.x[0] = results.OUT_OF_HANDLES;
                return;
            }
            transfer_memories[i] = .{ .used = true, .address = address, .size = size, .owner_permission = permission, .mapped = false };
            core.x[0] = results.SUCCESS;
            core.x[1] = handle;
            return;
        }
    }
    resource_limit.release(krl.TRANSFER_MEMORY_COUNT_MAX, 1);
    core.x[0] = results.OUT_OF_RESOURCE;
}

fn svc_map_transfer_memory(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const address = core.x[1];
    const size = core.x[2];
    const permission: u8 = @truncate(core.x[3]);
    if (!memory_arguments_valid(core, address, size)) {
        return;
    }
    if (permission != 0 and permission != 1 and permission != 3) {
        core.x[0] = results.INVALID_STATE;
        return;
    }
    const index = if (transfer_memory_object(handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    const object = &transfer_memories[index];
    if (object.size != size) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    if (object.owner_permission != permission or object.mapped) {
        core.x[0] = results.INVALID_STATE;
        return;
    }
    const state = if (object.owner_permission == 0) kb.STATE_TRANSFERRED else kb.STATE_SHARED_TRANSFERRED;
    const result = page_table.map_page_group(address, object.address, size, state, 3);
    if (result == results.SUCCESS) {
        object.mapped = true;
    }
    core.x[0] = result;
}

fn svc_unmap_transfer_memory(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const address = core.x[1];
    const size = core.x[2];
    if (!memory_arguments_valid(core, address, size)) {
        return;
    }
    const index = if (transfer_memory_object(handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    const object = &transfer_memories[index];
    if (object.size != size) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    const state = if (object.owner_permission == 0) kb.STATE_TRANSFERRED else kb.STATE_SHARED_TRANSFERRED;
    const result = page_table.unmap_page_group(address, size, state);
    if (result == results.SUCCESS) {
        object.mapped = false;
    }
    core.x[0] = result;
}

fn code_memory_object(handle: u32) ?u32 {
    const entry = if (handle_get(handle)) |found| found else return null;
    if (entry.kind != .code_memory) {
        return null;
    }
    return entry.index;
}

fn svc_create_code_memory(core: *a64.Core) void {
    const address = core.x[1];
    const size = core.x[2];
    if (!memory_arguments_valid(core, address, size)) {
        return;
    }
    if (!page_table.contains(address, size)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    for (0..MAX_CODE_MEMORIES) |i| {
        if (!code_memories[i].used) {
            const locked = page_table.lock_for_code_memory(address, size);
            if (locked != results.SUCCESS) {
                core.x[0] = locked;
                return;
            }
            const filler: [8]u8 = @splat(0xFF);
            for (0..size / 8) |word| {
                _ = memory.write_force(address + word * 8, &filler);
            }
            const handle = handle_add(.code_memory, @intCast(i));
            if (handle == 0) {
                _ = page_table.unlock_for_code_memory(address, size);
                core.x[0] = results.OUT_OF_HANDLES;
                return;
            }
            code_memories[i] = .{ .used = true, .address = address, .size = size };
            core.x[0] = results.SUCCESS;
            core.x[1] = handle;
            return;
        }
    }
    core.x[0] = results.OUT_OF_RESOURCE;
}

fn svc_control_code_memory(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const operation: u32 = @truncate(core.x[1]);
    const address = core.x[2];
    const size = core.x[3];
    const permission: u8 = @truncate(core.x[4]);
    if (!memory_arguments_valid(core, address, size)) {
        return;
    }
    const index = if (code_memory_object(handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    const object = &code_memories[index];
    var result: u32 = results.SUCCESS;
    switch (operation) {
        0 => {
            if (permission != 3) {
                result = results.INVALID_NEW_MEMORY_PERMISSION;
            } else if (object.size != size) {
                result = results.INVALID_SIZE;
            } else if (object.mapped) {
                result = results.INVALID_STATE;
            } else {
                result = page_table.map_page_group(address, object.address, size, kb.STATE_CODE_OUT, 3);
                if (result == results.SUCCESS) {
                    object.mapped = true;
                }
            }
        },
        1 => {
            if (permission != 0) {
                result = results.INVALID_NEW_MEMORY_PERMISSION;
            } else if (object.size != size) {
                result = results.INVALID_SIZE;
            } else {
                result = page_table.unmap_page_group(address, size, kb.STATE_CODE_OUT);
                if (result == results.SUCCESS) {
                    object.mapped = false;
                }
            }
        },
        2 => {
            if (permission != 1 and permission != 5) {
                result = results.INVALID_NEW_MEMORY_PERMISSION;
            } else if (object.size != size) {
                result = results.INVALID_SIZE;
            } else if (object.owner_mapped) {
                result = results.INVALID_STATE;
            } else {
                result = page_table.map_page_group(address, object.address, size, kb.STATE_GENERATED_CODE, permission);
                if (result == results.SUCCESS) {
                    object.owner_mapped = true;
                }
            }
        },
        3 => {
            if (permission != 0) {
                result = results.INVALID_NEW_MEMORY_PERMISSION;
            } else if (object.size != size) {
                result = results.INVALID_SIZE;
            } else {
                result = page_table.unmap_page_group(address, size, kb.STATE_GENERATED_CODE);
                if (result == results.SUCCESS) {
                    object.owner_mapped = false;
                }
            }
        },
        else => result = results.INVALID_ENUM_VALUE,
    }
    core.x[0] = result;
}

const MESSAGE_BUFFER_SIZE: u64 = 0x100;

pub const NamedPort = struct {
    used: bool = false,
    name: [12]u8 = @splat(0),
    port: u32 = 0,
};

pub var named_ports: [16]NamedPort = @splat(.{});

fn duplicate_handle(handle: u32) u32 {
    if (handle == CURRENT_THREAD) {
        return handle_add(.thread, @intCast(current));
    }
    if (handle == CURRENT_PROCESS) {
        return handle_add(.process, 0);
    }
    const entry = if (handle_get(handle)) |found| found else return 0;
    if (entry.kind == .event or entry.kind == .writable_event) {
        events[entry.index].references = events[entry.index].references + 1;
    }
    return handle_add(entry.kind, entry.index);
}

fn copy_message(source: u64, destination: u64, size: u64) u32 {
    const header0: u32 = @truncate(memory.read(source, 4));
    const header1: u32 = @truncate(memory.read(source + 4, 4));
    const has_handles = (header1 >> 31) != 0;
    const length = if (size < MESSAGE_BUFFER_SIZE) size else MESSAGE_BUFFER_SIZE;
    var offset: u64 = 0;
    for (0..length / 4) |word| {
        memory.write(destination + word * 4, 4, memory.read(source + word * 4, 4));
        offset = offset + 4;
    }
    _ = header0;
    if (has_handles) {
        const flags: u32 = @truncate(memory.read(source + 8, 4));
        const send_pid = (flags & 1) != 0;
        const copy_count: u64 = (flags >> 1) & 0xF;
        const move_count: u64 = (flags >> 5) & 0xF;
        var position: u64 = 12;
        if (send_pid) {
            memory.write(destination + position, 8, 0x51);
            position = position + 8;
        }
        for (0..copy_count) |i| {
            const handle: u32 = @truncate(memory.read(source + position + i * 4, 4));
            const duplicated = duplicate_handle(handle);
            if (duplicated == 0 and handle != 0) {
                return results.INVALID_HANDLE;
            }
            memory.write(destination + position + i * 4, 4, duplicated);
        }
        position = position + copy_count * 4;
        for (0..move_count) |i| {
            const handle: u32 = @truncate(memory.read(source + position + i * 4, 4));
            memory.write(destination + position + i * 4, 4, handle);
        }
    }
    return results.SUCCESS;
}

fn session_of(handle: u32, kind: Kind) ?u32 {
    const entry = if (handle_get(handle)) |found| found else return null;
    if (entry.kind != kind) {
        return null;
    }
    return entry.index;
}

fn client_send_request(core: *a64.Core, session_index: u32, message: u64, size: u64) void {
    const request = ksess.request_alloc();
    if (request == ksess.NONE) {
        core.x[0] = results.OUT_OF_RESOURCE;
        return;
    }
    ksess.requests[request].thread = @intCast(current);
    ksess.requests[request].message = message;
    ksess.requests[request].size = size;
    const result = ksess.on_request(&kern, session_index, request);
    if (result != results.SUCCESS) {
        ksess.request_free(request);
        core.x[0] = result;
        return;
    }
    kern.begin_wait(@intCast(current), ks.QUEUE_BASE, false);
    block_current(core, .wait_result);
}

fn svc_connect_to_port(core: *a64.Core) void {
    const port_index = if (session_of(@truncate(core.x[1]), .client_port)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    var out_handle: u32 = 0;
    const reserved = handle_table.reserve(&out_handle);
    if (reserved != results.SUCCESS) {
        core.x[0] = reserved;
        return;
    }
    connect_port(core, port_index, out_handle);
}

fn connect_port(core: *a64.Core, port_index: u32, out_handle: u32) void {
    if (!resource_limit.reserve(krl.SESSION_COUNT_MAX, 1)) {
        handle_table.unreserve(out_handle);
        core.x[0] = results.LIMIT_REACHED;
        return;
    }
    var session: u32 = 0;
    const created = ksess.port_create_session(&kern, port_index, &session);
    if (created != results.SUCCESS) {
        resource_limit.release(krl.SESSION_COUNT_MAX, 1);
        handle_table.unreserve(out_handle);
        core.x[0] = created;
        return;
    }
    const kind: Kind = if (ksess.ports[port_index].light) .light_client_session else .client_session;
    handle_table.register(out_handle, .{ .kind = @backingInt(kind), .index = session });
    core.x[0] = results.SUCCESS;
    core.x[1] = out_handle;
}

fn read_port_name(address: u64, out: *[12]u8) bool {
    for (0..12) |i| {
        out[i] = @truncate(memory.read(address + i, 1));
        if (out[i] == 0) {
            return true;
        }
    }
    return false;
}

fn svc_create_port(core: *a64.Core) void {
    const max_sessions: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    const light = (core.x[3] & 1) != 0;
    if (max_sessions < 0) {
        core.x[0] = results.OUT_OF_RANGE;
        return;
    }
    const port = ksess.port_create(light, max_sessions);
    if (port == ksess.NONE) {
        core.x[0] = results.OUT_OF_RESOURCE;
        return;
    }
    const client = handle_add(.client_port, port);
    if (client == 0) {
        ksess.ports[port] = .{};
        core.x[0] = results.OUT_OF_HANDLES;
        return;
    }
    const server = handle_add(.server_port, port);
    if (server == 0) {
        _ = handle_close(client);
        ksess.ports[port] = .{};
        core.x[0] = results.OUT_OF_HANDLES;
        return;
    }
    core.x[0] = results.SUCCESS;
    core.x[1] = server;
    core.x[2] = client;
}

fn svc_manage_named_port(core: *a64.Core) void {
    var name: [12]u8 = @splat(0);
    const max_sessions: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    if (max_sessions < 0) {
        core.x[0] = results.OUT_OF_RANGE;
        return;
    }
    if (!read_port_name(core.x[1], &name)) {
        core.x[0] = results.OUT_OF_RANGE;
        return;
    }
    if (max_sessions > 0) {
        for (0..named_ports.len) |i| {
            if (named_ports[i].used and std.mem.eql(u8, &named_ports[i].name, &name)) {
                core.x[0] = results.INVALID_STATE;
                return;
            }
        }
        const port = ksess.port_create(false, max_sessions);
        if (port == ksess.NONE) {
            core.x[0] = results.OUT_OF_RESOURCE;
            return;
        }
        for (0..named_ports.len) |i| {
            if (!named_ports[i].used) {
                const server = handle_add(.server_port, port);
                if (server == 0) {
                    ksess.ports[port] = .{};
                    core.x[0] = results.OUT_OF_HANDLES;
                    return;
                }
                named_ports[i] = .{ .used = true, .name = name, .port = port };
                core.x[0] = results.SUCCESS;
                core.x[1] = server;
                return;
            }
        }
        ksess.ports[port] = .{};
        core.x[0] = results.OUT_OF_RESOURCE;
        return;
    }
    for (0..named_ports.len) |i| {
        if (named_ports[i].used and std.mem.eql(u8, &named_ports[i].name, &name)) {
            ksess.close_client_port(&kern, named_ports[i].port);
            named_ports[i] = .{};
            core.x[0] = results.SUCCESS;
            core.x[1] = 0xFFFFFFFF;
            return;
        }
    }
    core.x[0] = results.NOT_FOUND;
}

fn svc_create_session(core: *a64.Core) void {
    const light = (core.x[2] & 1) != 0;
    if (!resource_limit.reserve(krl.SESSION_COUNT_MAX, 1)) {
        core.x[0] = results.LIMIT_REACHED;
        return;
    }
    const session = ksess.session_create(light, ksess.NONE);
    if (session == ksess.NONE) {
        resource_limit.release(krl.SESSION_COUNT_MAX, 1);
        core.x[0] = results.OUT_OF_RESOURCE;
        return;
    }
    const server_kind: Kind = if (light) .light_server_session else .server_session;
    const client_kind: Kind = if (light) .light_client_session else .client_session;
    const server = handle_add(server_kind, session);
    if (server == 0) {
        ksess.sessions[session] = .{};
        resource_limit.release(krl.SESSION_COUNT_MAX, 1);
        core.x[0] = results.OUT_OF_HANDLES;
        return;
    }
    const client = handle_add(client_kind, session);
    if (client == 0) {
        _ = handle_close(server);
        resource_limit.release(krl.SESSION_COUNT_MAX, 1);
        core.x[0] = results.OUT_OF_HANDLES;
        return;
    }
    core.x[0] = results.SUCCESS;
    core.x[1] = server;
    core.x[2] = client;
}

fn svc_accept_session(core: *a64.Core) void {
    const port_index = if (session_of(@truncate(core.x[1]), .server_port)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    var out_handle: u32 = 0;
    const reserved = handle_table.reserve(&out_handle);
    if (reserved != results.SUCCESS) {
        core.x[0] = reserved;
        return;
    }
    const session = ksess.port_accept_session(&kern, port_index);
    if (session == ksess.NONE) {
        handle_table.unreserve(out_handle);
        core.x[0] = results.NOT_FOUND;
        return;
    }
    const kind: Kind = if (ksess.ports[port_index].light) .light_server_session else .server_session;
    handle_table.register(out_handle, .{ .kind = @backingInt(kind), .index = session });
    core.x[0] = results.SUCCESS;
    core.x[1] = out_handle;
}

fn reply_receive_wait(core: *a64.Core, index: usize) bool {
    const t = &threads[index];
    var objects: [64]u32 = @splat(0);
    const total: usize = t.rr_count;
    for (0..total) |i| {
        objects[i] = if (sync_object_of(t.rr_handles[i])) |found| found else {
            core.x[0] = results.INVALID_HANDLE;
            core.x[1] = 0xFFFFFFFF;
            return false;
        };
    }
    var synced: i32 = 0;
    const result = ksync.wait(&kern, &synced, objects[0..total], timeout_to_tick(t.rr_timeout));
    if (result == kt.BLOCKED) {
        t.pending = .reply_receive;
        return true;
    }
    return reply_receive_complete(core, index, result, synced);
}

fn reply_receive_complete(core: *a64.Core, index: usize, wait_status: u32, synced: i32) bool {
    const t = &threads[index];
    if (wait_status == results.TIMED_OUT) {
        core.x[0] = wait_status;
        core.x[1] = 0xFFFFFFFF;
        return false;
    }
    var result = wait_status;
    if (result == results.SESSION_CLOSED) {
        result = results.SUCCESS;
    }
    if (result == results.SUCCESS) {
        const entry = if (handle_get(t.rr_handles[@intCast(synced)])) |found| found else {
            core.x[0] = results.INVALID_HANDLE;
            core.x[1] = 0xFFFFFFFF;
            return false;
        };
        if (entry.kind == .server_session) {
            var request: u32 = 0;
            result = ksess.receive_request(&kern, entry.index, &request);
            if (result == results.NOT_FOUND) {
                return reply_receive_wait(core, index);
            }
            if (result == results.SUCCESS) {
                const copied = copy_message(ksess.requests[request].message, t.rr_message, ksess.requests[request].size);
                if (copied != results.SUCCESS) {
                    _ = ksess.send_reply(&kern, entry.index, copied);
                    result = copied;
                }
            }
        }
    }
    core.x[0] = result;
    core.x[1] = @as(u32, @bitCast(synced));
    return false;
}

fn svc_reply_and_receive_impl(core: *a64.Core, message: u64, size: u64, handles: u64, count: i32, reply_target: u32, timeout_ns: i64) void {
    if (count < 0 or count > 0x40) {
        core.x[0] = results.OUT_OF_RANGE;
        return;
    }
    const t = &threads[current];
    const total: usize = @intCast(count);
    for (0..total) |i| {
        t.rr_handles[i] = read32(handles + i * 4);
        const entry = if (handle_get(t.rr_handles[i])) |found| found else {
            core.x[0] = results.INVALID_HANDLE;
            return;
        };
        _ = entry;
    }
    if (reply_target != 0) {
        const session_index = if (session_of(reply_target, .server_session)) |found| found else {
            core.x[0] = results.INVALID_HANDLE;
            core.x[1] = 0xFFFFFFFF;
            return;
        };
        const reply_session = &ksess.sessions[session_index];
        if (reply_session.current == ksess.NONE) {
            core.x[0] = results.INVALID_STATE;
            core.x[1] = 0xFFFFFFFF;
            return;
        }
        const request = reply_session.current;
        const client_message = ksess.requests[request].message;
        const client_size = ksess.requests[request].size;
        _ = client_size;
        const copied = copy_message(message, client_message, ksess.requests[request].size);
        const replied = ksess.send_reply(&kern, session_index, copied);
        if (replied != results.SUCCESS) {
            core.x[0] = replied;
            core.x[1] = 0xFFFFFFFF;
            return;
        }
    }
    t.rr_count = @intCast(total);
    t.rr_message = message;
    t.rr_size = size;
    t.rr_timeout = timeout_ns;
    if (reply_receive_wait(core, current)) {
        core.halted = true;
        yield_requested = true;
    }
}

fn svc_reply_and_receive(core: *a64.Core) void {
    svc_reply_and_receive_impl(core, threads[current].tls, MESSAGE_BUFFER_SIZE, core.x[1], @bitCast(@as(u32, @truncate(core.x[2]))), @truncate(core.x[3]), @bitCast(core.x[4]));
}

fn svc_reply_and_receive_with_user_buffer(core: *a64.Core) void {
    const message = core.x[1];
    const size = core.x[2];
    if ((message & 0xFFF) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if (size == 0 or (size & 0xFFF) != 0) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    if (message + size <= message) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    svc_reply_and_receive_impl(core, message, size, core.x[3], @bitCast(@as(u32, @truncate(core.x[4]))), @truncate(core.x[5]), @bitCast(core.x[6]));
}

fn svc_send_sync_request_light(core: *a64.Core) void {
    const session_index = if (session_of(@truncate(core.x[0]), .light_client_session)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    const session = &ksess.sessions[session_index];
    if (!session.server_open) {
        core.x[0] = results.SESSION_CLOSED;
        return;
    }
    const request = ksess.request_alloc();
    if (request == ksess.NONE) {
        core.x[0] = results.OUT_OF_RESOURCE;
        return;
    }
    ksess.requests[request].thread = @intCast(current);
    ksess.requests[request].light = true;
    for (0..7) |i| {
        ksess.requests[request].data[i] = core.x[1 + i];
    }
    ksess.requests[request].size = 0;
    const result = ksess.on_request(&kern, session_index, request);
    if (result != results.SUCCESS) {
        ksess.request_free(request);
        core.x[0] = result;
        return;
    }
    if (session.light_waiter != ksess.NONE) {
        const waiter = session.light_waiter;
        session.light_waiter = ksess.NONE;
        kern.end_wait(waiter, results.SUCCESS);
    }
    kern.begin_wait(@intCast(current), ks.QUEUE_BASE, false);
    block_current(core, .light_request);
}

fn light_take_request(core: *a64.Core, session_index: u32, thread_index: usize) bool {
    var request: u32 = 0;
    const received = ksess.receive_request(&kern, session_index, &request);
    if (received != results.SUCCESS) {
        return false;
    }
    threads[thread_index].core.x[0] = results.SUCCESS;
    for (0..7) |i| {
        threads[thread_index].core.x[1 + i] = ksess.requests[request].data[i];
    }
    _ = core;
    return true;
}

fn svc_reply_and_receive_light(core: *a64.Core) void {
    const session_index = if (session_of(@truncate(core.x[0]), .light_server_session)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    const session = &ksess.sessions[session_index];
    if (!session.client_open) {
        core.x[0] = results.SESSION_CLOSED;
        return;
    }
    if (session.current != ksess.NONE) {
        const request = session.current;
        const client = ksess.requests[request].thread;
        for (0..7) |i| {
            threads[client].light_reply[i] = core.x[1 + i];
        }
        _ = ksess.send_reply(&kern, session_index, results.SUCCESS);
    }
    if (light_take_request(core, session_index, current)) {
        return;
    }
    session.light_waiter = @intCast(current);
    kern.begin_wait(@intCast(current), ks.QUEUE_BASE, false);
    threads[current].rr_server = session_index;
    block_current(core, .light_receive);
}

fn process_arguments_valid(core: *a64.Core, dst: u64, src: u64, size: u64) bool {
    if ((dst & 0xFFF) != 0 or (src & 0xFFF) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return false;
    }
    if ((size & 0xFFF) != 0 or size == 0) {
        core.x[0] = results.INVALID_SIZE;
        return false;
    }
    if (dst + size <= dst or src + size <= src) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return false;
    }
    return true;
}

fn svc_set_process_memory_permission(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const address = core.x[1];
    const size = core.x[2];
    const permission: u8 = @truncate(core.x[3]);
    if (!memory_arguments_valid(core, address, size)) {
        return;
    }
    if (permission != 0 and permission != 1 and permission != 3 and permission != 5) {
        core.x[0] = results.INVALID_NEW_MEMORY_PERMISSION;
        return;
    }
    if (!process_handle_valid(handle)) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if (!page_table.contains(address, size)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    core.x[0] = page_table.set_process_memory_permission(address, size, permission);
}

fn svc_map_process_memory(core: *a64.Core) void {
    const dst = core.x[0];
    const handle: u32 = @truncate(core.x[1]);
    const src = core.x[2];
    const size = core.x[3];
    if (!process_arguments_valid(core, dst, src, size)) {
        return;
    }
    const entry = if (handle_get(handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    if (entry.kind != .process) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if (!page_table.contains(src, size)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    core.x[0] = page_table.map_process_memory(dst, src, size);
}

fn svc_unmap_process_memory(core: *a64.Core) void {
    const dst = core.x[0];
    const handle: u32 = @truncate(core.x[1]);
    const src = core.x[2];
    const size = core.x[3];
    if (!process_arguments_valid(core, dst, src, size)) {
        return;
    }
    const entry = if (handle_get(handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    if (entry.kind != .process) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if (!page_table.contains(src, size)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    core.x[0] = page_table.unmap_process_memory(dst, size, src);
}

fn svc_map_process_code_memory(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const dst = core.x[1];
    const src = core.x[2];
    const size = core.x[3];
    if (!process_arguments_valid(core, dst, src, size)) {
        return;
    }
    if (!process_handle_valid(handle)) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if (!page_table.contains(src, size)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    core.x[0] = page_table.map_code_memory(dst, src, size);
}

fn svc_unmap_process_code_memory(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const dst = core.x[1];
    const src = core.x[2];
    const size = core.x[3];
    if (!process_arguments_valid(core, dst, src, size)) {
        return;
    }
    if (!process_handle_valid(handle)) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if (!page_table.contains(src, size)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    core.x[0] = page_table.unmap_code_memory(dst, src, size);
}

fn das_object(handle: u32) ?u32 {
    const entry = if (handle_get(handle)) |found| found else return null;
    if (entry.kind != .device_address_space) {
        return null;
    }
    return entry.index;
}

fn svc_create_device_address_space(core: *a64.Core) void {
    const address = core.x[1];
    const size = core.x[2];
    if ((address & 0xFFF) != 0 or (size & 0xFFF) != 0 or size == 0 or address + size <= address) {
        core.x[0] = results.INVALID_MEMORY_REGION;
        return;
    }
    for (0..MAX_DEVICE_ADDRESS_SPACES) |i| {
        if (!device_address_spaces[i].used) {
            const handle = handle_add(.device_address_space, @intCast(i));
            if (handle == 0) {
                core.x[0] = results.OUT_OF_HANDLES;
                return;
            }
            device_address_spaces[i] = .{ .used = true, .address = address, .size = size };
            core.x[0] = results.SUCCESS;
            core.x[1] = handle;
            return;
        }
    }
    core.x[0] = results.OUT_OF_RESOURCE;
}

fn svc_attach_detach_device_address_space(core: *a64.Core) void {
    if (das_object(@truncate(core.x[1])) == null) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    core.x[0] = results.SUCCESS;
}

fn svc_map_device_address_space(core: *a64.Core, aligned: bool) void {
    const das_handle: u32 = @truncate(core.x[0]);
    const process_handle: u32 = @truncate(core.x[1]);
    const process_address = core.x[2];
    const size = core.x[3];
    const device_address = core.x[4];
    const option: u32 = @truncate(core.x[5]);
    const permission: u8 = @truncate(option & 7);
    const reserved = option >> 16;
    if ((process_address & 0xFFF) != 0 or (device_address & 0xFFF) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if (aligned and (process_address & 0x3FFFFF) != (device_address & 0x3FFFFF)) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if ((size & 0xFFF) != 0 or size == 0) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    if (process_address + size <= process_address) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if (device_address + size <= device_address) {
        core.x[0] = results.INVALID_MEMORY_REGION;
        return;
    }
    if (permission != 1 and permission != 2 and permission != 3) {
        core.x[0] = results.INVALID_NEW_MEMORY_PERMISSION;
        return;
    }
    if (reserved != 0) {
        core.x[0] = results.INVALID_ENUM_VALUE;
        return;
    }
    const das = if (das_object(das_handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    if (!process_handle_valid(process_handle)) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if (!page_table.contains(process_address, size)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    const space = &device_address_spaces[das];
    if (!(space.address <= device_address and device_address + size - 1 <= space.address + space.size - 1)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    const flags = (option >> 3) & 0x1FFF;
    if (flags != 0) {
        core.x[0] = results.INVALID_ENUM_VALUE;
        return;
    }
    var is_io = false;
    core.x[0] = page_table.lock_for_map_device_address_space(&is_io, process_address, size, kb.convert_permission(permission), aligned, true);
}

fn svc_unmap_device_address_space(core: *a64.Core) void {
    const das_handle: u32 = @truncate(core.x[0]);
    const process_handle: u32 = @truncate(core.x[1]);
    const process_address = core.x[2];
    const size = core.x[3];
    const device_address = core.x[4];
    if ((process_address & 0xFFF) != 0 or (device_address & 0xFFF) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if ((size & 0xFFF) != 0 or size == 0) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    if (process_address + size <= process_address) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if (device_address + size <= device_address) {
        core.x[0] = results.INVALID_MEMORY_REGION;
        return;
    }
    const das = if (das_object(das_handle)) |found| found else {
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    if (!process_handle_valid(process_handle)) {
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if (!page_table.contains(process_address, size)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    const space = &device_address_spaces[das];
    if (!(space.address <= device_address and device_address + size - 1 <= space.address + space.size - 1)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    const locked = page_table.lock_for_unmap_device_address_space(process_address, size, true);
    if (locked != results.SUCCESS) {
        core.x[0] = locked;
        return;
    }
    core.x[0] = page_table.unlock_for_device_address_space(process_address, size);
}

fn svc_get_thread_list(core: *a64.Core) void {
    const out_address = core.x[1];
    const out_size: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    const debug_handle: u32 = @truncate(core.x[3]);
    if (debug_handle != 0) {
        core.x[0] = results.NOT_IMPLEMENTED;
        return;
    }
    if ((@as(u32, @bitCast(out_size)) & 0xF0000000) != 0) {
        core.x[0] = results.OUT_OF_RANGE;
        return;
    }
    if (out_size > 0 and !page_table.contains(out_address, @as(u64, @intCast(out_size)) * 8)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    var total: u32 = 0;
    for (0..MAX_THREADS) |i| {
        const t = kern.thread(@intCast(i));
        if (t.used and t.state != ks.STATE_TERMINATED) {
            if (out_size > 0 and total < @as(u32, @intCast(out_size))) {
                memory.write(out_address + @as(u64, total) * 8, 8, threads[i].id);
            }
            total = total + 1;
        }
    }
    core.x[0] = results.SUCCESS;
    core.x[1] = total;
}

fn svc_get_process_list(core: *a64.Core) void {
    const out_address = core.x[1];
    const out_size: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    if ((@as(u32, @bitCast(out_size)) & 0xF0000000) != 0) {
        core.x[0] = results.OUT_OF_RANGE;
        return;
    }
    if (out_size > 0 and !page_table.contains(out_address, @as(u64, @intCast(out_size)) * 8)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if (out_size > 0) {
        memory.write(out_address, 8, 0x51);
    }
    core.x[0] = results.SUCCESS;
    core.x[1] = 1;
}

fn svc_connect_to_named_port(core: *a64.Core) void {
    const pointer = core.x[1];
    var name: [12]u8 = @splat(0);
    var terminated = false;
    for (0..12) |i| {
        name[i] = @truncate(memory.read(pointer + i, 1));
        if (name[i] == 0) {
            terminated = true;
            break;
        }
    }
    if (!terminated) {
        core.x[0] = results.OUT_OF_RANGE;
        return;
    }
    var out_handle: u32 = 0;
    const reserved = handle_table.reserve(&out_handle);
    if (reserved != results.SUCCESS) {
        core.x[0] = reserved;
        return;
    }
    var padded: [12]u8 = @splat(0);
    for (0..12) |i| {
        padded[i] = name[i];
    }
    for (0..named_ports.len) |i| {
        if (named_ports[i].used and std.mem.eql(u8, &named_ports[i].name, &padded)) {
            connect_port(core, named_ports[i].port, out_handle);
            return;
        }
    }
    if (!resource_limit.reserve(krl.SESSION_COUNT_MAX, 1)) {
        handle_table.unreserve(out_handle);
        core.x[0] = results.LIMIT_REACHED;
        return;
    }
    var stored: [16]u8 = @splat(0);
    for (0..12) |i| {
        stored[i] = name[i];
    }
    for (0..MAX_SESSIONS) |i| {
        if (!sessions[i].used) {
            sessions[i] = .{ .used = true, .service = 1, .name = stored, .object = 0 };
            handle_table.register(out_handle, .{ .kind = @backingInt(Kind.session), .index = @intCast(i) });
            core.x[0] = results.SUCCESS;
            core.x[1] = out_handle;
            return;
        }
    }
    resource_limit.release(krl.SESSION_COUNT_MAX, 1);
    handle_table.unreserve(out_handle);
    core.x[0] = results.OUT_OF_RESOURCE;
}

fn session_request(core: *a64.Core, handle: u32, message: u64) u32 {
    const entry = if (handle_get(handle)) |found| found else return results.INVALID_HANDLE;
    if (entry.kind != .session) {
        return results.INVALID_HANDLE;
    }
    if (ipc_hook) |hook| {
        if (hook(entry.index, message)) {
            return results.SUCCESS;
        }
    }
    unimplemented_ipc = true;
    _ = core;
    return results.NOT_IMPLEMENTED;
}

fn svc_send_sync_request(core: *a64.Core) void {
    if (session_of(@truncate(core.x[0]), .client_session)) |index| {
        client_send_request(core, index, threads[current].tls, MESSAGE_BUFFER_SIZE);
        return;
    }
    core.x[0] = session_request(core, @truncate(core.x[0]), threads[current].tls);
}

fn svc_send_sync_request_with_user_buffer(core: *a64.Core) void {
    const message = core.x[0];
    const size = core.x[1];
    if ((message & 0xFFF) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if (size == 0 or (size & 0xFFF) != 0) {
        core.x[0] = results.INVALID_SIZE;
        return;
    }
    if (message + size <= message) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if (session_of(@truncate(core.x[2]), .client_session)) |index| {
        client_send_request(core, index, message, size);
        return;
    }
    core.x[0] = session_request(core, @truncate(core.x[2]), message);
}

fn svc_send_async_request_with_user_buffer(core: *a64.Core) void {
    const message = core.x[1];
    const size = core.x[2];
    const handle: u32 = @truncate(core.x[3]);
    if (!resource_limit.reserve(krl.EVENT_COUNT_MAX, 1)) {
        core.x[0] = results.LIMIT_REACHED;
        return;
    }
    const entry = if (handle_get(handle)) |found| found else {
        resource_limit.release(krl.EVENT_COUNT_MAX, 1);
        core.x[0] = results.INVALID_HANDLE;
        return;
    };
    if (entry.kind != .session) {
        resource_limit.release(krl.EVENT_COUNT_MAX, 1);
        core.x[0] = results.INVALID_HANDLE;
        return;
    }
    if ((message & 0xFFF) != 0 or size == 0 or (size & 0xFFF) != 0) {
        resource_limit.release(krl.EVENT_COUNT_MAX, 1);
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    const index = if (event_create()) |found| found else {
        resource_limit.release(krl.EVENT_COUNT_MAX, 1);
        core.x[0] = results.OUT_OF_RESOURCE;
        return;
    };
    resource_limit.release(krl.EVENT_COUNT_MAX, 1);
    const read_handle = handle_add(.event, index);
    if (read_handle == 0) {
        events[index] = .{};
        resource_limit.release(krl.EVENT_COUNT_MAX, 1);
        kern.sync_objects[SYNC_EVENT_BASE + index] = .{};
        core.x[0] = results.OUT_OF_HANDLES;
        return;
    }
    const result = session_request(core, handle, message);
    event_signal(index);
    core.x[0] = result;
    core.x[1] = read_handle;
}

fn svc_wait_for_address(core: *a64.Core) void {
    const address = core.x[0];
    const kind: u32 = @truncate(core.x[1]);
    const value: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    const timeout_ns: i64 = @bitCast(core.x[3]);
    if (is_kernel_address(address)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if ((address & 3) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if (kind > 2) {
        core.x[0] = results.INVALID_ENUM_VALUE;
        return;
    }
    const timeout = timeout_to_tick(timeout_ns);
    var result: u32 = 0;
    switch (kind) {
        0 => result = karb.wait_if_less_than(&kern, address, value, false, timeout),
        1 => result = karb.wait_if_less_than(&kern, address, value, true, timeout),
        else => result = karb.wait_if_equal(&kern, address, value, timeout),
    }
    finish_with(core, result, .wait_result);
}

fn svc_signal_to_address(core: *a64.Core) void {
    const address = core.x[0];
    const kind: u32 = @truncate(core.x[1]);
    const value: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    const count: i32 = @bitCast(@as(u32, @truncate(core.x[3])));
    if (is_kernel_address(address)) {
        core.x[0] = results.INVALID_CURRENT_MEMORY;
        return;
    }
    if ((address & 3) != 0) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    if (kind > 2) {
        core.x[0] = results.INVALID_ENUM_VALUE;
        return;
    }
    switch (kind) {
        0 => core.x[0] = karb.signal(&kern, address, count),
        1 => core.x[0] = karb.signal_and_increment_if_equal(&kern, address, value, count),
        else => core.x[0] = karb.signal_and_modify_by_waiting_count_if_equal(&kern, address, value, count),
    }
}

fn svc_map_memory(core: *a64.Core) void {
    const dst = core.x[0];
    const src = core.x[1];
    const size = core.x[2];
    if (((dst | src | size) & 0xFFF) != 0 or size == 0) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    core.x[0] = page_table.map_memory(dst, src, size);
}

fn svc_unmap_memory(core: *a64.Core) void {
    core.x[0] = page_table.unmap_memory(core.x[0], core.x[1], core.x[2]);
}

fn svc_set_memory_permission(core: *a64.Core) void {
    const address = core.x[0];
    const size = core.x[1];
    const perm: u8 = @truncate(core.x[2]);
    core.x[0] = page_table.set_memory_permission(address, size, perm);
}

fn svc_break(core: *a64.Core) void {
    const reason: u32 = @truncate(core.x[0]);
    if ((reason & 0x80000000) != 0) {
        core.x[0] = R_SUCCESS;
        return;
    }
    fatal = true;
    core.halted = true;
    yield_requested = true;
}

fn svc_output_debug_string(core: *a64.Core) void {
    const pointer = core.x[0];
    const size: usize = @intCast(core.x[1]);
    for (0..size) |i| {
        if (debug_length >= debug_text.len) {
            break;
        }
        debug_text[debug_length] = @truncate(memory.read(pointer + i, 1));
        debug_length = debug_length + 1;
    }
    core.x[0] = R_SUCCESS;
}

fn svc_close_handle(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    core.x[0] = if (handle_close(handle)) R_SUCCESS else R_INVALID_HANDLE;
}

fn svc_map_physical_memory(core: *a64.Core) void {
    const address = core.x[0];
    const size = core.x[1];
    if (((address | size) & 0xFFF) != 0 or size == 0 or address + size <= address) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    const before = page_table.mapped_physical_memory_size;
    const wanted: i64 = @intCast(size);
    if (!resource_limit.reserve(krl.PHYSICAL_MEMORY_MAX, wanted)) {
        core.x[0] = results.LIMIT_REACHED;
        return;
    }
    const result = page_table.map_physical_memory(address, size);
    const added: i64 = @intCast(page_table.mapped_physical_memory_size - before);
    resource_limit.release(krl.PHYSICAL_MEMORY_MAX, wanted - added);
    core.x[0] = result;
}

fn svc_unmap_physical_memory(core: *a64.Core) void {
    const address = core.x[0];
    const size = core.x[1];
    if (((address | size) & 0xFFF) != 0 or size == 0 or address + size <= address) {
        core.x[0] = results.INVALID_ADDRESS;
        return;
    }
    const before = page_table.mapped_physical_memory_size;
    const result = page_table.unmap_physical_memory(address, size);
    const removed: i64 = @intCast(before - page_table.mapped_physical_memory_size);
    resource_limit.release(krl.PHYSICAL_MEMORY_MAX, removed);
    core.x[0] = result;
}

fn svc_entry(core: *a64.Core, imm: u32) void {
    kernel_lock.lock();
    defer kernel_lock.unlock();
    current = tls_thread;
    kern.scheduler.current_core = @intCast(tls_core);
    svc_entry_locked(core, imm);
}

fn wait_not_executing(index: usize) void {
    for (0..1 << 24) |_| {
        if (!threads[index].executing) {
            break;
        }
        core_wake.timed_wait(&kernel_lock, 20000);
    }
}

fn svc_entry_locked(core: *a64.Core, imm: u32) void {
    const x0 = core.x[0];
    const x1 = core.x[1];
    const x2 = core.x[2];
    switch (imm) {
        0x01 => svc_set_heap_size(core),
        0x02 => svc_set_memory_permission(core),
        0x03 => {
            core.x[0] = page_table.set_memory_attribute(x0, x1, @truncate(x2), @truncate(core.x[3]));
        },
        0x04 => svc_map_memory(core),
        0x13 => svc_map_shared_memory(core),
        0x2C => svc_map_physical_memory(core),
        0x2D => svc_unmap_physical_memory(core),
        0x30, 0x31 => {
            const which: u32 = @truncate(x2);
            if (which >= krl.COUNT) {
                core.x[0] = results.INVALID_ENUM_VALUE;
                return;
            }
            const entry = if (handle_get(@truncate(x1))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            if (entry.kind != .resource_limit) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            core.x[0] = results.SUCCESS;
            if (imm == 0x30) {
                core.x[1] = @bitCast(resource_limit.get_limit_value(which));
            } else {
                core.x[1] = @bitCast(resource_limit.get_current_value(which));
            }
        },
        0x32 => {
            const index = if (thread_object(@truncate(x0))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            if (x1 > 1) {
                core.x[0] = results.INVALID_ENUM_VALUE;
                return;
            }
            if (index == current) {
                core.x[0] = results.BUSY;
                return;
            }
            core.x[0] = kern.set_activity(index, @truncate(x1));
            if (x1 == 1 and core.x[0] == results.SUCCESS) {
                wait_not_executing(index);
            }
        },
        0x33 => {
            const index = if (thread_object(@truncate(core.x[1]))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            if (index == current) {
                core.x[0] = results.BUSY;
                return;
            }
            wait_not_executing(index);
            if (!kern.is_suspend_requested_type(index, kt.SUSPEND_THREAD)) {
                core.x[0] = results.INVALID_STATE;
                return;
            }
            const target = &threads[index].core;
            for (0..29) |i| {
                memory.write(x0 + i * 8, 8, target.x[i]);
            }
            memory.write(x0 + 0xE8, 8, target.x[29]);
            memory.write(x0 + 0xF0, 8, target.x[30]);
            memory.write(x0 + 0xF8, 8, target.sp);
            memory.write(x0 + 0x100, 8, target.pc);
            memory.write(x0 + 0x108, 4, 0);
            for (0..32) |i| {
                memory.write128(x0 + 0x110 + i * 16, target.q[i]);
            }
            memory.write(x0 + 0x310, 4, target.fpcr);
            memory.write(x0 + 0x314, 4, target.fpsr);
            memory.write(x0 + 0x318, 8, target.tpidr_el0);
            core.x[0] = R_SUCCESS;
        },
        0x14 => svc_unmap_shared_memory(core),
        0x05 => svc_unmap_memory(core),
        0x06 => svc_query_memory(core),
        0x07 => {
            _ = process.exit(&kern, @intCast(current));
            exited = true;
            if (process_hook) |hook| {
                hook();
            }
            core.halted = true;
            yield_requested = true;
        },
        0x08 => svc_create_thread(core),
        0x09 => svc_start_thread(core),
        0x0A => {
            resource_limit.release(krl.THREAD_COUNT_MAX, 1);
            kern.exit_thread(@intCast(current));
            if (kern.running_thread_count == 0) {
                _ = process.terminate(&kern, @intCast(current));
                exited = true;
                if (process_hook) |hook| {
                    hook();
                }
            }
            core.halted = true;
            yield_requested = true;
        },
        0x0B => svc_sleep_thread(core),
        0x0C => {
            const index = if (thread_object(@truncate(x1))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            core.x[0] = results.SUCCESS;
            core.x[1] = @as(u32, @bitCast(kern.get_priority(index)));
        },
        0x0D => {
            const priority: i32 = @bitCast(@as(u32, @truncate(x1)));
            if (priority < kt.HIGHEST_THREAD_PRIORITY or priority > kt.LOWEST_THREAD_PRIORITY) {
                core.x[0] = results.INVALID_PRIORITY;
                return;
            }
            if (((@as(u64, 1) << @intCast(priority)) & npdm.priority_mask) == 0) {
                core.x[0] = results.INVALID_PRIORITY;
                return;
            }
            const index = if (thread_object(@truncate(x0))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            kern.set_base_priority(index, priority);
            core.x[0] = results.SUCCESS;
        },
        0x0E => {
            const index = if (thread_object(@truncate(x2))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            var ideal: i32 = 0;
            var mask: u64 = 0;
            core.x[0] = kern.get_core_mask(index, &ideal, &mask);
            core.x[1] = @as(u32, @bitCast(ideal));
            core.x[2] = mask;
        },
        0x0F => {
            var core_id: i32 = @bitCast(@as(u32, @truncate(x1)));
            var affinity = x2;
            if (core_id == -2) {
                core_id = npdm.main_thread_core;
                affinity = @as(u64, 1) << @intCast(core_id);
            } else {
                const process_core_mask: u64 = npdm.core_mask;
                if ((affinity | process_core_mask) != process_core_mask) {
                    core.x[0] = results.INVALID_CORE_ID;
                    return;
                }
                if (affinity == 0) {
                    core.x[0] = results.INVALID_COMBINATION;
                    return;
                }
                if (core_id >= 0 and core_id < NUM_CORES) {
                    if (((@as(u64, 1) << @intCast(core_id)) & affinity) == 0) {
                        core.x[0] = results.INVALID_COMBINATION;
                        return;
                    }
                } else if (core_id != kt.IDEAL_CORE_NO_UPDATE and core_id != -1) {
                    core.x[0] = results.INVALID_CORE_ID;
                    return;
                }
            }
            const index = if (thread_object(@truncate(x0))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            core.x[0] = kern.set_core_mask(index, core_id, affinity);
        },
        0x10 => core.x[0] = @as(u32, @bitCast(kern.thread(@intCast(current)).current_core)),
        0x11 => {
            const entry = if (handle_get(@truncate(x0))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            if (entry.kind != .writable_event) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            event_signal(entry.index);
            core.x[0] = results.SUCCESS;
        },
        0x12 => {
            const entry = if (handle_get(@truncate(x0))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            if (entry.kind != .writable_event and entry.kind != .event) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            event_clear(entry.index);
            core.x[0] = results.SUCCESS;
        },
        0x17 => {
            const entry = if (handle_get(@truncate(x0))) |found| found else {
                core.x[0] = results.INVALID_HANDLE;
                return;
            };
            core.x[0] = results.SUCCESS;
            if (entry.kind == .process) {
                core.x[0] = process.reset(&kern);
            } else if (entry.kind == .event) {
                if (event_signaled(entry.index)) {
                    event_clear(entry.index);
                } else {
                    core.x[0] = results.INVALID_STATE;
                }
            }
        },
        0x15 => svc_create_transfer_memory(core),
        0x51 => svc_map_transfer_memory(core),
        0x52 => svc_unmap_transfer_memory(core),
        0x4B => svc_create_code_memory(core),
        0x4C => svc_control_code_memory(core),
        0x16 => svc_close_handle(core),
        0x18 => svc_wait_synchronization(core),
        0x19 => svc_cancel_synchronization(core),
        0x1A => svc_arbitrate_lock(core),
        0x1B => svc_arbitrate_unlock(core),
        0x1C => svc_wait_process_wide_key(core),
        0x1D => svc_signal_process_wide_key(core),
        0x1E => core.x[0] = ticks,
        0x45 => {
            const index = if (event_create()) |found| found else {
                core.x[0] = results.LIMIT_REACHED;
                return;
            };
            events[index].references = 2;
            const write_handle = handle_add(.writable_event, index);
            if (write_handle == 0) {
                events[index] = .{};
                resource_limit.release(krl.EVENT_COUNT_MAX, 1);
                kern.sync_objects[SYNC_EVENT_BASE + index] = .{};
                core.x[0] = results.OUT_OF_HANDLES;
                return;
            }
            const read_handle = handle_add(.event, index);
            if (read_handle == 0) {
                _ = handle_close(write_handle);
                core.x[0] = results.OUT_OF_HANDLES;
                return;
            }
            core.x[0] = results.SUCCESS;
            core.x[1] = write_handle;
            core.x[2] = read_handle;
        },
        0x1F => svc_connect_to_named_port(core),
        0x20 => svc_send_sync_request_light(core),
        0x65 => svc_get_process_list(core),
        0x66 => svc_get_thread_list(core),
        0x57 => svc_create_device_address_space(core),
        0x58, 0x59 => svc_attach_detach_device_address_space(core),
        0x5A => svc_map_device_address_space(core, false),
        0x5B => svc_map_device_address_space(core, true),
        0x5D => svc_unmap_device_address_space(core),
        0x73 => svc_set_process_memory_permission(core),
        0x74 => svc_map_process_memory(core),
        0x75 => svc_unmap_process_memory(core),
        0x76 => svc_query_process_memory(core),
        0x77 => svc_map_process_code_memory(core),
        0x78 => svc_unmap_process_code_memory(core),
        0x21 => svc_send_sync_request(core),
        0x40 => svc_create_session(core),
        0x41 => svc_accept_session(core),
        0x42 => svc_reply_and_receive_light(core),
        0x43 => svc_reply_and_receive(core),
        0x44 => svc_reply_and_receive_with_user_buffer(core),
        0x70 => svc_create_port(core),
        0x71 => svc_manage_named_port(core),
        0x72 => svc_connect_to_port(core),
        0x22 => svc_send_sync_request_with_user_buffer(core),
        0x23 => svc_send_async_request_with_user_buffer(core),
        0x24 => {
            core.x[0] = R_SUCCESS;
            core.x[1] = 0x51;
        },
        0x25 => {
            const index = if (thread_from_handle(@truncate(x1))) |found| found else {
                core.x[0] = R_INVALID_HANDLE;
                return;
            };
            core.x[0] = R_SUCCESS;
            core.x[1] = threads[index].id;
        },
        0x26 => svc_break(core),
        0x27 => svc_output_debug_string(core),
        0x29 => svc_get_info(core),
        0x34 => svc_wait_for_address(core),
        0x35 => svc_signal_to_address(core),
        0x36 => {
            const core_id: usize = @intCast(kern.scheduler.current_core);
            if (kern.scheduler.pinned[core_id] == current) {
                process.unpin_current_thread(&kern, @intCast(current));
            }
        },
        0x2A => core.x[0] = results.SUCCESS,
        0x2B => {
            if (x1 >= 0xFFFFFFFFFFFFFFFF - x0 or x1 > (@as(u64, 1) << 39)) {
                core.x[0] = results.INVALID_CURRENT_MEMORY;
                return;
            }
            core.x[0] = results.SUCCESS;
        },
        0x6F => {
            const id: u32 = @truncate(x1);
            if (id > 2) {
                core.x[0] = results.INVALID_ENUM_VALUE;
                return;
            }
            if ((x2 & 0xFFFFFFFF) != 0) {
                core.x[0] = results.INVALID_HANDLE;
                return;
            }
            if (id < 2) {
                if (core.x[3] > 3) {
                    core.x[0] = results.INVALID_COMBINATION;
                    return;
                }
                core.x[0] = results.SUCCESS;
                if (id == 0) {
                    core.x[1] = TOTAL_PHYSICAL_MEMORY;
                } else {
                    core.x[1] = @intCast(resource_limit.get_current_value(krl.PHYSICAL_MEMORY_MAX));
                }
                return;
            }
            if (core.x[3] > 1) {
                core.x[0] = results.INVALID_COMBINATION;
                return;
            }
            core.x[0] = results.SUCCESS;
            core.x[1] = if (core.x[3] == 0) 1 else 8;
        },
        else => {
            unimplemented_svc = imm;
            core.x[0] = R_NOT_IMPLEMENTED;
            core.halted = true;
            yield_requested = true;
        },
    }
    trace_add(imm, x0, x1, x2, core.x[0]);
    if (kern.scheduler.is_scheduler_update_needed()) {
        core.halted = true;
        yield_requested = true;
    }
}

fn finish_pending(index: usize) bool {
    const t = &threads[index];
    const pending = t.pending;
    t.pending = .none;
    switch (pending) {
        .none => {},
        .wait_sync => {
            var synced: i32 = 0;
            const result = ksync.wait_result(&kern, @intCast(index), &synced);
            t.core.x[0] = if (result == results.SESSION_CLOSED) results.SUCCESS else result;
            t.core.x[1] = @as(u32, @bitCast(synced));
        },
        .wait_result => t.core.x[0] = kern.thread(@intCast(index)).wait_result,
        .sleep => {},
        .reply_receive => {
            var synced: i32 = 0;
            const result = ksync.wait_result(&kern, @intCast(index), &synced);
            return reply_receive_complete(&t.core, index, result, synced);
        },
        .light_request => {
            const result = kern.thread(@intCast(index)).wait_result;
            t.core.x[0] = result;
            if (result == results.SUCCESS) {
                for (0..7) |i| {
                    t.core.x[1 + i] = t.light_reply[i];
                }
            }
        },
        .light_receive => {
            const result = kern.thread(@intCast(index)).wait_result;
            if (result != results.SUCCESS) {
                t.core.x[0] = result;
            } else if (!light_take_request(&t.core, t.rr_server, index)) {
                ksess.sessions[t.rr_server].light_waiter = @intCast(index);
                kern.begin_wait(@intCast(index), ks.QUEUE_BASE, false);
                t.pending = .light_receive;
                return true;
            }
        },
    }
    return false;
}

fn reap_threads() void {
    for (0..MAX_THREADS) |i| {
        const t = kern.thread(@intCast(i));
        if (t.used and t.state == ks.STATE_TERMINATED and threads[i].handle_closed) {
            var running = false;
            for (0..NUM_CORES) |c| {
                if (kern.scheduler.cores[c].current_thread == i) {
                    running = true;
                }
            }
            if (!running) {
                t.used = false;
                kern.sync_objects[i] = .{};
            }
        }
    }
}

fn update_scheduler() void {
    const cur_ns = now_ns();
    kern.scheduler.ticks = cur_ns;
    if (kern.timer_count > 0) {
        if (kern.thread(kern.timer_items[0]).wake_time <= cur_ns) {
            kern.do_timer_task(cur_ns);
        }
    }
    if (cur_ns >= next_preemption_ns) {
        next_preemption_ns = cur_ns + 10000000;
        kern.scheduler.in_host_event = true;
        kern.scheduler.rotate_scheduled_queue(0, 59);
        kern.scheduler.rotate_scheduled_queue(1, 59);
        kern.scheduler.rotate_scheduled_queue(2, 59);
        kern.scheduler.rotate_scheduled_queue(3, 63);
        kern.scheduler.in_host_event = false;
    }
    _ = kern.scheduler.update_highest_priority_threads();
}

fn schedule_own_core() void {
    if (kern.scheduler.cores[tls_core].needs_scheduling) {
        _ = kern.scheduler.schedule_core(tls_core);
    }
}

pub const RunResult = enum { running, exited, fatal, unimplemented, deadlock, undefined_instruction, memory_fault };

pub var idle_consumed: u64 = 0;

var kernel_lock: sync.Mutex = .{};
var core_wake: sync.Condition = .{};
var driver_wake: sync.Condition = .{};
var cores_started: bool = false;
var frame_remaining: u64 = 0;
var core_idle: [NUM_CORES]bool = @splat(false);
var core_busy: [NUM_CORES]bool = @splat(false);
var stop_result: RunResult = .running;

fn terminal_state() RunResult {
    if (exited) {
        return .exited;
    }
    if (fatal) {
        return .fatal;
    }
    if (unimplemented_svc != 0 or unimplemented_ipc) {
        return .unimplemented;
    }
    return stop_result;
}

fn core_main(index: usize) void {
    tls_core = index;
    kernel_lock.lock();
    defer kernel_lock.unlock();
    for (0..1 << 40) |_| {
        if (frame_remaining == 0 or terminal_state() != .running) {
            core_idle[index] = false;
            core_wake.wait(&kernel_lock);
            continue;
        }
        current = tls_thread;
        kern.scheduler.current_core = @intCast(index);
        if (periodic_hook) |hook| {
            hook();
        }
        reap_threads();
        update_scheduler();
        schedule_own_core();
        for (0..NUM_CORES) |c| {
            if (c != index and kern.scheduler.cores[c].needs_scheduling) {
                core_wake.broadcast();
                break;
            }
        }
        const chosen: usize = kern.scheduler.cores[index].current_thread;
        if (chosen == kt.NONE) {
            core_idle[index] = true;
            var every_core_idle = true;
            for (0..NUM_CORES) |c| {
                if (!core_idle[c] or core_busy[c]) {
                    every_core_idle = false;
                }
            }
            if (every_core_idle) {
                driver_wake.signal();
            }
            core_wake.wait(&kernel_lock);
            core_idle[index] = false;
            continue;
        }
        core_idle[index] = false;
        if (threads[chosen].executing) {
            core_wake.timed_wait(&kernel_lock, 20000);
            continue;
        }
        tls_thread = chosen;
        current = chosen;
        last_core = index;
        const t = &threads[chosen];
        if (finish_pending(chosen)) {
            continue;
        }
        t.core.halted = false;
        yield_requested = false;
        const quantum: u64 = if (frame_remaining < 20000) frame_remaining else 20000;
        t.core.counter = ticks * INSTRUCTIONS_PER_TICK + instruction_remainder;
        t.executing = true;
        core_busy[index] = true;
        kernel_lock.unlock();
        const executed = a64.run(&t.core, quantum);
        kernel_lock.lock();
        core_busy[index] = false;
        t.executing = false;
        t.core.exclusive_valid = false;
        frame_remaining = frame_remaining - @min(frame_remaining, executed);
        instruction_remainder = instruction_remainder + executed;
        t.cpu_time = t.cpu_time + instruction_remainder / INSTRUCTIONS_PER_TICK;
        ticks = ticks + instruction_remainder / INSTRUCTIONS_PER_TICK;
        instruction_remainder = instruction_remainder % INSTRUCTIONS_PER_TICK;
        if (t.core.undefined_instruction) {
            stop_result = .undefined_instruction;
        }
        if (memory.faulted) {
            stop_result = .memory_fault;
        }
        if (kern.scheduler.is_scheduler_update_needed()) {
            core_wake.broadcast();
        }
        if (frame_remaining == 0 or terminal_state() != .running) {
            driver_wake.signal();
        }
    }
}

fn wake_cores() void {
    for (0..NUM_CORES) |c| {
        core_idle[c] = false;
    }
    core_wake.broadcast();
}

fn start_cores() void {
    if (cores_started) {
        return;
    }
    cores_started = true;
    for (0..NUM_CORES) |i| {
        sync.spawn(&core_main, i);
    }
}

pub fn stop_cores() void {
    kernel_lock.lock();
    frame_remaining = 0;
    core_wake.broadcast();
    for (0..1 << 20) |_| {
        var busy = false;
        for (0..NUM_CORES) |c| {
            if (core_busy[c]) {
                busy = true;
            }
        }
        if (!busy) {
            break;
        }
        driver_wake.timed_wait(&kernel_lock, 1000000);
    }
    kernel_lock.unlock();
}

pub fn run(budget: u64) RunResult {
    start_cores();
    kernel_lock.lock();
    defer kernel_lock.unlock();
    frame_remaining = budget;
    stop_result = .running;
    core_wake.broadcast();
    for (0..1 << 30) |_| {
        const state = terminal_state();
        if (state != .running) {
            return state;
        }
        if (frame_remaining == 0) {
            return .running;
        }
        var all_idle = true;
        for (0..NUM_CORES) |c| {
            if (!core_idle[c] or core_busy[c]) {
                all_idle = false;
            }
        }
        if (all_idle) {
            current = tls_thread;
            update_scheduler();
            var pending = false;
            for (0..NUM_CORES) |c| {
                if (kern.scheduler.cores[c].needs_scheduling) {
                    pending = true;
                }
            }
            if (pending) {
                wake_cores();
                driver_wake.timed_wait(&kernel_lock, 2000000);
                continue;
            }
            if (idle_hook) |idle| {
                if (idle()) {
                    frame_remaining = frame_remaining - @min(frame_remaining, idle_consumed * INSTRUCTIONS_PER_TICK);
                    idle_consumed = 0;
                    wake_cores();
                    driver_wake.timed_wait(&kernel_lock, 2000000);
                    continue;
                }
            }
            if (kern.timer_count > 0) {
                const wake_at = kern.thread(kern.timer_items[0]).wake_time;
                if (wake_at > now_ns() + 600000000000) {
                    return .deadlock;
                }
                const target_ticks = wake_at / 625 * 12 + (wake_at % 625) * 12 / 625 + 1;
                if (target_ticks > ticks) {
                    ticks = target_ticks;
                }
                wake_cores();
                driver_wake.timed_wait(&kernel_lock, 2000000);
                continue;
            }
            return .deadlock;
        }
        driver_wake.timed_wait(&kernel_lock, 2000000);
    }
    return .running;
}
