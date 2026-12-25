const std = @import("std");
const d = @import("decode.zig");
const liveness = @import("liveness.zig");
const a = @import("alloc.zig");
const r = @import("regalloc.zig");
const cull = @import("cull.zig");
const prealloc = @import("prealloc.zig");
const clean = @import("clean.zig");
const narrow = @import("narrow.zig");
const x = @import("assem.zig");
const state = @import("state.zig");
const w = @import("writeback.zig");
const s_ = @import("stubs.zig");
const branches = @import("branches.zig");
const block = @import("block.zig");
const blocks = @import("blocks.zig");

const CACHE_SIZE = 1 << blocks.TARGET_SIZE_2;

var cache: [CACHE_SIZE]u8 align(4096) = @splat(0);
var dirty_count: u32 = 0;

pub fn cache_address() i64 {
    return @intCast(@intFromPtr(&cache));
}

pub fn protect_cache() bool {
    const memory: []align(std.heap.page_size_min) u8 = @alignCast(cache[0..]);
    const result = std.os.linux.mprotect(memory.ptr, memory.len, .{ .READ = true, .WRITE = true, .EXEC = true });
    return result == 0;
}

pub fn init(base: i64) void {
    blocks.base_addr = base;
    blocks.reset();
    blocks.install();
    blocks.recompile = &recompile;
    state.hot.pc = @ptrCast(&state.hot.fake_pc);
    for (0x80000..0x80800) |n| {
        state.invalid_code[n] = 1;
    }
    state.hot.mini_ht = @splat(@splat(~@as(usize, 0)));
    state.hot.pending_exception = 0;
    state.hot.invc_ptr = &state.invalid_code;
    state.hot.rounding_modes = .{ 0x33F, 0xF3F, 0xB3F, 0x73F };
    state.hot.ram_offset = @as(isize, @bitCast(blocks.machine.rdram)) - 0x80000000;
    d.stop_after_jal = false;
    a.using_tlb = false;
    const rdram = (blocks.machine.rdram -% 0x80000000) >> 2;
    for (0..1048576) |n| {
        const direct = n >= 524288 and n < 526336;
        state.hot.memory_map[n] = if (direct) rdram else ~@as(usize, 0);
    }
    blocks.goldeneye_hack();
}

const Source = struct {
    words: [*]const u32,
    limit: u32,
};

fn mapped_source(start: u32) ?Source {
    var map = state.hot.memory_map[start >> 12];
    if (@as(isize, @bitCast(map)) < 0) {
        return null;
    }
    const words: [*]const u32 = @ptrFromInt(start +% (map << 2));
    var limit = (start +% 4096) & 0xFFFFF000;
    map = map & ~blocks.WRITE_PROTECT;
    for (0..5) |_| {
        if (map == (state.hot.memory_map[limit >> 12] & ~blocks.WRITE_PROTECT)) {
            limit = limit +% 4096;
        }
    }
    return .{ .words = words, .limit = limit };
}

fn source_for(vaddr: u32, start: u32) ?Source {
    const address: i32 = @bitCast(vaddr);
    var base: usize = 0;
    var limit: u32 = 0;
    if (vaddr >= 0xa0000000 and vaddr < 0xa07fffff) {
        base = blocks.machine.rdram + (start - 0xa0000000);
        limit = 0xa07fffff;
    } else if (vaddr >= 0xa4000000 and vaddr < 0xa4001000) {
        base = blocks.machine.sp_mem + (start - 0xa4000000);
        limit = 0xa4001000;
    } else if (vaddr >= 0x80000000 and vaddr < 0x80800000) {
        base = blocks.machine.rdram + (start - 0x80000000);
        limit = 0x80800000;
    } else if (address >= @as(i32, @bitCast(@as(u32, 0xC0000000)))) {
        return mapped_source(start);
    } else {
        return null;
    }
    return .{ .words = @ptrFromInt(base), .limit = limit };
}

fn already_compiled(vaddr: u32) bool {
    return blocks.check_addr(vaddr) != 0;
}

const Pages = struct {
    page: u32,
    vpage: u32,
};

fn entry_pages(vaddr: u32) Pages {
    const lut = blocks.machine.lut_read;
    var page = (vaddr ^ 0x80000000) >> 12;
    var vpage = page;
    if (page > 262143 and lut[vaddr >> 12] != 0) {
        const index: u32 = page ^ 0x80000;
        page = (lut[index] ^ 0x80000000) >> 12;
    }
    if (page > 2048) {
        page = 2048 + (page & 2047);
    }
    if (vpage > 262143 and lut[vaddr >> 12] != 0) {
        vpage = vpage & 2047;
    }
    if (vpage > 2048) {
        vpage = 2048 + (vpage & 2047);
    }
    return .{ .page = page, .vpage = vpage };
}

fn verify_call(head: *const blocks.Entry) void {
    x.emit_movimm64(@intCast(@intFromPtr(head)), x.ARG1_REG);
    x.emit_call(state.links.verify_code);
}

fn delay_slot_block(copy: []u32) void {
    const vaddr = a.start +% 1;
    const at = entry_pages(vaddr);
    const length: u32 = @intCast(d.slen * 4);
    const head = blocks.add(&blocks.jump_dirty[at.vpage], vaddr, x.out, 0, a.start, copy, length);
    dirty_count = dirty_count + 1;
    verify_call(head);
    head.clean_addr = x.out;
    _ = blocks.add(&blocks.jump_in[at.page], vaddr, x.out, x.out, a.start, copy, length);
}

fn dirty_stub(i: usize, head: *const blocks.Entry) i64 {
    verify_call(head);
    var entry = x.out;
    w.load_regs_entry(i);
    if (entry == x.out) {
        entry = branches.instr_addr[i];
    }
    x.emit_jmp(branches.instr_addr[i]);
    return entry;
}

fn replace_cached(vaddr: u32, head: *blocks.Entry) void {
    const bin = &blocks.hash_table[((vaddr >> 16) ^ vaddr) & 0xFFFF];
    for (0..2) |way| {
        if (bin[way]) |entry| {
            if (entry.vaddr == vaddr) {
                bin[way] = head;
            }
        }
    }
}

fn entry_point(i: usize, copy: []u32) void {
    const vaddr = a.start +% @as(u32, @intCast(i * 4));
    const at = entry_pages(vaddr);
    const length: u32 = @intCast(d.slen * 4);
    const wide = narrow.requires_32bit[i];
    const reg32: u32 = @as(u32, @truncate(wide)) | @intFromBool((wide >> 32) != 0);
    const dirty = blocks.add_32(&blocks.jump_dirty[at.vpage], vaddr, reg32, x.out, 0, a.start, copy, length);
    dirty_count = dirty_count + 1;
    const entry = dirty_stub(i, dirty);
    dirty.clean_addr = entry;
    const head = blocks.add_32(&blocks.jump_in[at.page], vaddr, reg32, entry, entry, a.start, copy, length);
    if (wide == 0) {
        replace_cached(vaddr, head);
    }
}

fn protect_pages() void {
    const first = a.start >> 12;
    const last = (a.start +% @as(u32, @intCast(d.slen * 4)) -% 4) >> 12;
    for (first..last + 1) |i| {
        state.invalid_code[i] = 0;
        state.hot.memory_map[i] = state.hot.memory_map[i] | blocks.WRITE_PROTECT;
        if (@as(i32, @bitCast(a.start)) >= @as(i32, @bitCast(@as(u32, 0xC0000000)))) {
            const physical = ((i << 12) +% (state.hot.memory_map[i] << 2) -% blocks.machine.rdram +% 0x80000000) >> 12;
            const j: usize = @as(u20, @truncate(physical));
            state.invalid_code[j] = 0;
            state.hot.memory_map[j] = state.hot.memory_map[j] | blocks.WRITE_PROTECT;
        }
    }
}

fn analyze(delayed: bool) void {
    const words = a.source;
    liveness.unneeded_registers(0, @as(i64, @intCast(d.slen)) - 1, 0, a.start, words);
    r.allocate(a.start, words, delayed);
    cull.cull();
    prealloc.preallocate();
    clean.clean_registers(0, d.slen - 1, true);
    narrow.narrow();
}

pub fn recompile(vaddr: u32) bool {
    const start = vaddr & ~@as(u32, 3);
    const delayed = (vaddr & 1) != 0;
    if (source_for(vaddr, start)) |source| {
        d.disassemble(start, source.words, source.limit, &already_compiled);
        a.source = source.words;
        a.start = start;
        analyze(delayed);
        return emit(delayed);
    }
    return false;
}

fn emit(delayed: bool) bool {
    if (std.heap.c_allocator.alloc(u32, d.slen + 1)) |copy| {
        dirty_count = 0;
        blocks.copy_size = blocks.copy_size + d.slen * 4 + 4;
        @memset(&branches.instr_addr, 0);
        if (delayed) {
            delay_slot_block(copy);
        }
        block.assemble(delayed);
        block.link();
        for (0..d.slen) |i| {
            if ((d.bt[i] != 0 or i == 0) and branches.instr_addr[i] != 0) {
                entry_point(i, copy);
            }
        }
        @memcpy(copy[0..d.slen], a.source[0..d.slen]);
        copy[d.slen] = dirty_count;
        const end = blocks.base_addr + CACHE_SIZE - @as(i64, @intCast(blocks.MAX_OUTPUT_BLOCK_SIZE));
        if (x.out > end) {
            x.out = blocks.base_addr;
        }
        protect_pages();
        blocks.expire();
        return true;
    } else |_| {
        return false;
    }
}
