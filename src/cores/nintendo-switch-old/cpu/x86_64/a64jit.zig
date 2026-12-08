const std = @import("std");
const builtin = @import("builtin");
const x = @import("x86emit.zig");
const a64 = @import("a64.zig");
pub const native = @import("a64native.zig");
const core_module = @import("a64core.zig");
const sync = @import("../../sync.zig");

const Core = core_module.Core;

extern "c" fn mmap(address: ?*anyopaque, length: usize, protection: c_int, flags: c_int, descriptor: c_int, offset: i64) ?*anyopaque;

const CODE_SIZE: usize = 1024 * 1024 * 1024;
const BLOCK_LIMIT: usize = 1 << 21;
const TABLE_BITS = 21;
const MAX_INSTRUCTIONS: u32 = 48;
const BLOCK_SPACE: usize = 48 * 1024;

const Block = struct {
    pc: u64 = 0,
    body: usize = 0,
    count: u32 = 0,
    verifiable: bool = true,
};

pub var enabled: bool = false;
pub var verify: bool = false;
pub var verify_start: u64 = 0;
pub var verify_only: u64 = 0;
pub var verify_failures: u32 = 0;
pub var verify_q: [8][4]u64 = @splat(@splat(0));
pub var verify_report: [8][3]u64 = @splat(@splat(0));
pub var generation_source: ?*const u64 = null;
pub var fastmem_base: usize = 0;

const SigAction = extern struct { handler: ?*const fn (c_int, *anyopaque, *anyopaque) callconv(.c) void, mask: [16]u64, flags: c_int, restorer: ?*anyopaque };
extern "c" fn sigaction(signal: c_int, action: *const SigAction, previous: ?*SigAction) c_int;

fn on_fault(signal: c_int, info: *anyopaque, context: *anyopaque) callconv(.c) void {
    _ = info;
    const slot: *usize = @ptrFromInt(@intFromPtr(context) + 168);
    const rip = slot.*;
    var low: usize = 0;
    const fault_total = @atomicLoad(usize, &native.fault_count, .acquire);
    var high: usize = fault_total;
    for (0..32) |_| {
        if (low >= high) {
            break;
        }
        const middle = (low + high) / 2;
        if (native.fault_table[middle].to <= rip) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    if (low < fault_total and native.fault_table[low].from <= rip and rip < native.fault_table[low].to) {
        slot.* = native.fault_table[low].stub;
        return;
    }
    const default: SigAction = .{ .handler = null, .mask = @splat(0), .flags = 0, .restorer = null };
    _ = sigaction(signal, &default, null);
}

var generation_seen: u64 = 0;
var translate_lock: sync.Mutex = .{};
var flush_lock: sync.RwLock = .{};
var flush_needed: bool = false;
var flush_epoch: u64 = 0;
var code_base: [*]u8 = undefined;
var code_used: usize = 0;
var ready: bool = false;
var table: [1 << TABLE_BITS]?*Block = @splat(null);
var blocks: [BLOCK_LIMIT]Block = undefined;
var block_count: usize = 0;

pub var translated: u64 = 0;
pub var flushes: u64 = 0;
pub var fallbacks: u64 = 0;

pub fn start() void {
    if (builtin.os.tag != .linux or builtin.cpu.arch != .x86_64) {
        return;
    }
    var eax: u32 = 1;
    var ecx: u32 = 0;
    asm volatile ("cpuid"
        : [eax] "+{eax}" (eax),
          [ecx] "={ecx}" (ecx),
        :
        : .{ .ebx = true, .edx = true });
    if (((ecx >> 12) & 1) == 0) {
        return;
    }
    if (ready) {
        enabled = true;
        return;
    }
    flush_lock.init();
    const found = mmap(null, CODE_SIZE, 7, 0x22, -1, 0);
    if (found == null or @intFromPtr(found.?) == ~@as(usize, 0)) {
        return;
    }
    code_base = @ptrCast(found.?);
    const action: SigAction = .{ .handler = &on_fault, .mask = @splat(0), .flags = 4, .restorer = null };
    _ = sigaction(11, &action, null);
    make_thunk();
    ready = true;
    enabled = true;
}

fn flush() void {
    code_used = 256;
    @atomicStore(usize, &native.fault_count, 0, .release);
    block_count = 0;
    for (0..table.len) |i| {
        @atomicStore(?*Block, &table[i], null, .release);
    }
    flushes = flushes + 1;
    flush_epoch = flush_epoch + 1;
    flush_needed = false;
}

fn helper_exec(core: *Core, inst: u32, pc: u64) callconv(.c) void {
    core.pc = pc;
    _ = a64.execute(core, inst);
}

fn is_terminator(inst: u32) bool {
    if (((inst >> 25) & 0xE) != 0xA) {
        return false;
    }
    return ((inst >> 22) & 0x3FF) != 0x354;
}

fn is_unverifiable(inst: u32) bool {
    if ((inst & 0x3F000000) == 0x08000000) {
        return true;
    }
    if ((inst & 0x3F000000) == 0x38000000 and ((inst >> 21) & 1) != 0 and ((inst >> 10) & 3) == 0) {
        return true;
    }
    if (((inst >> 24) & 0xFF) == 0xD4) {
        return true;
    }
    return false;
}

fn emit_fallback(e: *x.Emitter, inst: u32, pc: u64) void {
    if (profile) {
        profile_inst[((inst >> 21) & 0x7FF) * 64 + ((inst >> 10) & 0x3F)] = inst;
        e.mov_ri(x.RAX, @intFromPtr(&profile_counts[((inst >> 21) & 0x7FF) * 64 + ((inst >> 10) & 0x3F)]));
        e.alu_mi(x.ADD, true, x.mem(x.RAX, 0), 1);
    }
    e.mov_rr(true, x.RDI, x.RBX);
    e.mov_ri(x.RSI, inst);
    e.mov_ri(x.RDX, pc);
    e.call_abs(@intFromPtr(&helper_exec));
    fallbacks = fallbacks + 1;
}

var stub_storage: [native.STUB_LIMIT]native.Stub = undefined;

fn translate(core: *Core, pc: u64) ?*Block {
    if (block_count >= BLOCK_LIMIT or code_used + BLOCK_SPACE > CODE_SIZE or native.fault_count + native.STUB_LIMIT > native.FAULT_LIMIT) {
        flush_needed = true;
        return null;
    }
    var e = x.Emitter{ .code = code_base + code_used, .pos = 0, .limit = BLOCK_SPACE, .base = @intFromPtr(code_base + code_used) };
    var c = native.Ctx{
        .e = &e,
        .pc = pc,
        .inst = 0,
        .count = 0,
        .live = .none,
        .next_live = .none,
        .stubs = &stub_storage,
        .stub_count = 0,
        .stub_start = 0,
        .ended = false,
        .exec_helper = @intFromPtr(&helper_exec),
        .exit_stub = exit_stub,
    };
    var p = pc;
    var count: u32 = 0;
    var verifiable = true;
    var live: native.Live = .none;
    var last_terminator = false;
    for (0..MAX_INSTRUCTIONS) |_| {
        if (count > 0 and (p & 0xFFF) == 0) {
            break;
        }
        const inst: u32 = @truncate(core.bus.read(p, 4));
        if (core.halted) {
            break;
        }
        if (is_unverifiable(inst)) {
            verifiable = false;
        }
        c.pc = p;
        c.inst = inst;
        c.count = count + 1;
        c.live = live;
        c.next_live = .none;
        c.ended = false;
        const stubs_before = c.stub_count;
        const mark = e.pos;
        var handled = false;
        if (native_enabled) {
            handled = native.emit(&c);
            if (e.overflow) {
                return null;
            }
        }
        if (handled) {
            self_native();
            for (stubs_before..c.stub_count) |i| {
                stub_storage[i].return_to = e.pos;
            }
            live = c.next_live;
        } else {
            e.pos = mark;
            c.stub_count = stubs_before;
            const system = ((inst >> 22) & 0x3FF) == 0x354;
            if (system or is_terminator(inst)) {
                c.count = count + 1;
                native.sync_counter(&c, count + 1);
            }
            emit_fallback(&e, inst, p);
            live = .none;
            if (is_terminator(inst)) {
                c.count = count + 1;
                c.ended = true;
                native.exit_plain(&c);
            }
        }
        count = count + 1;
        p = p +% 4;
        last_terminator = c.ended;
        if (c.ended) {
            break;
        }
    }
    if (count == 0) {
        return null;
    }
    if (!last_terminator) {
        c.count = count;
        native.exit_imm(&c, p);
    }
    const faults_before = native.fault_count;
    native.emit_stubs(&c, c.stub_count);
    if (e.overflow) {
        @atomicStore(usize, &native.fault_count, faults_before, .release);
        return null;
    }
    const block = &blocks[block_count];
    block_count = block_count + 1;
    block.* = .{ .pc = pc, .body = @intFromPtr(code_base + code_used), .count = count, .verifiable = verifiable };
    code_used = (code_used + e.pos + 15) & ~@as(usize, 15);
    translated = translated + 1;
    return block;
}

pub var native_enabled: bool = true;

fn self_native() void {
    native_count = native_count + 1;
}

pub var native_count: u64 = 0;

const State = extern struct { budget: i64, last_site: u64, total: i64 };
const IndirectEntry = extern struct { pc: u64, body: u64 };
const Local = extern struct { state: State align(64), ibtc: [native.IBTC_ENTRIES]IndirectEntry align(64) };

threadlocal var local: Local = .{ .state = .{ .budget = 0, .last_site = 0, .total = 0 }, .ibtc = @splat(.{ .pc = ~@as(u64, 0), .body = 0 }) };
threadlocal var local_epoch: u64 = 0;

const Thunk = *const fn (*Core, usize, *Local) callconv(.c) void;
var thunk: Thunk = undefined;
var exit_stub: usize = 0;

fn make_thunk() void {
    var e = x.Emitter{ .code = code_base, .pos = 0, .limit = 256, .base = @intFromPtr(code_base) };
    e.push(x.RBX);
    e.push(x.R12);
    e.push(x.R13);
    e.push(x.R14);
    e.push(x.R15);
    e.mov_rr(true, x.RBX, x.RDI);
    e.mov_ri(x.RAX, @intFromPtr(&fastmem_base));
    e.load(8, x.R12, x.mem(x.RAX, 0));
    e.mov_rr(true, x.R13, x.RDX);
    e.load(8, x.R14, x.mem(x.R13, 0));
    e.jmp_reg(x.RSI);
    exit_stub = e.address_of(e.pos);
    e.store(8, x.mem(x.R13, 0), x.R14);
    e.pop(x.R15);
    e.pop(x.R14);
    e.pop(x.R13);
    e.pop(x.R12);
    e.pop(x.RBX);
    e.ret();
    thunk = @ptrCast(@alignCast(code_base));
    code_used = 256;
}

pub var profile: bool = false;
pub var profile_counts: [2048 * 64]u64 = @splat(0);
pub var profile_inst: [2048 * 64]u32 = @splat(0);

fn slot_of(pc: u64) usize {
    const mixed = (pc >> 2) *% 0x9E3779B97F4A7C15;
    return @intCast(mixed >> (64 - TABLE_BITS));
}

fn probe(pc: u64) ?*Block {
    var slot = slot_of(pc);
    for (0..4) |_| {
        if (@atomicLoad(?*Block, &table[slot], .acquire)) |block| {
            if (block.pc == pc) {
                return block;
            }
        } else {
            return null;
        }
        slot = (slot + 1) & ((1 << TABLE_BITS) - 1);
    }
    return null;
}

fn find(core: *Core, pc: u64) ?*Block {
    if (probe(pc)) |found| {
        return found;
    }
    translate_lock.lock();
    defer translate_lock.unlock();
    if (probe(pc)) |found| {
        return found;
    }
    const block = if (translate(core, pc)) |found| found else return null;
    const first = slot_of(pc);
    var slot = first;
    for (0..4) |_| {
        if (table[slot] == null) {
            @atomicStore(?*Block, &table[slot], block, .release);
            return block;
        }
        slot = (slot + 1) & ((1 << TABLE_BITS) - 1);
    }
    @atomicStore(?*Block, &table[first], block, .release);
    return block;
}

const UndoEntry = struct { address: u64, value: u64 };
var undo_log: [256]UndoEntry = undefined;
var undo_count: usize = 0;
var undo_overflow: bool = false;
var real_bus: *const core_module.Bus = undefined;

fn log_write(address: u64) void {
    if (undo_count >= undo_log.len) {
        undo_overflow = true;
        return;
    }
    undo_log[undo_count] = .{ .address = address, .value = real_bus.read(address, 8) };
    undo_count = undo_count + 1;
}

fn shadow_read(address: u64, size: u32) u64 {
    return real_bus.read(address, size);
}

fn shadow_write(address: u64, size: u32, value: u64) void {
    log_write(address & ~@as(u64, 7));
    if (((address & 7) + size) > 8) {
        log_write((address & ~@as(u64, 7)) + 8);
    }
    real_bus.write(address, size, value);
}

fn shadow_read128(address: u64) u128 {
    return real_bus.read128(address);
}

fn shadow_write128(address: u64, value: u128) void {
    shadow_write(address, 8, @truncate(value));
    shadow_write(address + 8, 8, @truncate(value >> 64));
}

fn shadow_svc(core: *Core, _: u32) void {
    core.halted = true;
}

fn shadow_cas(address: u64, size: u32, expected: u64, new: u64) u64 {
    const old = real_bus.read(address, size);
    if (old == expected) {
        shadow_write(address, size, new);
    }
    return old;
}

fn shadow_cas_pair(address: u64, expected: *const [2]u64, new: *const [2]u64, old: *[2]u64) void {
    old[0] = real_bus.read(address, 8);
    old[1] = real_bus.read(address + 8, 8);
    if (old[0] == expected[0] and old[1] == expected[1]) {
        shadow_write(address, 8, new[0]);
        shadow_write(address + 8, 8, new[1]);
    }
}

const shadow_bus: core_module.Bus = .{ .read = &shadow_read, .write = &shadow_write, .read128 = &shadow_read128, .write128 = &shadow_write128, .svc = &shadow_svc, .cas = &shadow_cas, .cas_pair = &shadow_cas_pair };

fn undo_writes() void {
    var i = undo_count;
    for (0..undo_count) |_| {
        i = i - 1;
        real_bus.write(undo_log[i].address, 8, undo_log[i].value);
    }
    undo_count = 0;
}

fn same_state(a: *const Core, b: *const Core) bool {
    if (a.pc != b.pc or a.sp != b.sp or a.n != b.n or a.z != b.z or a.c != b.c or a.v != b.v or a.counter != b.counter) {
        return false;
    }
    for (0..32) |i| {
        if (a.x[i] != b.x[i] or a.q[i] != b.q[i]) {
            return false;
        }
    }
    return true;
}

fn record_failure(block: *const Block, shadow: *const Core, real: *const Core) void {
    if (verify_failures < 8) {
        var which: u64 = 0xFFFF;
        for (0..32) |i| {
            if (shadow.x[i] != real.x[i]) {
                which = i;
                break;
            }
        }
        if (which == 0xFFFF and shadow.sp != real.sp) {
            which = 100;
        }
        if (which == 0xFFFF and (shadow.n != real.n or shadow.z != real.z or shadow.c != real.c or shadow.v != real.v)) {
            which = 200;
        }
        if (which == 0xFFFF and shadow.pc != real.pc) {
            which = 300;
        }
        if (which == 0xFFFF and shadow.counter != real.counter) {
            which = 400;
        }
        if (which == 0xFFFF) {
            for (0..32) |i| {
                if (shadow.q[i] != real.q[i]) {
                    which = 1000 + i;
                    verify_q[verify_failures % 8] = .{ @truncate(shadow.q[i]), @truncate(real.q[i]), @truncate(shadow.q[i] >> 64), @truncate(real.q[i] >> 64) };
                    break;
                }
            }
        }
        verify_report[verify_failures] = .{ block.pc, which, @as(u64, block.count) | (real_bus.read(block.pc, 4) << 8) };
    }
    verify_failures = verify_failures + 1;
}

fn patch_link(site: usize, target: usize) void {
    const distance: i64 = @as(i64, @intCast(target)) - @as(i64, @intCast(site + 4));
    const bits: u32 = @bitCast(@as(i32, @intCast(distance)));
    const p: *u32 = @ptrFromInt(site);
    @atomicStore(u32, p, bits, .release);
}

fn enter(core: *Core, body: usize) void {
    const before = local.state.budget;
    const counter_before = core.counter;
    local.state.total = @as(i64, @bitCast(counter_before)) + before;
    thunk(core, body, &local);
    core.counter = counter_before +% @as(u64, @intCast(before - local.state.budget));
}

fn flush_if_needed() void {
    const generation_changed = if (generation_source) |source| @atomicLoad(u64, source, .acquire) != generation_seen else false;
    if (!flush_needed and !generation_changed) {
        return;
    }
    flush_lock.lock_exclusive();
    defer flush_lock.unlock();
    if (generation_source) |source| {
        const now = @atomicLoad(u64, source, .acquire);
        if (now != generation_seen) {
            generation_seen = now;
            flush_needed = true;
        }
    }
    if (flush_needed) {
        translate_lock.lock();
        flush();
        translate_lock.unlock();
    }
}

pub fn run(core: *Core, count: u64) u64 {
    if (verify_start != 0 and !verify and core.counter >= verify_start) {
        flush_needed = true;
        flush_if_needed();
        verify = true;
    }
    flush_if_needed();
    flush_lock.lock_shared();
    defer flush_lock.unlock();
    if (local_epoch != flush_epoch) {
        local_epoch = flush_epoch;
        @memset(&local.ibtc, .{ .pc = ~@as(u64, 0), .body = 0 });
    }
    local.state.budget = @intCast(count);
    local.state.last_site = 0;
    for (0..count) |_| {
        if (local.state.budget <= 0 or core.halted) {
            break;
        }
        if (@atomicLoad(bool, &flush_needed, .acquire)) {
            const block = find_existing(core.pc);
            if (block == null) {
                break;
            }
        }
        if (generation_source) |source| {
            if (@atomicLoad(u64, source, .acquire) != generation_seen) {
                break;
            }
        }
        const block = if (find(core, core.pc)) |found| found else {
            a64.step(core);
            local.state.budget = local.state.budget - 1;
            continue;
        };
        if (!verify) {
            local.ibtc[@intCast((core.pc >> 2) & (native.IBTC_ENTRIES - 1))] = .{ .pc = core.pc, .body = block.body };
        }
        if (local.state.last_site != 0) {
            if (!verify) {
                patch_link(@intCast(local.state.last_site), block.body);
            }
            local.state.last_site = 0;
        }
        if (verify and block.verifiable and (verify_only == 0 or block.pc == verify_only)) {
            if (block.count > local.state.budget) {
                a64.step(core);
                local.state.budget = local.state.budget - 1;
                continue;
            }
            var shadow = core.*;
            real_bus = core.bus;
            undo_count = 0;
            undo_overflow = false;
            shadow.bus = &shadow_bus;
            for (0..block.count) |_| {
                a64.step(&shadow);
            }
            undo_writes();
            enter(core, block.body);
            if (!shadow.halted and !core.halted and !undo_overflow and !same_state(&shadow, core)) {
                record_failure(block, &shadow, core);
            }
        } else {
            enter(core, block.body);
        }
    }
    return @intCast(@as(i64, @intCast(count)) - local.state.budget);
}

fn find_existing(pc: u64) ?*Block {
    return probe(pc);
}
