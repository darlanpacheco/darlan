const std = @import("std");
const kernel = @import("kernel.zig");
const kb = @import("k_memory_block.zig");
const bm = @import("k_memory_block_manager.zig");
const results = @import("svc_results.zig");
const k_page_table_base = @import("k_page_table_base.zig");

const MODULE: u32 = 168;
const PAGE: u64 = 0x1000;
const MAX_NRR: usize = 0x100;
const MAX_NRO: usize = 0x100;
const MAX_HASHES: usize = 0x400;
const NRO_MAGIC: u32 = 0x304F524E;
const TRIALS: usize = 64;

pub const RESULT_OUT_OF_ADDRESS_SPACE: u32 = MODULE | (2 << 9);
pub const RESULT_ALREADY_LOADED: u32 = MODULE | (3 << 9);
pub const RESULT_INVALID_NRO: u32 = MODULE | (4 << 9);
pub const RESULT_TOO_MANY_NRO: u32 = MODULE | (7 << 9);
pub const RESULT_TOO_MANY_NRR: u32 = MODULE | (8 << 9);
pub const RESULT_NOT_AUTHORIZED: u32 = MODULE | (9 << 9);
pub const RESULT_INVALID_ADDRESS: u32 = MODULE | (1025 << 9);
pub const RESULT_INVALID_SIZE: u32 = MODULE | (1026 << 9);
pub const RESULT_NOT_LOADED: u32 = MODULE | (1028 << 9);
pub const RESULT_NOT_REGISTERED: u32 = MODULE | (1029 << 9);

const Hash = [32]u8;

const NroInfo = struct {
    used: bool = false,
    base_address: u64 = 0,
    nro_heap_address: u64 = 0,
    nro_heap_size: u64 = 0,
    bss_heap_address: u64 = 0,
    bss_heap_size: u64 = 0,
    code_size: u64 = 0,
    rw_size: u64 = 0,
    module_id: [32]u8 = @splat(0),
};

const NrrInfo = struct {
    used: bool = false,
    heap_address: u64 = 0,
    heap_size: u64 = 0,
    hash_count: usize = 0,
    hashes: [MAX_HASHES]Hash = undefined,
};

const Region = struct { address: u64, size: u64 };

var nro_infos: [MAX_NRO]NroInfo = @splat(.{});
var nrr_infos: [MAX_NRR]NrrInfo = @splat(.{});
var random = std.Random.DefaultPrng.init(0x524F);

fn is_aligned(value: u64) bool {
    return (value & (PAGE - 1)) == 0;
}

fn validate_address_and_non_zero_size(address: u64, size: u64) u32 {
    if (!is_aligned(address)) {
        return RESULT_INVALID_ADDRESS;
    }
    if (size == 0 or !is_aligned(size) or address +% size <= address) {
        return RESULT_INVALID_SIZE;
    }
    return results.SUCCESS;
}

fn validate_address_and_size(address: u64, size: u64) u32 {
    if (!is_aligned(address)) {
        return RESULT_INVALID_ADDRESS;
    }
    if (!is_aligned(size) or (size != 0 and address +% size <= address)) {
        return RESULT_INVALID_SIZE;
    }
    return results.SUCCESS;
}

fn read32(address: u64) u32 {
    return @truncate(kernel.memory.read(address, 4));
}

pub fn register_module_info(nrr_address: u64, nrr_size: u64) u32 {
    const checked = validate_address_and_non_zero_size(nrr_address, nrr_size);
    if (checked != results.SUCCESS) {
        return checked;
    }
    var slot: usize = MAX_NRR;
    for (0..MAX_NRR) |i| {
        if (!nrr_infos[i].used) {
            slot = i;
            break;
        }
    }
    if (slot == MAX_NRR) {
        return RESULT_TOO_MANY_NRR;
    }
    const hashes_offset = read32(nrr_address + 0x340);
    const count: usize = @min(@as(usize, read32(nrr_address + 0x344)), MAX_HASHES);
    const info = &nrr_infos[slot];
    info.used = true;
    info.heap_address = nrr_address;
    info.heap_size = nrr_size;
    info.hash_count = count;
    for (0..count) |i| {
        _ = kernel.memory.read_bytes(nrr_address + hashes_offset + i * 32, &info.hashes[i]);
    }
    return results.SUCCESS;
}

pub fn unregister_module_info(nrr_address: u64) u32 {
    if (!is_aligned(nrr_address)) {
        return RESULT_INVALID_ADDRESS;
    }
    for (0..MAX_NRR) |i| {
        if (nrr_infos[i].used and nrr_infos[i].heap_address == nrr_address) {
            nrr_infos[i] = .{};
            return results.SUCCESS;
        }
    }
    return RESULT_NOT_REGISTERED;
}

fn has_nro_hash(base_address: u64, nro_size: u64) bool {
    var hash: Hash = undefined;
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    var offset: u64 = 0;
    var chunk: [0x1000]u8 = undefined;
    for (0..(nro_size / PAGE) + 1) |_| {
        if (offset >= nro_size) {
            break;
        }
        const length: usize = @intCast(@min(PAGE, nro_size - offset));
        _ = kernel.memory.read_bytes(base_address + offset, chunk[0..length]);
        sha.update(chunk[0..length]);
        offset = offset + length;
    }
    sha.final(&hash);
    for (0..MAX_NRR) |i| {
        if (!nrr_infos[i].used) {
            continue;
        }
        for (0..nrr_infos[i].hash_count) |j| {
            if (std.mem.eql(u8, &nrr_infos[i].hashes[j], &hash)) {
                return true;
            }
        }
    }
    return false;
}

fn validate_nro(info: *NroInfo, expected_size: u64, expected_bss: u64, rx: *u64, ro: *u64, rw: *u64) u32 {
    const base = info.base_address;
    if (read32(base + 0x10) != NRO_MAGIC) {
        return RESULT_INVALID_NRO;
    }
    const nro_size: u64 = read32(base + 0x18);
    const text_offset: u64 = read32(base + 0x20);
    const text_size: u64 = read32(base + 0x24);
    const ro_offset: u64 = read32(base + 0x28);
    const ro_size: u64 = read32(base + 0x2C);
    const rw_offset: u64 = read32(base + 0x30);
    const rw_size: u64 = read32(base + 0x34);
    const bss_size: u64 = read32(base + 0x38);
    if (nro_size != expected_size or bss_size != expected_bss) {
        return RESULT_INVALID_NRO;
    }
    if (!is_aligned(text_size) or !is_aligned(ro_size) or !is_aligned(rw_size) or !is_aligned(bss_size)) {
        return RESULT_INVALID_NRO;
    }
    if (text_offset > ro_offset or ro_offset > rw_offset or text_offset != 0) {
        return RESULT_INVALID_NRO;
    }
    if (text_offset + text_size != ro_offset or ro_offset + ro_size != rw_offset or rw_offset + rw_size != nro_size) {
        return RESULT_INVALID_NRO;
    }
    if (!has_nro_hash(base, nro_size)) {
        return RESULT_NOT_AUTHORIZED;
    }
    var module_id: [32]u8 = undefined;
    _ = kernel.memory.read_bytes(base + 0x40, &module_id);
    for (0..MAX_NRO) |i| {
        if (nro_infos[i].used and std.mem.eql(u8, &nro_infos[i].module_id, &module_id)) {
            return RESULT_ALREADY_LOADED;
        }
    }
    info.module_id = module_id;
    rx.* = text_size;
    ro.* = ro_size;
    rw.* = rw_size;
    return results.SUCCESS;
}

fn setup_regions(regions: *[2]Region, nro_address: u64, nro_size: u64, bss_address: u64, bss_size: u64) usize {
    regions[0] = .{ .address = nro_address, .size = nro_size };
    if (bss_size > 0) {
        regions[1] = .{ .address = bss_address, .size = bss_size };
        return 2;
    }
    return 1;
}

fn unmap_regions(mapped_address: u64, regions: *const [2]Region, count: usize) u32 {
    var total: u64 = 0;
    for (0..count) |i| {
        total = total + regions[i].size;
    }
    var offset = total;
    for (0..count) |i| {
        const region = regions[count - 1 - i];
        offset = offset - region.size;
        const result = kernel.page_table.unmap_code_memory(mapped_address + offset, region.address, region.size);
        if (result != results.SUCCESS) {
            return result;
        }
    }
    return results.SUCCESS;
}

fn ensure_guard_pages(address: u64, size: u64) u32 {
    var info: bm.Info = undefined;
    var page: k_page_table_base.PageInfo = .{};
    var result = kernel.page_table.query_info(&info, &page, address - 1);
    if (result != results.SUCCESS) {
        return result;
    }
    if ((info.state & 0xFF) != kb.SVC_FREE) {
        return results.INVALID_STATE;
    }
    result = kernel.page_table.query_info(&info, &page, address + size);
    if (result != results.SUCCESS) {
        return result;
    }
    if ((info.state & 0xFF) != kb.SVC_FREE) {
        return results.INVALID_STATE;
    }
    return results.SUCCESS;
}

fn map_regions_at(mapped_address: u64, regions: *const [2]Region, count: usize) u32 {
    var mapped_size: u64 = 0;
    for (0..count) |i| {
        const result = kernel.page_table.map_code_memory(mapped_address + mapped_size, regions[i].address, regions[i].size);
        if (result != results.SUCCESS) {
            _ = unmap_regions(mapped_address, regions, i);
            return result;
        }
        mapped_size = mapped_size + regions[i].size;
    }
    const guarded = ensure_guard_pages(mapped_address, mapped_size);
    if (guarded != results.SUCCESS) {
        _ = unmap_regions(mapped_address, regions, count);
    }
    return guarded;
}

fn map_nro(out: *u64, regions: *const [2]Region, count: usize) u32 {
    const start_page = kernel.aslr_start / PAGE;
    const page_count = kernel.aslr_size / PAGE;
    for (0..TRIALS) |_| {
        const address = (start_page + random.random().uintLessThan(u64, page_count)) * PAGE;
        if (map_regions_at(address, regions, count) == results.SUCCESS) {
            out.* = address;
            return results.SUCCESS;
        }
    }
    return RESULT_OUT_OF_ADDRESS_SPACE;
}

fn set_nro_perms(base: u64, rx: u64, ro: u64, rw: u64) u32 {
    var result = kernel.page_table.set_process_memory_permission(base, rx, kb.SVC_PERMISSION_READ | kb.SVC_PERMISSION_EXECUTE);
    if (result != results.SUCCESS) {
        return result;
    }
    result = kernel.page_table.set_process_memory_permission(base + rx, ro, kb.SVC_PERMISSION_READ);
    if (result != results.SUCCESS) {
        return result;
    }
    return kernel.page_table.set_process_memory_permission(base + rx + ro, rw, kb.SVC_PERMISSION_READ | kb.SVC_PERMISSION_WRITE);
}

pub fn map_manual_load_module_memory(out: *u64, nro_address: u64, nro_size: u64, bss_address: u64, bss_size: u64) u32 {
    var checked = validate_address_and_non_zero_size(nro_address, nro_size);
    if (checked != results.SUCCESS) {
        return checked;
    }
    checked = validate_address_and_size(bss_address, bss_size);
    if (checked != results.SUCCESS) {
        return checked;
    }
    if (nro_size +% bss_size < nro_size) {
        return RESULT_INVALID_SIZE;
    }
    var slot: usize = MAX_NRO;
    for (0..MAX_NRO) |i| {
        if (!nro_infos[i].used) {
            slot = i;
            break;
        }
    }
    if (slot == MAX_NRO) {
        return RESULT_TOO_MANY_NRO;
    }
    const info = &nro_infos[slot];
    info.* = .{};
    info.nro_heap_address = nro_address;
    info.nro_heap_size = nro_size;
    info.bss_heap_address = bss_address;
    info.bss_heap_size = bss_size;
    var regions: [2]Region = undefined;
    const count = setup_regions(&regions, nro_address, nro_size, bss_address, bss_size);
    var result = map_nro(&info.base_address, &regions, count);
    if (result != results.SUCCESS) {
        info.* = .{};
        return result;
    }
    var rx: u64 = 0;
    var ro: u64 = 0;
    var rw: u64 = 0;
    result = validate_nro(info, nro_size, bss_size, &rx, &ro, &rw);
    if (result == results.SUCCESS) {
        result = set_nro_perms(info.base_address, rx, ro, rw + bss_size);
    }
    if (result != results.SUCCESS) {
        _ = unmap_regions(info.base_address, &regions, count);
        info.* = .{};
        return result;
    }
    info.used = true;
    info.code_size = rx + ro;
    info.rw_size = rw;
    out.* = info.base_address;
    return results.SUCCESS;
}

pub fn unmap_manual_load_module_memory(nro_address: u64) u32 {
    if (!is_aligned(nro_address)) {
        return RESULT_INVALID_ADDRESS;
    }
    for (0..MAX_NRO) |i| {
        if (nro_infos[i].used and nro_infos[i].base_address == nro_address) {
            const backup = nro_infos[i];
            nro_infos[i] = .{};
            var regions: [2]Region = undefined;
            const count = setup_regions(&regions, backup.nro_heap_address, backup.code_size + backup.rw_size, backup.bss_heap_address, backup.bss_heap_size);
            return unmap_regions(backup.base_address, &regions, count);
        }
    }
    return RESULT_NOT_LOADED;
}
