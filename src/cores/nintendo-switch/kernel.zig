const std = @import("std");
pub const a64 = @import("cpu.zig").a64;
const memory_module = @import("memory.zig");
const npdm_module = @import("npdm.zig");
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

pub const CURRENT_PROCESS: u32 = 0xFFFF8000;
pub const CURRENT_THREAD: u32 = 0xFFFF8001;

pub const MAX_THREADS: usize = 64;
pub const MAX_HANDLES: usize = 4096;
pub const MAX_EVENTS: usize = 256;
pub const MAX_SESSIONS: usize = 128;
pub const TICKS_PER_SECOND: u64 = 19200000;
pub const INSTRUCTIONS_PER_TICK: u64 = 64;

pub const ThreadState = enum { free, not_started, runnable, sleeping, mutex_wait, cv_wait, sync_wait, address_wait, terminated };
pub const Kind = enum(u8) { none, process, thread, event, session, shared_memory, transfer_memory };

pub const Thread = struct {
    state: ThreadState = .free,
    paused: bool = false,
    core: a64.Core = undefined,
    id: u32 = 0,
    handle: u32 = 0,
    priority: u8 = 44,
    affinity: u64 = 1,
    ideal_core: u32 = 0,
    tls: u64 = 0,
    wake_time: u64 = 0,
    has_deadline: bool = false,
    wait_address: u64 = 0,
    wait_tag: u32 = 0,
    cv_key: u64 = 0,
    wait_value: i64 = 0,
    wait_type: u32 = 0,
    wait_handles: [64]u32 = @splat(0),
    wait_count: u32 = 0,
    sequence: u64 = 0,
    sync_cancelled: bool = false,
};

pub const HandleEntry = struct {
    kind: Kind = .none,
    index: u32 = 0,
    id: u32 = 0,
};

pub const Event = struct {
    used: bool = false,
    signaled: bool = false,
};

pub const Session = struct {
    used: bool = false,
    service: u32 = 0,
    name: [16]u8 = @splat(0),
    object: u32 = 0,
    table: u32 = NO_TABLE,
};

pub const NO_TABLE: u32 = 0xFFFFFFFF;

pub const TraceEntry = struct {
    number: u32 = 0,
    thread: u32 = 0,
    x0: u64 = 0,
    x1: u64 = 0,
    x2: u64 = 0,
    result: u64 = 0,
};

pub var memory: Memory = undefined;
pub var npdm: npdm_module.Npdm = .{};
pub var threads: [MAX_THREADS]Thread = @splat(.{});
pub var handles: [MAX_HANDLES]HandleEntry = @splat(.{});
pub var events: [MAX_EVENTS]Event = @splat(.{});
pub var sessions: [MAX_SESSIONS]Session = @splat(.{});
pub const SHARED_POOL: u64 = 0x4000000000;
pub const MAX_SHARED: usize = 16;
pub const Shared = struct { used: bool = false, base: u64 = 0, size: u64 = 0 };
pub var shared: [MAX_SHARED]Shared = @splat(.{});
var shared_cursor: u64 = 0;

pub fn shared_create(size: u64) ?u32 {
    const rounded = (size + 0xFFF) & ~@as(u64, 0xFFF);
    for (0..MAX_SHARED) |i| {
        if (!shared[i].used) {
            const base = SHARED_POOL + shared_cursor;
            if (!memory.map_new(base, rounded, memory_module.PERM_READ | memory_module.PERM_WRITE, memory_module.STATE_SHARED)) {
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
    const entry = if (handle_get(@truncate(core.x[0]))) |found| found else {
        core.x[0] = R_INVALID_HANDLE;
        return;
    };
    if (entry.kind != .shared_memory) {
        core.x[0] = R_INVALID_HANDLE;
        return;
    }
    const block = shared[entry.index];
    const size = core.x[2];
    if (size > block.size or !memory.map_alias(core.x[1], block.base, size, @truncate(core.x[3]), memory_module.STATE_SHARED)) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    core.x[0] = R_SUCCESS;
}
pub var current: usize = 0;
pub var ticks: u64 = 0;
pub var instruction_remainder: u64 = 0;
pub var heap_size: u64 = 0;
pub var next_thread_id: u32 = 1;
pub var next_handle_id: u32 = 1;
pub var tls_slots: u32 = 0;
pub var stack_cursor: u64 = STACK_BASE;
pub var exited: bool = false;
pub var fatal: bool = false;
pub var unimplemented_svc: u32 = 0;
pub var unimplemented_ipc: bool = false;
pub var sequence_counter: u64 = 0;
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
    if (hist_on and current == 0) {
        var slot: usize = @intCast((address >> 2) % 8192);
        for (0..8192) |_| {
            if (hist_addr[slot] == address or hist_addr[slot] == 0) {
                break;
            }
            slot = (slot + 1) % 8192;
        }
        if (hist_addr[slot] == 0) {
            hist_addr[slot] = address;
            hist_pc[slot] = threads[current].core.pc;
        }
        hist_count[slot] = hist_count[slot] + 1;
        hist_val[slot] = value;
    }
    if (address >= watch_lo and address < watch_hi and watch_count < 64) {
        watch_log[watch_count] = .{ threads[current].core.pc, address, value };
        watch_count = watch_count + 1;
    }
    if (memory.faulted) {
        threads[current].core.halted = true;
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
        wwatch_log[wwatch_count] = .{ threads[current].core.pc, address, value, threads[current].id };
        wwatch_count = wwatch_count + 1;
    }
    if (memory.faulted) {
        threads[current].core.halted = true;
    }
}

fn bus_read128(address: u64) u128 {
    return memory.read128(address);
}

fn bus_write128(address: u64, value: u128) void {
    memory.write128(address, value);
}

const bus: a64.Bus = .{ .read = &bus_read, .write = &bus_write, .read128 = &bus_read128, .write128 = &bus_write128, .svc = &svc_entry };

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
    for (1..MAX_HANDLES) |i| {
        if (handles[i].kind == .none) {
            const id = next_handle_id;
            next_handle_id = next_handle_id + 1;
            if (next_handle_id >= 0x7FFF) {
                next_handle_id = 1;
            }
            handles[i] = .{ .kind = kind, .index = index, .id = id };
            return (id << 15) | @as(u32, @intCast(i));
        }
    }
    return 0;
}

pub fn handle_get(handle: u32) ?*HandleEntry {
    const index: usize = handle & 0x7FFF;
    const id = (handle >> 15) & 0x7FFF;
    if (index == 0 or index >= MAX_HANDLES) {
        return null;
    }
    if (handles[index].kind == .none or handles[index].id != id) {
        return null;
    }
    return &handles[index];
}

pub fn handle_close(handle: u32) bool {
    const entry = if (handle_get(handle)) |found| found else return false;
    if (entry.kind == .shared_memory) {
        shared[entry.index].used = false;
    }
    if (entry.kind == .session) {
        sessions[entry.index].used = false;
    } else if (entry.kind == .event) {
        events[entry.index].used = false;
    }
    entry.* = .{};
    return true;
}

pub fn event_create() ?u32 {
    for (0..MAX_EVENTS) |i| {
        if (!events[i].used) {
            events[i] = .{ .used = true, .signaled = false };
            return @intCast(i);
        }
    }
    return null;
}

fn thread_alloc() ?usize {
    for (0..MAX_THREADS) |i| {
        if (threads[i].state == .free) {
            return i;
        }
    }
    return null;
}

fn tls_alloc() u64 {
    const slot = tls_slots;
    tls_slots = tls_slots + 1;
    const address = TLS_BASE + @as(u64, slot) * 0x200;
    if ((slot % 8) == 0) {
        _ = memory.map_new(address, 0x1000, memory_module.PERM_READ | memory_module.PERM_WRITE, memory_module.STATE_THREAD_LOCAL);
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
    t.priority = priority;
    t.affinity = @as(u64, 1) << @as(u6, @intCast(core_id & 63));
    t.ideal_core = core_id & 3;
    t.tls = tls_alloc();
    t.core.tpidrro_el0 = t.tls;
    t.core.pc = entry;
    t.core.sp = stack_top;
    t.core.x[0] = argument;
    t.handle = handle_add(.thread, @intCast(index));
    t.core.x[1] = t.handle;
    t.state = .not_started;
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
    if (!memory.map_new(base + text.memory_offset, text_size, code_perm, memory_module.STATE_CODE)) {
        return null;
    }
    if (ro_size != 0 and !memory.map_new(base + ro_start, ro_size, memory_module.PERM_READ, memory_module.STATE_CODE)) {
        return null;
    }
    if (data_size != 0 and !memory.map_new(base + data_start, data_size, rw, memory_module.STATE_CODE_DATA)) {
        return null;
    }
    _ = memory.write_force(base + text.memory_offset, image[text.memory_offset .. text.memory_offset + text.size]);
    _ = memory.write_force(base + ro_start, image[ro_start .. ro_start + ro.size]);
    _ = memory.write_force(base + data_start, image[data_start .. data_start + dat.size]);
    std.heap.page_allocator.free(image);
    return base + align_up(size, 0x1000);
}

pub fn boot(exefs: *const pfs.Container) bool {
    memory = Memory.init(std.heap.page_allocator);
    a64.jit_module.generation_source = &memory_module.code_generation;
    a64.jit_module.fastmem_base = memory_module.arena;
    const npdm_index = if (exefs.find("main.npdm")) |found| found else return false;
    npdm = if (npdm_module.parse(exefs.bytes(npdm_index))) |found| found else return false;
    program_id = npdm.title_id;
    const modules = [_][]const u8{ "rtld", "main", "subsdk0", "subsdk1", "subsdk2", "subsdk3", "subsdk4", "subsdk5", "subsdk6", "subsdk7", "subsdk8", "subsdk9", "sdk" };
    var next = CODE_BASE;
    for (modules) |name| {
        const index = if (exefs.find(name)) |found| found else continue;
        next = if (map_module(exefs.bytes(index), next)) |end| end else return false;
    }
    code_end = next;
    var stack_size: u64 = align_up(npdm.main_stack_size, 0x1000);
    if (stack_size == 0) {
        stack_size = 0x100000;
    }
    const rw = memory_module.PERM_READ | memory_module.PERM_WRITE;
    if (!memory.map_new(stack_cursor, stack_size, rw, memory_module.STATE_STACK)) {
        return false;
    }
    const top = stack_cursor + stack_size;
    stack_cursor = top + 0x10000;
    const main_index = if (thread_create(CODE_BASE, 0, top, npdm.main_thread_priority, npdm.main_thread_core)) |found| found else return false;
    threads[main_index].state = .runnable;
    threads[main_index].core.x[0] = 0;
    current = main_index;
    return true;
}

fn trace_add(number: u32, x0: u64, x1: u64, x2: u64, result: u64) void {
    trace[trace_count % trace.len] = .{ .number = number, .thread = threads[current].id, .x0 = x0, .x1 = x1, .x2 = x2, .result = result };
    trace_count = trace_count + 1;
}

fn wake(index: usize, result: u64, out1: u64) void {
    const t = &threads[index];
    t.core.x[0] = result;
    t.core.x[1] = out1;
    t.state = .runnable;
    t.has_deadline = false;
}

fn block_current(state: ThreadState) void {
    threads[current].state = state;
    threads[current].core.halted = true;
    yield_requested = true;
}

fn read32(address: u64) u32 {
    return @truncate(memory.read(address, 4));
}

fn write32(address: u64, value: u32) void {
    memory.write(address, 4, value);
}

fn priority_less(a: usize, b: usize) bool {
    if (threads[a].priority != threads[b].priority) {
        return threads[a].priority < threads[b].priority;
    }
    return threads[a].sequence < threads[b].sequence;
}

fn find_waiter(state: ThreadState, address: u64) ?usize {
    var best: ?usize = null;
    for (0..MAX_THREADS) |i| {
        if (threads[i].state != state) {
            continue;
        }
        if (threads[i].wait_address != address) {
            continue;
        }
        if (best) |b| {
            if (priority_less(i, b)) {
                best = i;
            }
        } else {
            best = i;
        }
    }
    return best;
}

fn count_waiters(state: ThreadState, address: u64) u32 {
    var count: u32 = 0;
    for (0..MAX_THREADS) |i| {
        if (threads[i].state == state and threads[i].wait_address == address) {
            count = count + 1;
        }
    }
    return count;
}

fn mutex_unlock(address: u64) void {
    if (find_waiter(.mutex_wait, address)) |next| {
        const remaining = count_waiters(.mutex_wait, address) - 1;
        var value = threads[next].wait_tag;
        if (remaining > 0) {
            value = value | 0x40000000;
        }
        write32(address, value);
        wake(next, R_SUCCESS, 0);
    } else {
        write32(address, 0);
    }
}

fn svc_arbitrate_lock(core: *a64.Core) void {
    const owner: u32 = @truncate(core.x[0]);
    const address = core.x[1];
    const tag: u32 = @truncate(core.x[2]);
    if ((address & 3) != 0) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    const value = read32(address);
    if (value != (owner | 0x40000000)) {
        core.x[0] = R_SUCCESS;
        return;
    }
    const t = &threads[current];
    t.wait_address = address;
    t.wait_tag = tag;
    sequence_counter = sequence_counter + 1;
    t.sequence = sequence_counter;
    block_current(.mutex_wait);
}

fn svc_arbitrate_unlock(core: *a64.Core) void {
    const address = core.x[0];
    if ((address & 3) != 0) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    mutex_unlock(address);
    core.x[0] = R_SUCCESS;
}

fn svc_wait_process_wide_key(core: *a64.Core) void {
    const address = core.x[0];
    const key = core.x[1];
    const tag: u32 = @truncate(core.x[2]);
    const timeout: i64 = @bitCast(core.x[3]);
    if ((address & 3) != 0) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    mutex_unlock(address);
    const t = &threads[current];
    t.wait_address = address;
    t.cv_key = key;
    t.wait_tag = tag;
    sequence_counter = sequence_counter + 1;
    t.sequence = sequence_counter;
    if (timeout >= 0) {
        t.has_deadline = true;
        t.wake_time = deadline_after(@intCast(timeout));
        if (timeout == 0) {
            t.has_deadline = false;
            core.x[0] = R_TIMED_OUT;
            return;
        }
    } else {
        t.has_deadline = false;
    }
    block_current(.cv_wait);
}

fn mutex_relock(index: usize) void {
    const t = &threads[index];
    const value = read32(t.wait_address);
    if (value == 0) {
        write32(t.wait_address, t.wait_tag);
        t.state = .runnable;
        t.has_deadline = false;
    } else {
        write32(t.wait_address, value | 0x40000000);
        t.state = .mutex_wait;
        t.has_deadline = false;
        t.cv_key = 0;
    }
}

fn svc_signal_process_wide_key(core: *a64.Core) void {
    const key = core.x[0];
    const count: i32 = @bitCast(@as(u32, @truncate(core.x[1])));
    var remaining = count;
    for (0..MAX_THREADS) |_| {
        if (remaining == 0) {
            break;
        }
        var best: ?usize = null;
        for (0..MAX_THREADS) |i| {
            if (threads[i].state != .cv_wait or threads[i].cv_key != key) {
                continue;
            }
            if (best) |b| {
                if (priority_less(i, b)) {
                    best = i;
                }
            } else {
                best = i;
            }
        }
        const chosen = if (best) |found| found else break;
        threads[chosen].core.x[0] = R_SUCCESS;
        mutex_relock(chosen);
        if (count > 0) {
            remaining = remaining - 1;
        }
    }
    core.x[0] = R_SUCCESS;
}

fn handle_signaled(handle: u32) ?bool {
    if (handle == CURRENT_PROCESS) {
        return false;
    }
    const entry = if (handle_get(handle)) |found| found else return null;
    switch (entry.kind) {
        .thread => return threads[entry.index].state == .terminated,
        .event => return events[entry.index].signaled,
        .process => return false,
        else => return false,
    }
}

fn svc_wait_synchronization(core: *a64.Core) void {
    const pointer = core.x[1];
    const count: u32 = @truncate(core.x[2]);
    const timeout: i64 = @bitCast(core.x[3]);
    if (count > 64) {
        core.x[0] = R_OUT_OF_RANGE_SYNC;
        return;
    }
    if (threads[current].sync_cancelled) {
        threads[current].sync_cancelled = false;
        core.x[0] = R_CANCELLED;
        core.x[1] = 0;
        return;
    }
    var list: [64]u32 = undefined;
    for (0..count) |i| {
        list[i] = read32(pointer + i * 4);
    }
    for (0..count) |i| {
        const signaled = if (handle_signaled(list[i])) |value| value else {
            core.x[0] = R_INVALID_HANDLE;
            core.x[1] = 0;
            return;
        };
        if (signaled) {
            core.x[0] = R_SUCCESS;
            core.x[1] = i;
            return;
        }
    }
    if (timeout == 0) {
        core.x[0] = R_TIMED_OUT;
        return;
    }
    const t = &threads[current];
    t.wait_count = count;
    for (0..count) |i| {
        t.wait_handles[i] = list[i];
    }
    if (timeout > 0) {
        t.has_deadline = true;
        t.wake_time = deadline_after(@intCast(timeout));
    } else {
        t.has_deadline = false;
    }
    block_current(.sync_wait);
}

const R_OUT_OF_RANGE_SYNC: u64 = 0xEE01;

fn svc_cancel_synchronization(core: *a64.Core) void {
    const index = if (thread_from_handle(@truncate(core.x[0]))) |found| found else {
        core.x[0] = R_INVALID_HANDLE;
        return;
    };
    if (threads[index].state == .sync_wait) {
        wake(index, R_CANCELLED, 0);
    } else {
        threads[index].sync_cancelled = true;
    }
    core.x[0] = R_SUCCESS;
}

fn svc_sleep_thread(core: *a64.Core) void {
    const ns: i64 = @bitCast(core.x[0]);
    if (ns <= 0) {
        threads[current].core.halted = true;
        yield_requested = true;
        sequence_counter = sequence_counter + 1;
        threads[current].sequence = sequence_counter;
        return;
    }
    const t = &threads[current];
    t.has_deadline = true;
    t.wake_time = deadline_after(@intCast(ns));
    block_current(.sleeping);
}

fn svc_set_heap_size(core: *a64.Core) void {
    const size = core.x[1];
    if ((size & 0x1FFFFF) != 0 or size > HEAP_SIZE_LIMIT) {
        core.x[0] = R_INVALID_SIZE;
        return;
    }
    const rw = memory_module.PERM_READ | memory_module.PERM_WRITE;
    if (size > heap_size) {
        if (!memory.map_new(HEAP_BASE + heap_size, size - heap_size, rw, memory_module.STATE_NORMAL)) {
            core.x[0] = R_OUT_OF_MEMORY;
            return;
        }
    } else if (size < heap_size) {
        memory.unmap(HEAP_BASE + size, heap_size - size);
    }
    heap_size = size;
    core.x[0] = R_SUCCESS;
    core.x[1] = HEAP_BASE;
}

fn svc_query_memory(core: *a64.Core) void {
    const info = core.x[0];
    const address = core.x[2];
    var region = memory.query(address);
    if (address >= (@as(u64, 1) << 39)) {
        region = .{ .base = @as(u64, 1) << 39, .size = 0xFFFFFF8000000000, .state = 3, .attr = 0, .perm = 0 };
    }
    memory.write(info + 0, 8, region.base);
    memory.write(info + 8, 8, region.size);
    memory.write(info + 16, 4, region.state);
    memory.write(info + 20, 4, region.attr);
    memory.write(info + 24, 4, region.perm);
    memory.write(info + 28, 4, 0);
    memory.write(info + 32, 4, 0);
    memory.write(info + 36, 4, 0);
    core.x[0] = R_SUCCESS;
    core.x[1] = 0;
}

fn used_memory() u64 {
    return (code_end - CODE_BASE) + heap_size + 0x100000;
}

fn svc_get_info(core: *a64.Core) void {
    const kind: u32 = @truncate(core.x[1]);
    const handle: u32 = @truncate(core.x[2]);
    const subtype = core.x[3];
    var value: u64 = 0;
    switch (kind) {
        0 => value = npdm.core_mask,
        1 => value = npdm.priority_mask,
        2 => value = ALIAS_BASE,
        3 => value = ALIAS_SIZE,
        4 => value = HEAP_BASE,
        5 => value = HEAP_SIZE_LIMIT,
        6 => value = 0xCD500000,
        7 => value = used_memory(),
        8 => value = 0,
        9 => value = 0,
        10 => value = 0,
        11 => {
            if (subtype > 3) {
                core.x[0] = R_INVALID_COMBINATION;
                return;
            }
            const table = [4]u64{ 0x1234567812345678, 0x2345678923456789, 0x3456789A3456789A, 0x456789AB456789AB };
            value = table[subtype];
        },
        12 => value = CODE_BASE,
        13 => value = ASLR_SIZE,
        14 => value = STACK_BASE,
        15 => value = STACK_REGION_SIZE,
        16 => value = npdm.system_resource_size,
        17 => value = 0,
        18 => value = program_id,
        20 => value = threads[current].tls + 0x200,
        21 => value = 0xCD500000,
        22 => value = used_memory(),
        23 => value = 1,
        24 => value = 0x100,
        25 => value = ticks,
        26 => value = 1,
        28 => value = 0,
        else => {
            core.x[0] = R_INVALID_ENUM_VALUE;
            return;
        },
    }
    _ = handle;
    core.x[0] = R_SUCCESS;
    core.x[1] = value;
}

fn svc_create_thread(core: *a64.Core) void {
    const entry = core.x[1];
    const argument = core.x[2];
    const stack_top = core.x[3];
    const priority: u32 = @truncate(core.x[4]);
    const core_id: i32 = @bitCast(@as(u32, @truncate(core.x[5])));
    if (priority > 63) {
        core.x[0] = R_INVALID_PRIORITY;
        return;
    }
    var cid: u32 = 0;
    if (core_id >= 0) {
        cid = @intCast(core_id);
    }
    const index = if (thread_create(entry, argument, stack_top, @intCast(priority), cid)) |found| found else {
        core.x[0] = R_OUT_OF_RESOURCE;
        return;
    };
    core.x[0] = R_SUCCESS;
    core.x[1] = threads[index].handle;
}

fn svc_start_thread(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const entry = if (handle_get(handle)) |found| found else {
        core.x[0] = R_INVALID_HANDLE;
        return;
    };
    if (entry.kind != .thread) {
        core.x[0] = R_INVALID_HANDLE;
        return;
    }
    const t = &threads[entry.index];
    if (t.state != .not_started) {
        core.x[0] = R_INVALID_STATE;
        return;
    }
    sequence_counter = sequence_counter + 1;
    t.sequence = sequence_counter;
    t.state = .runnable;
    core.x[0] = R_SUCCESS;
}

fn thread_from_handle(handle: u32) ?usize {
    if (handle == CURRENT_THREAD) {
        return current;
    }
    const entry = if (handle_get(handle)) |found| found else return null;
    if (entry.kind != .thread) {
        return null;
    }
    return entry.index;
}

fn svc_connect_to_named_port(core: *a64.Core) void {
    const pointer = core.x[1];
    var name: [16]u8 = @splat(0);
    for (0..12) |i| {
        name[i] = @truncate(memory.read(pointer + i, 1));
        if (name[i] == 0) {
            break;
        }
    }
    for (0..MAX_SESSIONS) |i| {
        if (!sessions[i].used) {
            sessions[i] = .{ .used = true, .service = 1, .name = name, .object = 0 };
            core.x[0] = R_SUCCESS;
            core.x[1] = handle_add(.session, @intCast(i));
            return;
        }
    }
    core.x[0] = R_OUT_OF_RESOURCE;
}

fn svc_send_sync_request(core: *a64.Core) void {
    const handle: u32 = @truncate(core.x[0]);
    const entry = if (handle_get(handle)) |found| found else {
        core.x[0] = R_INVALID_HANDLE;
        return;
    };
    if (entry.kind != .session) {
        core.x[0] = R_INVALID_HANDLE;
        return;
    }
    if (ipc_hook) |hook| {
        if (hook(entry.index, threads[current].tls)) {
            core.x[0] = R_SUCCESS;
            return;
        }
    }
    unimplemented_ipc = true;
    core.x[0] = R_NOT_IMPLEMENTED;
}

fn svc_wait_for_address(core: *a64.Core) void {
    const address = core.x[0];
    const kind: u32 = @truncate(core.x[1]);
    const value: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    const timeout: i64 = @bitCast(core.x[3]);
    if ((address & 3) != 0) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    const current_value: i32 = @bitCast(read32(address));
    var should_wait = false;
    switch (kind) {
        0 => should_wait = current_value < value,
        1 => {
            should_wait = current_value < value;
            if (should_wait) {
                write32(address, @bitCast(current_value - 1));
            }
        },
        2 => should_wait = current_value == value,
        else => {
            core.x[0] = R_INVALID_ENUM_VALUE;
            return;
        },
    }
    if (!should_wait) {
        core.x[0] = R_INVALID_STATE;
        return;
    }
    if (timeout == 0) {
        core.x[0] = R_TIMED_OUT;
        return;
    }
    const t = &threads[current];
    t.wait_address = address;
    sequence_counter = sequence_counter + 1;
    t.sequence = sequence_counter;
    if (timeout > 0) {
        t.has_deadline = true;
        t.wake_time = deadline_after(@intCast(timeout));
    } else {
        t.has_deadline = false;
    }
    block_current(.address_wait);
}

fn svc_signal_to_address(core: *a64.Core) void {
    const address = core.x[0];
    const kind: u32 = @truncate(core.x[1]);
    const value: i32 = @bitCast(@as(u32, @truncate(core.x[2])));
    const count: i32 = @bitCast(@as(u32, @truncate(core.x[3])));
    if ((address & 3) != 0) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    const current_value: i32 = @bitCast(read32(address));
    if (kind == 1 or kind == 2) {
        if (current_value != value) {
            core.x[0] = R_INVALID_STATE;
            return;
        }
    }
    var waiting: i32 = 0;
    for (0..MAX_THREADS) |i| {
        if (threads[i].state == .address_wait and threads[i].wait_address == address) {
            waiting = waiting + 1;
        }
    }
    if (kind == 1) {
        write32(address, @bitCast(current_value + 1));
    } else if (kind == 2) {
        var new_value = current_value;
        if (count <= 0) {
            if (waiting > 0) {
                new_value = current_value - 1;
            }
        } else if (waiting < count) {
            new_value = current_value + 1;
        } else {
            new_value = current_value;
        }
        if (new_value != current_value) {
            write32(address, @bitCast(new_value));
        }
    }
    var remaining = count;
    for (0..MAX_THREADS) |_| {
        if (remaining == 0) {
            break;
        }
        var best: ?usize = null;
        for (0..MAX_THREADS) |i| {
            if (threads[i].state != .address_wait or threads[i].wait_address != address) {
                continue;
            }
            if (best) |b| {
                if (priority_less(i, b)) {
                    best = i;
                }
            } else {
                best = i;
            }
        }
        const chosen = if (best) |found| found else break;
        wake(chosen, R_SUCCESS, 0);
        if (count > 0) {
            remaining = remaining - 1;
        }
    }
    core.x[0] = R_SUCCESS;
}

fn svc_map_memory(core: *a64.Core) void {
    const dst = core.x[0];
    const src = core.x[1];
    const size = core.x[2];
    if (((dst | src | size) & 0xFFF) != 0 or size == 0) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    const rw = memory_module.PERM_READ | memory_module.PERM_WRITE;
    if (!memory.map_alias(dst, src, size, rw, memory_module.STATE_STACK)) {
        core.x[0] = R_INVALID_CURRENT_MEMORY;
        return;
    }
    _ = memory.protect(src, size, 0);
    memory.set_state(src, size, memory_module.STATE_ALIAS);
    core.x[0] = R_SUCCESS;
}

fn svc_unmap_memory(core: *a64.Core) void {
    const dst = core.x[0];
    const src = core.x[1];
    const size = core.x[2];
    memory.unmap(dst, size);
    _ = memory.protect(src, size, memory_module.PERM_READ | memory_module.PERM_WRITE);
    memory.set_state(src, size, memory_module.STATE_NORMAL);
    core.x[0] = R_SUCCESS;
}

fn svc_set_memory_permission(core: *a64.Core) void {
    const address = core.x[0];
    const size = core.x[1];
    const perm: u8 = @truncate(core.x[2]);
    if (!memory.protect(address, size, perm)) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    core.x[0] = R_SUCCESS;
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
    if (((address | size) & 0xFFF) != 0 or size == 0) {
        core.x[0] = R_INVALID_ADDRESS;
        return;
    }
    const pages: usize = @intCast(size >> 12);
    for (0..pages) |i| {
        if (memory.query(address + i * 0x1000).state == memory_module.STATE_FREE) {
            _ = memory.map_new(address + i * 0x1000, 0x1000, memory_module.PERM_READ | memory_module.PERM_WRITE, memory_module.STATE_NORMAL);
        }
    }
    core.x[0] = R_SUCCESS;
}

fn svc_entry(core: *a64.Core, imm: u32) void {
    const x0 = core.x[0];
    const x1 = core.x[1];
    const x2 = core.x[2];
    switch (imm) {
        0x01 => svc_set_heap_size(core),
        0x02 => svc_set_memory_permission(core),
        0x03 => {
            memory.set_attr(x0, x1, @truncate(x2), @truncate(core.x[3]));
            core.x[0] = R_SUCCESS;
        },
        0x04 => svc_map_memory(core),
        0x13 => svc_map_shared_memory(core),
        0x2C => svc_map_physical_memory(core),
        0x2D => {
            memory.unmap(x0, x1);
            core.x[0] = R_SUCCESS;
        },
        0x32 => {
            const entry = if (handle_get(@truncate(x0))) |found| found else {
                core.x[0] = R_INVALID_HANDLE;
                return;
            };
            if (entry.kind != .thread) {
                core.x[0] = R_INVALID_HANDLE;
                return;
            }
            threads[entry.index].paused = (x1 == 1);
            core.x[0] = R_SUCCESS;
        },
        0x33 => {
            const entry = if (handle_get(@truncate(core.x[1]))) |found| found else {
                core.x[0] = R_INVALID_HANDLE;
                return;
            };
            if (entry.kind != .thread) {
                core.x[0] = R_INVALID_HANDLE;
                return;
            }
            const target = &threads[entry.index].core;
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
        0x14 => {
            memory.unmap(core.x[1], core.x[2]);
            core.x[0] = R_SUCCESS;
        },
        0x05 => svc_unmap_memory(core),
        0x06 => svc_query_memory(core),
        0x07 => {
            exited = true;
            core.halted = true;
            yield_requested = true;
        },
        0x08 => svc_create_thread(core),
        0x09 => svc_start_thread(core),
        0x0A => {
            threads[current].state = .terminated;
            core.halted = true;
            yield_requested = true;
        },
        0x0B => svc_sleep_thread(core),
        0x0C => {
            const index = if (thread_from_handle(@truncate(x1))) |found| found else {
                core.x[0] = R_INVALID_HANDLE;
                return;
            };
            core.x[0] = R_SUCCESS;
            core.x[1] = threads[index].priority;
        },
        0x0D => {
            const index = if (thread_from_handle(@truncate(x0))) |found| found else {
                core.x[0] = R_INVALID_HANDLE;
                return;
            };
            threads[index].priority = @truncate(x1);
            core.x[0] = R_SUCCESS;
        },
        0x0E => {
            core.x[0] = R_SUCCESS;
            core.x[1] = 0;
            core.x[2] = npdm.core_mask;
        },
        0x0F => {
            const entry = if (handle_get(@truncate(x0))) |found| found else {
                core.x[0] = R_INVALID_HANDLE;
                return;
            };
            if (entry.kind != .thread) {
                core.x[0] = R_INVALID_HANDLE;
                return;
            }
            const ideal: i32 = @bitCast(@as(u32, @truncate(x1)));
            if (ideal >= 0 and ideal < 4) {
                threads[entry.index].ideal_core = @intCast(ideal);
            } else if ((x2 & 15) != 0) {
                threads[entry.index].ideal_core = @ctz(@as(u32, @truncate(x2 & 15)));
            }
            threads[entry.index].affinity = x2;
            core.x[0] = R_SUCCESS;
        },
        0x10 => core.x[0] = threads[current].ideal_core,
        0x11 => {
            const entry = if (handle_get(@truncate(x0))) |found| found else {
                core.x[0] = R_INVALID_HANDLE;
                return;
            };
            if (entry.kind == .event) {
                events[entry.index].signaled = true;
            }
            core.x[0] = R_SUCCESS;
        },
        0x12, 0x17 => {
            const entry = if (handle_get(@truncate(x0))) |found| found else {
                core.x[0] = R_INVALID_HANDLE;
                return;
            };
            if (entry.kind == .event) {
                events[entry.index].signaled = false;
            }
            core.x[0] = R_SUCCESS;
        },
        0x15 => {
            core.x[1] = handle_add(.transfer_memory, 0);
            core.x[0] = R_SUCCESS;
        },
        0x16 => svc_close_handle(core),
        0x18 => svc_wait_synchronization(core),
        0x19 => svc_cancel_synchronization(core),
        0x1A => svc_arbitrate_lock(core),
        0x1B => svc_arbitrate_unlock(core),
        0x1C => svc_wait_process_wide_key(core),
        0x1D => svc_signal_process_wide_key(core),
        0x1E => core.x[0] = ticks,
        0x1F => svc_connect_to_named_port(core),
        0x21 => svc_send_sync_request(core),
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
        0x36 => core.x[0] = R_SUCCESS,
        else => {
            unimplemented_svc = imm;
            core.x[0] = R_NOT_IMPLEMENTED;
            core.halted = true;
            yield_requested = true;
        },
    }
    trace_add(imm, x0, x1, x2, core.x[0]);
}

fn poll_waiters() void {
    for (0..MAX_THREADS) |i| {
        const t = &threads[i];
        if (t.state == .sync_wait) {
            var signaled: ?u32 = null;
            for (0..t.wait_count) |k| {
                const result = handle_signaled(t.wait_handles[k]);
                if (result) |is_signaled| {
                    if (is_signaled) {
                        signaled = @intCast(k);
                        break;
                    }
                }
            }
            if (signaled) |k| {
                wake(i, R_SUCCESS, k);
            } else if (t.has_deadline and now_ns() >= t.wake_time) {
                wake(i, R_TIMED_OUT, 0);
            }
        } else if (t.state == .sleeping) {
            if (now_ns() >= t.wake_time) {
                wake(i, R_SUCCESS, 0);
            }
        } else if (t.state == .cv_wait) {
            if (t.has_deadline and now_ns() >= t.wake_time) {
                wake(i, R_TIMED_OUT, 0);
            }
        } else if (t.state == .address_wait) {
            if (t.has_deadline and now_ns() >= t.wake_time) {
                wake(i, R_TIMED_OUT, 0);
            }
        }
    }
}

fn next_wake_time() ?u64 {
    var best: ?u64 = null;
    for (0..MAX_THREADS) |i| {
        const t = &threads[i];
        if (t.has_deadline and (t.state == .sleeping or t.state == .sync_wait or t.state == .cv_wait or t.state == .address_wait)) {
            if (best) |b| {
                if (t.wake_time < b) {
                    best = t.wake_time;
                }
            } else {
                best = t.wake_time;
            }
        }
    }
    return best;
}

fn pick_thread() ?usize {
    var best: ?usize = null;
    for (0..MAX_THREADS) |i| {
        if (threads[i].state != .runnable or threads[i].paused) {
            continue;
        }
        if (best) |b| {
            if (threads[i].sequence < threads[b].sequence) {
                best = i;
            }
        } else {
            best = i;
        }
    }
    return best;
}

pub const RunResult = enum { running, exited, fatal, unimplemented, deadlock, undefined_instruction, memory_fault };

pub var idle_consumed: u64 = 0;

pub fn run(budget: u64) RunResult {
    var remaining = budget;
    for (0..1 << 30) |_| {
        if (exited) {
            return .exited;
        }
        if (fatal) {
            return .fatal;
        }
        if (unimplemented_svc != 0 or unimplemented_ipc) {
            return .unimplemented;
        }
        if (remaining == 0) {
            return .running;
        }
        if (periodic_hook) |hook| {
            hook();
        }
        poll_waiters();
        const chosen = if (pick_thread()) |found| found else {
            if (idle_hook) |idle| {
                if (idle()) {
                    remaining = remaining - @min(remaining, idle_consumed * INSTRUCTIONS_PER_TICK);
                    idle_consumed = 0;
                    continue;
                }
            }
            if (next_wake_time()) |wake_at| {
                if (wake_at > now_ns() + 600000000000) {
                    return .deadlock;
                }
                const target_ticks = wake_at / 625 * 12 + (wake_at % 625) * 12 / 625 + 1;
                if (target_ticks > ticks) {
                    ticks = target_ticks;
                }
                continue;
            }
            return .deadlock;
        };
        current = chosen;
        const t = &threads[chosen];
        t.core.halted = false;
        yield_requested = false;
        const quantum: u64 = if (remaining < 20000) remaining else 20000;
        t.core.counter = ticks * INSTRUCTIONS_PER_TICK + instruction_remainder;
        const executed = a64.run(&t.core, quantum);
        t.core.exclusive_valid = false;
        remaining = remaining - @min(remaining, executed);
        instruction_remainder = instruction_remainder + executed;
        ticks = ticks + instruction_remainder / INSTRUCTIONS_PER_TICK;
        instruction_remainder = instruction_remainder % INSTRUCTIONS_PER_TICK;
        if (t.core.undefined_instruction) {
            return .undefined_instruction;
        }
        if (memory.faulted) {
            return .memory_fault;
        }
        if (t.state == .runnable and !yield_requested) {
            sequence_counter = sequence_counter + 1;
            t.sequence = sequence_counter;
        }
    }
    return .running;
}
