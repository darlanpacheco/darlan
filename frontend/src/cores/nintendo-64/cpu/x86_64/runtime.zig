const r4300 = @import("r4300.zig");
const tlb = @import("tlb.zig");
const state = @import("state.zig");
const x = @import("assem.zig");
const blocks = @import("blocks.zig");
const recompiler = @import("recompiler.zig");

const BUDGET = 200000;
const SP_WORDS = 1024;
const ROM_COPY_SIZE = 0xC00000;
const LEAVE: i64 = 1;

const Resume = extern struct {
    target: i64,
    cycles: i64,
};

extern fn dynarec_start() void;
extern fn dynarec_verify_code() void;
extern fn dynarec_cc_interrupt() void;
extern fn dynarec_do_interrupt() void;
extern fn dynarec_fp_exception() void;
extern fn dynarec_jump_syscall() void;
extern fn dynarec_jump_eret() void;
extern fn dynarec_dyna_linker() void;
extern fn dynarec_dyna_linker_ds() void;
extern fn dynarec_jump_vaddr_eax() void;
extern fn dynarec_jump_vaddr_ecx() void;
extern fn dynarec_jump_vaddr_edx() void;
extern fn dynarec_jump_vaddr_ebx() void;
extern fn dynarec_jump_vaddr_ebp() void;
extern fn dynarec_jump_vaddr_esi() void;
extern fn dynarec_jump_vaddr_edi() void;
extern fn dynarec_invalidate_eax() void;
extern fn dynarec_invalidate_ecx() void;
extern fn dynarec_invalidate_edx() void;
extern fn dynarec_invalidate_ebx() void;
extern fn dynarec_invalidate_ebp() void;
extern fn dynarec_invalidate_esi() void;
extern fn dynarec_invalidate_edi() void;

var sp_words: [SP_WORDS]u32 = @splat(0);
var rom_words: [ROM_COPY_SIZE / 4]u32 = @splat(0);
var budget: u32 = 0;

fn address(function: *const anyopaque) i64 {
    return @intCast(@intFromPtr(function));
}

fn leaving() bool {
    return state.hot.stop != 0 or r4300.bus.frame_ready() or budget >= BUDGET;
}

fn resume_at(target: i64) Resume {
    return .{ .target = target, .cycles = state.hot.cycle_count };
}

fn current() i64 {
    return blocks.get_addr_ht(r4300.pc.*);
}

export fn dynarec_resume() callconv(.c) Resume {
    if (leaving()) {
        return resume_at(LEAVE);
    }
    state.hot.pending_exception = 0;
    return resume_at(current());
}

export fn dynarec_gen_interrupt(cycles: i32) callconv(.c) Resume {
    state.hot.cycle_count = cycles;
    state.hot.pending_exception = 0;
    budget = budget + 1;
    r4300.cp0_update_count();
    blocks.restore_candidates(r4300.cp0_regs[r4300.CP0_COUNT_REG]);
    r4300.delay_slot = 0;
    r4300.interrupt.gen_interrupt();
    if (leaving()) {
        return resume_at(LEAVE);
    }
    if (state.hot.pending_exception != 0) {
        return resume_at(current());
    }
    return resume_at(0);
}

export fn dynarec_eret(cycles: i32) callconv(.c) Resume {
    state.hot.cycle_count = cycles;
    r4300.eret();
    if (leaving()) {
        return resume_at(LEAVE);
    }
    if (state.hot.pending_exception != 0) {
        return resume_at(current());
    }
    var wide: u64 = @intFromBool(sign_differs(state.hot.regs[31]));
    wide = wide << 31;
    wide = wide | @intFromBool(sign_differs(state.hot.hi));
    wide = wide | @intFromBool(sign_differs(state.hot.lo));
    return resume_at(blocks.get_addr_32(r4300.pc.*, @truncate(wide)));
}

fn sign_differs(value: i64) bool {
    const high: i32 = @truncate(value >> 32);
    const low: i32 = @truncate(value);
    return (high ^ (low >> 31)) != 0;
}

export fn dynarec_get_addr_ht(vaddr: u32) callconv(.c) i64 {
    return blocks.get_addr_ht(vaddr);
}

export fn dynarec_get_addr(vaddr: u32) callconv(.c) i64 {
    return blocks.get_addr(vaddr);
}

export fn dynarec_verify_dirty(head: *const blocks.Entry) callconv(.c) u32 {
    sync_source(head.start);
    return blocks.verify_dirty(head);
}

export fn dynarec_link(source: i64, vaddr: u32) callconv(.c) i64 {
    return blocks.dynamic_linker(source, vaddr);
}

export fn dynarec_link_ds(source: i64, vaddr: u32) callconv(.c) i64 {
    return blocks.dynamic_linker_ds(source, vaddr);
}

export fn dynarec_invalidate_block(block: u32) callconv(.c) void {
    blocks.invalidate_block(block);
}

export fn dynarec_cop1_unusable(vaddr: u32) callconv(.c) i64 {
    r4300.delay_slot = vaddr & 1;
    r4300.pc.* = vaddr & ~@as(u32, 1);
    r4300.cop1_unusable();
    return current();
}

export fn dynarec_syscall(vaddr: u32) callconv(.c) i64 {
    r4300.pc.* = vaddr;
    r4300.delay_slot = 0;
    r4300.syscall();
    return current();
}

fn enter(count: i32) void {
    state.hot.cycle_count = state.hot.cycle_count +% count;
    state.hot.pending_exception = 0;
}

fn finish(count: i32) void {
    if (state.hot.pending_exception == 0) {
        state.hot.cycle_count = state.hot.cycle_count -% count;
    }
}

fn dmult() callconv(.c) void {
    r4300.multiply_dword(state.hot.rs, state.hot.rt);
}

fn dmultu() callconv(.c) void {
    r4300.multiply_dword_unsigned(state.hot.rs, state.hot.rt);
}

fn ddiv() callconv(.c) void {
    r4300.divide_dword(state.hot.rs, state.hot.rt);
}

fn ddivu() callconv(.c) void {
    r4300.divide_dword_unsigned(state.hot.rs, state.hot.rt);
}

fn mfc0(register: u32, count: i32) callconv(.c) void {
    enter(count);
    const value = r4300.mfc0(register);
    state.hot.rt = value;
    finish(count);
}

fn mtc0(register: u32, count: i32, pcaddr: u32) callconv(.c) void {
    enter(count);
    r4300.pc.* = pcaddr;
    r4300.delay_slot = 0;
    r4300.mtc0(register, state.hot.rt);
    finish(count);
}

fn tlbr() callconv(.c) void {
    r4300.tlbr();
}

fn tlbp() callconv(.c) void {
    r4300.tlbp();
}

fn tlbwi(pcaddr: u32, count: i32) callconv(.c) void {
    enter(count);
    r4300.pc.* = pcaddr;
    r4300.tlbwi();
    finish(count);
}

fn tlbwr(pcaddr: u32, count: i32) callconv(.c) void {
    enter(count);
    r4300.pc.* = pcaddr;
    r4300.tlbwr();
    finish(count);
}

fn access(pcaddr: u32, count: i32) void {
    enter(count);
    r4300.pc.* = pcaddr & ~@as(u32, 1);
    r4300.delay_slot = pcaddr & 1;
}

fn byte_shift() u5 {
    return @intCast(((state.hot.address & 3) ^ 3) << 3);
}

fn half_shift() u5 {
    return @intCast(((state.hot.address & 2) ^ 2) << 3);
}

fn read_byte(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const shift = byte_shift();
    if (r4300.read_aligned_word(state.hot.address)) |value| {
        state.hot.rdword = (value >> shift) & 0xff;
    }
    finish(count);
}

fn read_hword(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const shift = half_shift();
    if (r4300.read_aligned_word(state.hot.address)) |value| {
        state.hot.rdword = (value >> shift) & 0xffff;
    }
    finish(count);
}

fn read_word(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    if (r4300.read_aligned_word(state.hot.address)) |value| {
        state.hot.rdword = value;
    }
    finish(count);
}

fn read_dword(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    if (r4300.read_aligned_dword(state.hot.address)) |value| {
        state.hot.rdword = value;
    }
    finish(count);
}

fn write_byte(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const shift = byte_shift();
    state.hot.wword = state.hot.wword << shift;
    _ = r4300.write_aligned_word(state.hot.address, state.hot.wword, @as(u32, 0xff) << shift);
    finish(count);
}

fn write_hword(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const shift = half_shift();
    state.hot.wword = state.hot.wword << shift;
    _ = r4300.write_aligned_word(state.hot.address, state.hot.wword, @as(u32, 0xffff) << shift);
    finish(count);
}

fn write_word(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    _ = r4300.write_aligned_word(state.hot.address, state.hot.wword, 0xffffffff);
    finish(count);
}

fn write_dword(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    _ = r4300.write_aligned_dword(state.hot.address, state.hot.wdword, ~@as(u64, 0));
    finish(count);
}

fn below32(count: u32) u32 {
    return (@as(u32, 1) << @as(u5, @intCast(count))) - 1;
}

fn below64(count: u32) u64 {
    return (@as(u64, 1) << @as(u6, @intCast(count))) - 1;
}

fn lwl(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const shift: u5 = @intCast((state.hot.address & 3) * 8);
    if (r4300.read_aligned_word(state.hot.address & ~@as(u32, 3))) |value| {
        state.hot.rdword = (state.hot.wword & below32(shift)) | (value << shift);
    }
    finish(count);
}

fn lwr(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const n = state.hot.address & 3;
    const shift: u5 = @intCast((3 - n) * 8);
    const mask: u32 = if (n == 3) 0 else ~below32((n + 1) * 8);
    if (r4300.read_aligned_word(state.hot.address & ~@as(u32, 3))) |value| {
        state.hot.rdword = (state.hot.wword & mask) | (value >> shift);
    }
    finish(count);
}

fn ldl(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const shift: u6 = @intCast((state.hot.address & 7) * 8);
    if (r4300.read_aligned_dword(state.hot.address & ~@as(u32, 7))) |value| {
        state.hot.rdword = (state.hot.wdword & below64(shift)) | (value << shift);
    }
    finish(count);
}

fn ldr(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const n = state.hot.address & 7;
    const shift: u6 = @intCast((7 - n) * 8);
    const mask: u64 = if (n == 7) 0 else ~below64((n + 1) * 8);
    if (r4300.read_aligned_dword(state.hot.address & ~@as(u32, 7))) |value| {
        state.hot.rdword = (state.hot.wdword & mask) | (value >> shift);
    }
    finish(count);
}

fn swl(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const n = state.hot.address & 3;
    const shift: u5 = @intCast(n * 8);
    const mask: u32 = if (n == 0) ~@as(u32, 0) else below32((4 - n) * 8);
    _ = r4300.write_aligned_word(state.hot.address & ~@as(u32, 3), state.hot.wword >> shift, mask);
    finish(count);
}

fn swr(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const shift: u5 = @intCast((3 - (state.hot.address & 3)) * 8);
    _ = r4300.write_aligned_word(state.hot.address & ~@as(u32, 3), state.hot.wword << shift, ~below32(shift));
    finish(count);
}

fn sdl(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const n = state.hot.address & 7;
    const shift: u6 = @intCast(n * 8);
    const mask: u64 = if (n == 0) ~@as(u64, 0) else below64((8 - n) * 8);
    _ = r4300.write_aligned_dword(state.hot.address & ~@as(u32, 7), state.hot.wdword >> shift, mask);
    finish(count);
}

fn sdr(pcaddr: u32, count: i32) callconv(.c) void {
    access(pcaddr, count);
    const shift: u6 = @intCast((7 - (state.hot.address & 7)) * 8);
    _ = r4300.write_aligned_dword(state.hot.address & ~@as(u32, 7), state.hot.wdword << shift, ~below64(shift));
    finish(count);
}

fn sync_source(start: u32) void {
    if (start >= 0xa4000000 and start < 0xa4001000) {
        for (&sp_words, 0..) |*word, index| {
            word.* = r4300.bus.sp_word(@intCast(index * 4));
        }
    }
}

fn recompile(vaddr: u32) bool {
    sync_source(vaddr & ~@as(u32, 3));
    return recompiler.recompile(vaddr);
}

fn refill(vaddr: u32, delayed: bool) void {
    r4300.delay_slot = @intFromBool(delayed);
    r4300.tlb_refill_exception(vaddr, 2);
}

fn link_handlers() void {
    state.links = .{
        .dmult = address(&dmult),
        .dmultu = address(&dmultu),
        .ddiv = address(&ddiv),
        .ddivu = address(&ddivu),
        .mfc0 = address(&mfc0),
        .mtc0 = address(&mtc0),
        .tlbr = address(&tlbr),
        .tlbp = address(&tlbp),
        .tlbwi = address(&tlbwi),
        .tlbwr = address(&tlbwr),
        .jump_eret = address(&dynarec_jump_eret),
        .jump_syscall = address(&dynarec_jump_syscall),
        .do_interrupt = address(&dynarec_do_interrupt),
        .fp_exception = address(&dynarec_fp_exception),
        .read_byte = address(&read_byte),
        .read_hword = address(&read_hword),
        .read_word = address(&read_word),
        .read_dword = address(&read_dword),
        .lwl = address(&lwl),
        .lwr = address(&lwr),
        .ldl = address(&ldl),
        .ldr = address(&ldr),
        .write_byte = address(&write_byte),
        .write_hword = address(&write_hword),
        .write_word = address(&write_word),
        .write_dword = address(&write_dword),
        .swl = address(&swl),
        .swr = address(&swr),
        .sdl = address(&sdl),
        .sdr = address(&sdr),
        .cc_interrupt = address(&dynarec_cc_interrupt),
        .dyna_linker = address(&dynarec_dyna_linker),
        .dyna_linker_ds = address(&dynarec_dyna_linker_ds),
        .verify_code = address(&dynarec_verify_code),
    };
    const vectors = [8]?*const fn () callconv(.c) void{ &dynarec_jump_vaddr_eax, &dynarec_jump_vaddr_ecx, &dynarec_jump_vaddr_edx, &dynarec_jump_vaddr_ebx, null, &dynarec_jump_vaddr_ebp, &dynarec_jump_vaddr_esi, &dynarec_jump_vaddr_edi };
    const writers = [8]?*const fn () callconv(.c) void{ &dynarec_invalidate_eax, &dynarec_invalidate_ecx, &dynarec_invalidate_edx, &dynarec_invalidate_ebx, null, &dynarec_invalidate_ebp, &dynarec_invalidate_esi, &dynarec_invalidate_edi };
    for (0..8) |host| {
        if (vectors[host]) |function| {
            state.links.jump_vaddr[host] = address(function);
        }
        if (writers[host]) |function| {
            state.links.invalidate[host] = address(function);
        }
    }
}

fn goldeneye_table() u32 {
    const rom = r4300.bus.rom;
    if (rom.len < ROM_COPY_SIZE) {
        return 0;
    }
    const name = rom[0x20..0x29];
    for (name, "GOLDENEYE") |found, wanted| {
        if (found != wanted) {
            return 0;
        }
    }
    for (&rom_words, 0..) |*word, index| {
        const at = index * 4;
        word.* = (@as(u32, rom[at]) << 24) | (@as(u32, rom[at + 1]) << 16) | (@as(u32, rom[at + 2]) << 8) | rom[at + 3];
    }
    return switch (rom[0x3E]) {
        0x45 => 0x34b30,
        0x4A => 0x34b70,
        0x50 => 0x329f0,
        else => 0,
    };
}

pub fn poweron() void {
    _ = recompiler.protect_cache();
    link_handlers();
    blocks.machine = .{
        .rdram = @intFromPtr(r4300.bus.rdram.ptr),
        .sp_mem = @intFromPtr(&sp_words),
        .rom = @intFromPtr(&rom_words),
        .lut_read = &tlb.lut_read,
        .lut_write = &tlb.lut_write,
    };
    blocks.goldeneye_table = goldeneye_table();
    @memset(&state.invalid_code, 1);
    recompiler.init(recompiler.cache_address());
    blocks.recompile = &recompile;
    blocks.refill_exception = &refill;
}

pub fn run() void {
    budget = 0;
    r4300.cp1.set_rounding();
    dynarec_start();
    r4300.cp1.restore_host();
}

const Snapshot = @import("state");

// Nothing compiled from the other memory survives: every block is translated again from the loaded one.
pub fn rebuild() void {
    @memset(&state.invalid_code, 1);
    recompiler.init(recompiler.cache_address());
    blocks.recompile = &recompile;
    blocks.refill_exception = &refill;
    blocks.invalidate_all();
}
