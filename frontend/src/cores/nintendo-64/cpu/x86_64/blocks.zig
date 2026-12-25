const std = @import("std");
const x = @import("assem.zig");
const state = @import("state.zig");
const linker = @import("linker.zig");

pub const TARGET_SIZE_2 = 25;
pub const MAX_OUTPUT_BLOCK_SIZE: u64 = 262144;
pub const WRITE_PROTECT: usize = 1 << 62;
const ENDLESS = 1 << 24;

pub const Entry = struct {
    addr: i64,
    clean_addr: i64,
    copy: ?[]u32,
    next: ?*Entry,
    vaddr: u32,
    reg32: u32,
    start: u32,
    length: u32,
};

pub const Machine = struct {
    rdram: usize,
    sp_mem: usize,
    rom: usize,
    lut_read: [*]const u32,
    lut_write: [*]const u32,
};

pub var machine: Machine = undefined;
pub var base_addr: i64 = 0;
pub var recompile: *const fn (u32) bool = &no_recompile;
pub var refill_exception: *const fn (u32, bool) void = &no_exception;
pub var goldeneye_table: u32 = 0;

pub var hash_table: [65536][2]?*Entry = @splat(.{ null, null });
pub var jump_in: [4096]?*Entry = @splat(null);
pub var jump_dirty: [4096]?*Entry = @splat(null);
pub var jump_out: [4096]?*Entry = @splat(null);
pub var restore_candidate: [512]u8 = @splat(0);
pub var expirep: u32 = 0;
pub var copy_size: usize = 0;

fn no_recompile(vaddr: u32) bool {
    _ = vaddr;
    return false;
}

fn no_exception(vaddr: u32, delay_slot: bool) void {
    _ = vaddr;
    _ = delay_slot;
}

fn signed(value: u32) i32 {
    return @bitCast(value);
}

fn low_page(value: u32) usize {
    return value >> 12;
}

fn take() *Entry {
    const raw = std.c.malloc(@sizeOf(Entry)).?;
    return @ptrCast(@alignCast(raw));
}

fn release(entry: *Entry) void {
    std.c.free(entry);
}

fn hash_bin(vaddr: u32) *[2]?*Entry {
    return &hash_table[((vaddr >> 16) ^ vaddr) & 0xFFFF];
}

fn matches(slot: ?*Entry, vaddr: u32) ?*Entry {
    if (slot) |entry| {
        if (entry.vaddr == vaddr) {
            return entry;
        }
    }
    return null;
}

pub fn remove_hash(vaddr: u32) void {
    const bin = hash_bin(vaddr);
    if (matches(bin[1], vaddr) != null) {
        bin[1] = null;
    }
    if (matches(bin[0], vaddr) != null) {
        bin[0] = bin[1];
        bin[1] = null;
    }
}

pub fn reset() void {
    cleanup();
    hash_table = @splat(.{ null, null });
    restore_candidate = @splat(0);
    expirep = 16384;
    copy_size = 0;
    x.out = base_addr;
}

pub fn add_32(head: *?*Entry, vaddr: u32, reg32: u32, addr: i64, clean_addr: i64, start: u32, copy: ?[]u32, length: u32) *Entry {
    const entry = take();
    entry.* = .{ .addr = addr, .clean_addr = clean_addr, .copy = copy, .next = head.*, .vaddr = vaddr, .reg32 = reg32, .start = start, .length = length };
    head.* = entry;
    return entry;
}

pub fn add(head: *?*Entry, vaddr: u32, addr: i64, clean_addr: i64, start: u32, copy: ?[]u32, length: u32) *Entry {
    return add_32(head, vaddr, 0, addr, clean_addr, start, copy, length);
}

fn drop_copy(entry: *const Entry) void {
    if (entry.addr == entry.clean_addr) {
        return;
    }
    if (entry.copy) |words| {
        const slot = entry.length >> 2;
        words[slot] = words[slot] -% 1;
        if (words[slot] == 0) {
            copy_size = copy_size - (entry.length + 4);
            std.heap.c_allocator.free(words);
        }
    }
}

fn region(address: i64, shift: u6) u64 {
    return @as(u64, @bitCast(address -% base_addr)) >> shift;
}

fn expired(address: i64, block: i64, shift: u6) bool {
    const wanted = region(block, shift);
    const before: i64 = address -% @as(i64, @intCast(MAX_OUTPUT_BLOCK_SIZE));
    return region(address, shift) == wanted or region(before, shift) == wanted;
}

fn remove_matching(head: *?*Entry, block: i64, shift: u6) void {
    var slot = head;
    for (0..ENDLESS) |_| {
        if (slot.*) |entry| {
            if (expired(entry.addr, block, shift)) {
                drop_copy(entry);
                remove_hash(entry.vaddr);
                slot.* = entry.next;
                release(entry);
            } else {
                slot = &entry.next;
            }
        } else {
            return;
        }
    }
}

pub fn clear(head: *?*Entry) void {
    var current = head.*;
    head.* = null;
    for (0..ENDLESS) |_| {
        if (current) |entry| {
            drop_copy(entry);
            current = entry.next;
            release(entry);
        } else {
            return;
        }
    }
}

fn read_relative(address: i64) i64 {
    const field: *align(1) const i32 = @ptrFromInt(@as(usize, @intCast(address)));
    return address + field.* + 4;
}

fn write_relative(address: i64, target: i64) void {
    const field: *align(1) u32 = @ptrFromInt(@as(usize, @intCast(address)));
    field.* = @truncate(@as(u64, @bitCast(target - address - 4)));
}

pub fn add_pointer(source: i64, target: i64) i64 {
    const stub = read_relative(source);
    write_relative(source, target);
    return stub;
}

fn kill_pointer(stub: i64) i64 {
    const field = read_relative(stub + 3);
    write_relative(field, stub);
    return field;
}

fn get_pointer(stub: i64) i64 {
    return read_relative(read_relative(stub + 3));
}

fn kill_pointers(head: ?*Entry, block: i64, shift: u6) void {
    var current = head;
    for (0..ENDLESS) |_| {
        if (current) |entry| {
            if (expired(get_pointer(entry.addr), block, shift)) {
                _ = kill_pointer(entry.addr);
            }
            current = entry.next;
        } else {
            return;
        }
    }
}

fn tlb_page(vaddr: u32) u32 {
    var page = (vaddr ^ 0x80000000) >> 12;
    if (page > 262143 and machine.lut_read[low_page(vaddr)] != 0) {
        page = (machine.lut_read[low_page(vaddr)] ^ 0x80000000) >> 12;
    }
    return page;
}

fn capped(page: u32) u32 {
    if (page > 2048) {
        return 2048 + (page & 2047);
    }
    return page;
}

fn virtual_page(vaddr: u32) u32 {
    var page = (vaddr ^ 0x80000000) >> 12;
    if (page > 262143 and machine.lut_read[low_page(vaddr)] != 0) {
        page = page & 2047;
    }
    return capped(page);
}

pub fn add_link(vaddr: u32, source: i64) void {
    var page = tlb_page(vaddr);
    if (page > 4095) {
        page = 2048 + (page & 2047);
    }
    _ = add(&jump_out[page], vaddr, source, source, 0, null, 0);
}

fn get_clean(vaddr: u32, flags: u32) ?*Entry {
    var current = jump_in[capped(tlb_page(vaddr))];
    for (0..ENDLESS) |_| {
        if (current) |entry| {
            if (entry.vaddr == vaddr and (entry.reg32 & flags) == 0) {
                return entry;
            }
            current = entry.next;
        } else {
            break;
        }
    }
    return null;
}

fn alive(address: i64) bool {
    const distance: u64 = @bitCast(address -% x.out);
    return (distance << (32 - TARGET_SIZE_2)) > 0x60000000 + (MAX_OUTPUT_BLOCK_SIZE << (32 - TARGET_SIZE_2));
}

fn source_of(start: u32) usize {
    const address = signed(start);
    if (address >= signed(0xa0000000) and address < signed(0xa07fffff)) {
        return machine.rdram + (start - 0xa0000000);
    } else if (address >= signed(0xa4000000) and address < signed(0xa4001000)) {
        return machine.sp_mem + (start - 0xa4000000);
    } else if (address >= signed(0x80000000) and address < signed(0x80800000)) {
        return machine.rdram + (start - 0x80000000);
    }
    return 0;
}

pub fn verify_dirty(head: *const Entry) u32 {
    var source = source_of(head.start);
    if (source == 0 and signed(head.start) >= signed(0xC0000000)) {
        var page = low_page(head.start);
        const map = state.hot.memory_map[page];
        if (@as(isize, @bitCast(map)) < 0) {
            return head.vaddr;
        }
        const last = low_page(head.start +% head.length -% 1);
        for (0..1024) |_| {
            if (page >= last) {
                break;
            }
            page = page + 1;
            if ((state.hot.memory_map[page] << 2) != (map << 2)) {
                return head.vaddr;
            }
        }
        source = head.start +% (map << 2);
    }
    const current: [*]const u8 = @ptrFromInt(source);
    if (head.copy) |words| {
        const saved: [*]const u8 = @ptrCast(words.ptr);
        if (!std.mem.eql(u8, current[0..head.length], saved[0..head.length])) {
            return head.vaddr;
        }
    }
    return 0;
}

fn get_dirty(vaddr: u32, flags: u32) ?*Entry {
    const page = capped(tlb_page(vaddr));
    const vpage = virtual_page(vaddr);
    var current = jump_dirty[vpage];
    for (0..ENDLESS) |_| {
        if (current) |head| {
            if (head.vaddr == vaddr and (head.reg32 & flags) == 0 and alive(head.addr) and verify_dirty(head) == 0) {
                protect_restored(vaddr, page, vpage);
                return head;
            }
            current = head.next;
        } else {
            break;
        }
    }
    return null;
}

fn protect_restored(vaddr: u32, page: u32, vpage: u32) void {
    const block = low_page(vaddr);
    state.invalid_code[block] = 0;
    state.hot.memory_map[block] = state.hot.memory_map[block] | WRITE_PROTECT;
    if (vpage < 2048) {
        if (machine.lut_read[block] != 0) {
            const physical = low_page(machine.lut_read[block]);
            state.invalid_code[physical] = 0;
            state.hot.memory_map[physical] = state.hot.memory_map[physical] | WRITE_PROTECT;
        }
        restore_candidate[vpage >> 3] = restore_candidate[vpage >> 3] | (@as(u8, 1) << @as(u3, @intCast(vpage & 7)));
    } else {
        restore_candidate[page >> 3] = restore_candidate[page >> 3] | (@as(u8, 1) << @as(u3, @intCast(page & 7)));
    }
}

fn remember(vaddr: u32, head: *Entry) void {
    const bin = hash_bin(vaddr);
    if (matches(bin[0], vaddr) != null) {
        bin[0] = head;
    } else {
        bin[1] = bin[0];
        bin[0] = head;
    }
}

fn cached(vaddr: u32) i64 {
    const bin = hash_bin(vaddr);
    if (matches(bin[0], vaddr)) |entry| {
        return entry.addr;
    }
    if (matches(bin[1], vaddr)) |entry| {
        return entry.addr;
    }
    return 0;
}

fn unmapped(vaddr: u32) i64 {
    refill_exception(vaddr & ~@as(u32, 1), (vaddr & 1) != 0);
    return get_addr_ht(@bitCast(state.hot.pcaddr));
}

fn link_to_clean(source: i64, vaddr: u32) i64 {
    if (get_clean(vaddr, 0xFFFFFFFF)) |head| {
        add_link(vaddr, add_pointer(source, head.addr));
        return head.addr;
    }
    return 0;
}

fn link_target(source: i64, vaddr: u32) i64 {
    const direct = link_to_clean(source, vaddr);
    if (direct != 0) {
        return direct;
    }
    const known = cached(vaddr);
    if (known != 0) {
        return known;
    }
    if (get_dirty(vaddr, 0xFFFFFFFF)) |head| {
        remember(vaddr, head);
        return head.clean_addr;
    }
    return 0;
}

pub fn dynamic_linker(source: i64, vaddr: u32) i64 {
    for (0..16) |_| {
        const found = link_target(source, vaddr);
        if (found != 0) {
            return found;
        }
        if (!recompile(vaddr)) {
            break;
        }
    }
    return unmapped(vaddr);
}

pub fn dynamic_linker_ds(source: i64, vaddr: u32) i64 {
    for (0..16) |_| {
        const found = link_target(source, vaddr);
        if (found != 0) {
            return found;
        }
        if (!recompile((vaddr & 0xFFFFFFF8) + 1)) {
            break;
        }
    }
    return unmapped(vaddr);
}

pub fn get_addr(vaddr: u32) i64 {
    for (0..16) |_| {
        const bin = hash_bin(vaddr);
        if (get_clean(vaddr, 0xFFFFFFFF)) |head| {
            bin[1] = bin[0];
            bin[0] = head;
            return head.addr;
        }
        if (get_dirty(vaddr, 0xFFFFFFFF)) |head| {
            remember(vaddr, head);
            return head.clean_addr;
        }
        if (!recompile(vaddr)) {
            break;
        }
    }
    return unmapped(vaddr);
}

pub fn get_addr_ht(vaddr: u32) i64 {
    const known = cached(vaddr);
    if (known != 0) {
        return known;
    }
    return get_addr(vaddr);
}

fn fill_empty(vaddr: u32, head: *Entry) void {
    const bin = hash_bin(vaddr);
    if (bin[0] == null) {
        bin[0] = head;
    } else if (bin[1] == null) {
        bin[1] = head;
    }
}

pub fn get_addr_32(vaddr: u32, flags: u32) i64 {
    const known = cached(vaddr);
    if (known != 0) {
        return known;
    }
    if (get_clean(vaddr, flags)) |head| {
        if (head.reg32 == 0) {
            fill_empty(vaddr, head);
        }
        return head.addr;
    }
    if (get_dirty(vaddr, flags)) |head| {
        if (head.reg32 == 0) {
            fill_empty(vaddr, head);
        }
        return head.clean_addr;
    }
    if (recompile(vaddr)) {
        return get_addr(vaddr);
    }
    return unmapped(vaddr);
}

fn ready(entry: *const Entry) bool {
    const before = entry.addr -% @as(i64, @intCast(MAX_OUTPUT_BLOCK_SIZE));
    return alive(before) and entry.addr == entry.clean_addr;
}

pub fn check_addr(vaddr: u32) i64 {
    const bin = hash_bin(vaddr);
    for (0..2) |way| {
        if (matches(bin[way], vaddr)) |entry| {
            if (ready(entry)) {
                return entry.addr;
            }
        }
    }
    if (get_clean(vaddr, 0xFFFFFFFF)) |head| {
        if (alive(head.addr)) {
            for (0..2) |way| {
                if (matches(bin[way], vaddr) != null) {
                    bin[way] = head;
                    return head.addr;
                }
            }
            fill_empty(vaddr, head);
            return head.addr;
        }
    }
    return 0;
}

fn invalidate_page(page: u32) void {
    var current = jump_in[page];
    jump_in[page] = null;
    for (0..ENDLESS) |_| {
        if (current) |entry| {
            remove_hash(entry.vaddr);
            current = entry.next;
            release(entry);
        } else {
            break;
        }
    }
    current = jump_out[page];
    jump_out[page] = null;
    for (0..ENDLESS) |_| {
        if (current) |entry| {
            _ = kill_pointer(entry.addr);
            current = entry.next;
            release(entry);
        } else {
            break;
        }
    }
}

const Range = struct {
    first: u32,
    last: u32,
};

fn block_range(head: *const Entry, page: u32, range: *Range, start: *u32, end: *u32) void {
    const vaddr = signed(head.vaddr);
    const last_byte = head.start +% head.length -% 1;
    if (vaddr >= signed(0x80000000) and vaddr < signed(0x80800000)) {
        start.* = (head.start ^ 0x80000000) >> 12;
        end.* = (last_byte ^ 0x80000000) >> 12;
    }
    if (vaddr >= signed(0xC0000000)) {
        const map = state.hot.memory_map[low_page(head.vaddr)];
        const physical: u32 = @truncate(@as(usize, head.vaddr) +% (map << 2) -% machine.rdram);
        start.* = (physical -% (head.vaddr -% head.start)) >> 12;
        end.* = (physical +% (head.start +% head.length -% head.vaddr) -% 1) >> 12;
    } else if (vaddr >= signed(0x80800000)) {
        start.* = 2048 + (((head.start ^ 0x80000000) >> 12) & 2047);
        end.* = 2048 + (((last_byte ^ 0x80000000) >> 12) & 2047);
    }
    if (start.* <= page and end.* >= page) {
        if (start.* < range.first) {
            range.first = start.*;
        }
        if (end.* > range.last) {
            range.last = end.*;
        }
    }
}

fn rdram_offset() usize {
    return (machine.rdram -% 0x80000000) >> 2;
}

fn mapped_to(entry: u32, block: u32) usize {
    const physical: usize = (entry & 0xFFFFF000) -% 0x80000000;
    return (machine.rdram +% physical -% (@as(usize, block) << 12)) >> 2;
}

fn unprotect(block: u32) void {
    if (block < 0x100000) {
        state.invalid_code[block] = 1;
    }
    if (block < 0x100000 and machine.lut_write[block] != 0) {
        state.hot.memory_map[block] = mapped_to(machine.lut_write[block], block);
        const real = machine.lut_write[block] >> 12;
        state.invalid_code[real] = 1;
        if (real >= 0x80000 and real < 0x80800) {
            state.hot.memory_map[real] = rdram_offset();
        }
    } else if (block >= 0x80000 and block < 0x80800) {
        state.hot.memory_map[block] = rdram_offset();
    }
}

fn forget_returns() void {
    state.hot.mini_ht = @splat(@splat(~@as(usize, 0)));
}

pub fn invalidate_block(block: u32) void {
    var page = block ^ 0x80000;
    if (block < 0x100000 and page > 262143 and machine.lut_read[block] != 0) {
        page = (machine.lut_read[block] ^ 0x80000000) >> 12;
    }
    page = capped(page);
    var range: Range = .{ .first = page, .last = page };
    var current = jump_in[page];
    var start: u32 = 0;
    var end: u32 = 0;
    for (0..ENDLESS) |_| {
        if (current) |head| {
            block_range(head, page, &range, &start, &end);
            current = head.next;
        } else {
            break;
        }
    }
    invalidate_page(page);
    var below = range.first;
    for (0..8) |_| {
        if (below >= page) {
            break;
        }
        invalidate_page(below);
        below = below + 1;
    }
    var above = page + 1;
    for (0..8) |_| {
        if (above >= range.last) {
            break;
        }
        invalidate_page(above);
        above = above + 1;
    }
    unprotect(block);
    forget_returns();
}

pub fn goldeneye_hack() void {
    if (goldeneye_table == 0) {
        return;
    }
    const map = ((machine.rom +% goldeneye_table -% 0x7F000000) >> 2) | WRITE_PROTECT;
    for (0x7F000..0x80000) |n| {
        state.hot.memory_map[n] = map;
    }
}

fn mark_candidate(page: u32) void {
    const bit = @as(u8, 1) << @as(u3, @intCast(page & 7));
    const index = (page & 2047) >> 3;
    restore_candidate[index] = restore_candidate[index] | bit;
    restore_candidate[index + 256] = restore_candidate[index + 256] | bit;
}

pub fn invalidate_all() void {
    for (0..4096) |page| {
        invalidate_page(@intCast(page));
    }
    for (0..1048576) |page| {
        if (state.invalid_code[page] == 0) {
            mark_candidate(@intCast(page));
        }
    }
    forget_returns();
    for (0..0x100000) |page| {
        if (page > 0x80000 and page <= 0xC0000) {
            continue;
        }
        if (machine.lut_read[page] != 0) {
            state.hot.memory_map[page] = mapped_to(machine.lut_read[page], @intCast(page));
            if (machine.lut_write[page] == 0 or state.invalid_code[page] == 0) {
                state.hot.memory_map[page] = state.hot.memory_map[page] | WRITE_PROTECT;
            }
        } else {
            state.hot.memory_map[page] = ~@as(usize, 0);
        }
    }
    goldeneye_hack();
}

pub fn invalidate_range(address: u32, size: usize) void {
    if (size == 0) {
        invalidate_all();
        return;
    }
    const begin = address >> 12;
    const end: u32 = @intCast((address + size - 1) >> 12);
    for (begin..end + 1) |page| {
        if (state.invalid_code[page] == 0) {
            invalidate_block(@intCast(page));
        }
    }
}

fn pages_dirty(head: *const Entry) bool {
    const vaddr = signed(head.vaddr);
    const first = head.start >> 12;
    const last = (head.start +% head.length -% 1) >> 12;
    var dirty: u8 = 0;
    if (vaddr >= signed(0x80000000) and vaddr < signed(0x80800000)) {
        for (first..last + 1) |i| {
            dirty = dirty | state.invalid_code[i];
        }
    } else if (vaddr >= signed(0xC0000000)) {
        for (first..last + 1) |i| {
            dirty = dirty | state.invalid_code[i];
            const physical = ((i << 12) +% (state.hot.memory_map[i] << 2) -% machine.rdram +% 0x80000000) >> 12;
            dirty = dirty | state.invalid_code[@as(u20, @truncate(physical))];
        }
    } else if (vaddr >= signed(0x80800000)) {
        dirty = 1;
    }
    return dirty != 0;
}

fn restore(head: *const Entry, page: u32) void {
    var physical = page;
    if (page < 2048 and machine.lut_read[low_page(head.vaddr)] != 0) {
        physical = (machine.lut_read[low_page(head.vaddr)] ^ 0x80000000) >> 12;
    }
    const clean = add_32(&jump_in[physical], head.vaddr, head.reg32, head.clean_addr, head.clean_addr, head.start, head.copy, head.length);
    if (head.reg32 == 0) {
        const bin = hash_bin(head.vaddr);
        for (0..2) |way| {
            if (matches(bin[way], head.vaddr) != null) {
                bin[way] = clean;
            }
        }
    }
}

pub fn clean_blocks(page: u32) void {
    var current = jump_dirty[page];
    for (0..ENDLESS) |_| {
        if (current) |head| {
            if (state.invalid_code[low_page(head.vaddr)] == 0 and alive(head.addr) and verify_dirty(head) == 0) {
                if (!pages_dirty(head) and alive(head.clean_addr)) {
                    restore(head, page);
                }
            }
            current = head.next;
        } else {
            return;
        }
    }
}

pub fn restore_candidates(count: u32) void {
    const first = (count >> 19) & 0x1fc;
    const bytes = restore_candidate[first..][0..4];
    const candidates = std.mem.readInt(u32, bytes, .little);
    if (candidates == 0) {
        return;
    }
    for (0..32) |i| {
        if (((candidates >> @as(u5, @intCast(i))) & 1) != 0) {
            clean_blocks(@intCast((first << 3) + i));
        }
    }
    std.mem.writeInt(u32, bytes, 0, .little);
}

fn expire_hash(block: i64, shift: u6) void {
    for (0..32) |i| {
        const bin = &hash_table[((expirep & 2047) << 5) + i];
        if (bin[1]) |entry| {
            if (expired(entry.addr, block, shift)) {
                bin[1] = null;
            }
        }
        if (bin[0]) |entry| {
            if (expired(entry.addr, block, shift)) {
                bin[0] = bin[1];
                bin[1] = null;
            }
        }
    }
}

pub fn expire() void {
    const used: u64 = @bitCast(x.out -% base_addr);
    const end: u32 = @intCast(((used >> (TARGET_SIZE_2 - 16)) + 16384) & 65535);
    const shift: u6 = TARGET_SIZE_2 - 3;
    for (0..65536) |_| {
        if (expirep == end) {
            return;
        }
        const block = base_addr + (@as(i64, expirep >> 13) << shift);
        const index = expirep & 2047;
        const phase = (expirep >> 11) & 3;
        if (phase == 0) {
            remove_matching(&jump_in[index], block, shift);
            remove_matching(&jump_dirty[index], block, shift);
            remove_matching(&jump_in[2048 + index], block, shift);
            remove_matching(&jump_dirty[2048 + index], block, shift);
        } else if (phase == 1) {
            kill_pointers(jump_out[index], block, shift);
            kill_pointers(jump_out[index + 2048], block, shift);
        } else if (phase == 2) {
            expire_hash(block, shift);
        } else {
            remove_matching(&jump_out[index], block, shift);
            remove_matching(&jump_out[2048 + index], block, shift);
        }
        expirep = (expirep + 1) & 65535;
    }
}

pub fn cleanup() void {
    for (0..4096) |n| {
        clear(&jump_in[n]);
    }
    for (0..4096) |n| {
        clear(&jump_out[n]);
    }
    for (0..4096) |n| {
        clear(&jump_dirty[n]);
    }
}

pub fn install() void {
    linker.check_addr = &check_addr;
    linker.add_link = &add_link;
}
