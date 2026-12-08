const kb = @import("k_memory_block.zig");
const bm = @import("k_memory_block_manager.zig");
const results = @import("svc_results.zig");
const mem = @import("memory.zig");

pub const PAGE_SIZE: u64 = 0x1000;
pub const DEFAULT_MEMORY_IGNORE_ATTR: u8 = kb.ATTR_IPC_LOCKED | kb.ATTR_DEVICE_SHARED;

pub const CheckOut = struct {
    state: u32 = 0,
    permission: u8 = 0,
    attribute: u8 = 0,
    blocks_needed: usize = 0,
};

pub const PageInfo = struct {
    flags: u32 = 0,
};

fn align_down(value: u64, alignment: u64) u64 {
    return (value / alignment) * alignment;
}

fn align_up(value: u64, alignment: u64) u64 {
    return align_down(value + alignment - 1, alignment);
}

pub const PageTable = struct {
    manager: bm.Manager = .{},
    address_space_start: u64 = 0,
    address_space_end: u64 = 0,
    memory: ?*mem.Memory = null,
    heap_region_start: u64 = 0,
    heap_region_end: u64 = 0,
    current_heap_end: u64 = 0,
    max_heap_size: u64 = 0,
    alias_region_start: u64 = 0,
    mapped_physical_memory_size: u64 = 0,

    fn host_permission(permission: u8) u8 {
        if ((permission & kb.PERM_NOT_MAPPED) != 0) {
            return 0;
        }
        return permission & kb.PERM_USER_MASK;
    }

    fn operate_change_permissions(self: *PageTable, address: u64, num_pages: u64, permission: u8) u32 {
        if (self.memory) |memory| {
            _ = memory.protect(address, num_pages * PAGE_SIZE, host_permission(permission));
        }
        return results.SUCCESS;
    }

    fn operate_unmap(self: *PageTable, address: u64, num_pages: u64) u32 {
        if (self.memory) |memory| {
            memory.unmap(address, num_pages * PAGE_SIZE);
        }
        return results.SUCCESS;
    }

    fn operate_map_alias(self: *PageTable, dst: u64, src: u64, num_pages: u64, permission: u8, state: u32) u32 {
        if (self.memory) |memory| {
            if (!memory.map_alias(dst, src, num_pages * PAGE_SIZE, host_permission(permission), state)) {
                return results.OUT_OF_RESOURCE;
            }
        }
        return results.SUCCESS;
    }

    pub fn contains(self: *const PageTable, address: u64, size: u64) bool {
        return self.address_space_start <= address and address < address +% size and address +% size -% 1 <= self.address_space_end -% 1;
    }

    pub fn check_state_info(self: *const PageTable, info: *const bm.Info, state_mask: u32, state: u32, perm_mask: u8, permission: u8, attr_mask: u8, attribute: u8) u32 {
        _ = self;
        if ((info.state & state_mask) != state) {
            return results.INVALID_CURRENT_MEMORY;
        }
        if ((info.permission & perm_mask) != permission) {
            return results.INVALID_CURRENT_MEMORY;
        }
        if ((info.attribute & attr_mask) != attribute) {
            return results.INVALID_CURRENT_MEMORY;
        }
        return results.SUCCESS;
    }

    pub fn check_state_contiguous(self: *const PageTable, out_blocks_needed: ?*usize, address: u64, size: u64, state_mask: u32, state: u32, perm_mask: u8, permission: u8, attr_mask: u8, attribute: u8) u32 {
        const last_address = address + size - 1;
        var index = self.manager.find_index(address);
        var info = bm.Manager.memory_info(&self.manager.blocks[index]);
        const blocks_for_start_align: usize = if (align_down(address, PAGE_SIZE) != info.address) 1 else 0;
        for (0..bm.MAX_BLOCKS) |_| {
            const result = self.check_state_info(&info, state_mask, state, perm_mask, permission, attr_mask, attribute);
            if (result != results.SUCCESS) {
                return result;
            }
            if (last_address <= info.last_address()) {
                break;
            }
            index = index + 1;
            info = bm.Manager.memory_info(&self.manager.blocks[index]);
        }
        const blocks_for_end_align: usize = if (align_up(address + size, PAGE_SIZE) != info.end_address()) 1 else 0;
        if (out_blocks_needed) |out| {
            out.* = blocks_for_start_align + blocks_for_end_align;
        }
        return results.SUCCESS;
    }

    pub fn check_state_range(self: *const PageTable, out: ?*CheckOut, first_index: usize, last_address: u64, state_mask: u32, state: u32, perm_mask: u8, permission: u8, attr_mask: u8, attribute: u8, ignore_attr: u8) u32 {
        var index = first_index;
        var info = bm.Manager.memory_info(&self.manager.blocks[index]);
        const first_state = info.state;
        const first_permission = info.permission;
        const first_attribute = info.attribute;
        for (0..bm.MAX_BLOCKS) |_| {
            if (info.state != first_state) {
                return results.INVALID_CURRENT_MEMORY;
            }
            if (info.permission != first_permission) {
                return results.INVALID_CURRENT_MEMORY;
            }
            if ((info.attribute | ignore_attr) != (first_attribute | ignore_attr)) {
                return results.INVALID_CURRENT_MEMORY;
            }
            const result = self.check_state_info(&info, state_mask, state, perm_mask, permission, attr_mask, attribute);
            if (result != results.SUCCESS) {
                return result;
            }
            if (last_address <= info.last_address()) {
                break;
            }
            index = index + 1;
            info = bm.Manager.memory_info(&self.manager.blocks[index]);
        }
        if (out) |found| {
            found.state = first_state;
            found.permission = first_permission;
            found.attribute = first_attribute & ~ignore_attr;
            const blocks_for_end_align: usize = if (align_down(last_address, PAGE_SIZE) + PAGE_SIZE != info.end_address()) 1 else 0;
            found.blocks_needed = blocks_for_end_align;
        }
        return results.SUCCESS;
    }

    pub fn check_memory_state(self: *const PageTable, out: ?*CheckOut, address: u64, size: u64, state_mask: u32, state: u32, perm_mask: u8, permission: u8, attr_mask: u8, attribute: u8, ignore_attr: u8) u32 {
        const last_address = address + size - 1;
        const index = self.manager.find_index(address);
        const result = self.check_state_range(out, index, last_address, state_mask, state, perm_mask, permission, attr_mask, attribute, ignore_attr);
        if (result != results.SUCCESS) {
            return result;
        }
        if (out) |found| {
            if (align_down(address, PAGE_SIZE) != self.manager.blocks[index].address) {
                found.blocks_needed = found.blocks_needed + 1;
            }
        }
        return results.SUCCESS;
    }

    pub fn check_state(self: *const PageTable, address: u64, size: u64, state_mask: u32, state: u32, perm_mask: u8, permission: u8, attr_mask: u8, attribute: u8) u32 {
        return self.check_memory_state(null, address, size, state_mask, state, perm_mask, permission, attr_mask, attribute, DEFAULT_MEMORY_IGNORE_ATTR);
    }

    pub fn query_info_impl(self: *const PageTable, out_info: *bm.Info, out_page: *PageInfo, address: u64) u32 {
        if (self.manager.find_block(address)) |block| {
            out_info.* = bm.Manager.memory_info(block);
            out_page.flags = 0;
            return results.SUCCESS;
        }
        return results.INVALID_CURRENT_MEMORY;
    }

    pub fn query_info(self: *const PageTable, out_info: *bm.Info, out_page: *PageInfo, address: u64) u32 {
        if (!self.contains(address, 1)) {
            out_info.* = .{
                .address = self.address_space_end,
                .size = 0 -% self.address_space_end,
                .state = kb.SVC_INACCESSIBLE,
                .device_disable_merge_left_count = 0,
                .device_disable_merge_right_count = 0,
                .ipc_lock_count = 0,
                .device_use_count = 0,
                .ipc_disable_merge_count = 0,
                .permission = kb.PERM_NONE,
                .attribute = kb.ATTR_NONE,
                .original_permission = kb.PERM_NONE,
                .disable_merge_attribute = kb.MERGE_NONE,
            };
            out_page.flags = 0;
            return results.SUCCESS;
        }
        return self.query_info_impl(out_info, out_page, address);
    }

    pub fn set_memory_permission(self: *PageTable, address: u64, size: u64, svc_permission: u8) u32 {
        const num_pages = size / PAGE_SIZE;
        var out: CheckOut = .{};
        const checked = self.check_memory_state(&out, address, size, kb.FLAG_CAN_REPROTECT, kb.FLAG_CAN_REPROTECT, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (checked != results.SUCCESS) {
            return checked;
        }
        const new_permission = kb.convert_permission(svc_permission);
        if (out.permission == new_permission) {
            return results.SUCCESS;
        }
        if (!self.manager.can_allocate(out.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const operated = self.operate_change_permissions(address, num_pages, new_permission);
        if (operated != results.SUCCESS) {
            return operated;
        }
        self.manager.update(address, num_pages, out.state, new_permission, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NONE);
        return results.SUCCESS;
    }

    pub fn set_memory_attribute(self: *PageTable, address: u64, size: u64, mask: u8, attribute: u8) u32 {
        const num_pages = size / PAGE_SIZE;
        const attribute_test_mask: u8 = ~(kb.ATTR_SET_MASK | kb.ATTR_DEVICE_SHARED);
        const uncached_flag: u32 = if ((mask & kb.ATTR_UNCACHED) != 0) kb.FLAG_CAN_CHANGE_ATTRIBUTE else 0;
        const locked_flag: u32 = if ((mask & kb.ATTR_PERMISSION_LOCKED) != 0) kb.FLAG_CAN_PERMISSION_LOCK else 0;
        const state_test_mask = uncached_flag | locked_flag;
        var out: CheckOut = .{};
        const checked = self.check_memory_state(&out, address, size, state_test_mask, state_test_mask, kb.PERM_NONE, kb.PERM_NONE, attribute_test_mask, kb.ATTR_NONE, ~attribute_test_mask);
        if (checked != results.SUCCESS) {
            return checked;
        }
        if (!self.manager.can_allocate(out.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        if ((mask & kb.ATTR_UNCACHED) != 0) {
            const operated = self.operate_change_permissions(address, num_pages, out.permission);
            if (operated != results.SUCCESS) {
                return operated;
            }
        }
        self.manager.update_attribute(address, num_pages, mask, attribute);
        return results.SUCCESS;
    }

    pub fn map_memory(self: *PageTable, dst_address: u64, src_address: u64, size: u64) u32 {
        var src: CheckOut = .{};
        const src_checked = self.check_memory_state(&src, src_address, size, kb.FLAG_CAN_ALIAS, kb.FLAG_CAN_ALIAS, kb.PERM_ALL, kb.PERM_USER_READ_WRITE, kb.ATTR_ALL, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (src_checked != results.SUCCESS) {
            return src_checked;
        }
        var dst: CheckOut = .{};
        const dst_checked = self.check_memory_state(&dst, dst_address, size, kb.STATE_ALL, kb.STATE_FREE, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_NONE, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (dst_checked != results.SUCCESS) {
            return dst_checked;
        }
        if (!self.manager.can_allocate(src.blocks_needed + dst.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const num_pages = size / PAGE_SIZE;
        const new_src_permission: u8 = kb.PERM_KERNEL_READ | kb.PERM_NOT_MAPPED;
        const changed = self.operate_change_permissions(src_address, num_pages, new_src_permission);
        if (changed != results.SUCCESS) {
            return changed;
        }
        const mapped = self.operate_map_alias(dst_address, src_address, num_pages, kb.PERM_USER_READ_WRITE, kb.STATE_STACK);
        if (mapped != results.SUCCESS) {
            _ = self.operate_change_permissions(src_address, num_pages, kb.PERM_USER_READ_WRITE);
            return mapped;
        }
        self.manager.update(src_address, num_pages, src.state, new_src_permission, kb.ATTR_LOCKED, kb.MERGE_LOCKED, kb.MERGE_NONE);
        self.manager.update(dst_address, num_pages, kb.STATE_STACK, kb.PERM_USER_READ_WRITE, kb.ATTR_NONE, kb.MERGE_NORMAL, kb.MERGE_NONE);
        return results.SUCCESS;
    }

    pub fn unmap_memory(self: *PageTable, dst_address: u64, src_address: u64, size: u64) u32 {
        var src: CheckOut = .{};
        const src_checked = self.check_memory_state(&src, src_address, size, kb.FLAG_CAN_ALIAS, kb.FLAG_CAN_ALIAS, kb.PERM_ALL, kb.PERM_NOT_MAPPED | kb.PERM_KERNEL_READ, kb.ATTR_ALL, kb.ATTR_LOCKED, DEFAULT_MEMORY_IGNORE_ATTR);
        if (src_checked != results.SUCCESS) {
            return src_checked;
        }
        var dst: CheckOut = .{};
        const dst_checked = self.check_memory_state(&dst, dst_address, size, kb.STATE_ALL, kb.STATE_STACK, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (dst_checked != results.SUCCESS) {
            return dst_checked;
        }
        if (!self.manager.can_allocate(src.blocks_needed + dst.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const num_pages = size / PAGE_SIZE;
        _ = self.operate_unmap(dst_address, num_pages);
        _ = self.operate_change_permissions(src_address, num_pages, kb.PERM_USER_READ_WRITE);
        self.manager.update(src_address, num_pages, src.state, kb.PERM_USER_READ_WRITE, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_LOCKED);
        self.manager.update(dst_address, num_pages, kb.STATE_FREE, kb.PERM_NONE, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NORMAL);
        return results.SUCCESS;
    }

    pub fn initialize(self: *PageTable, memory: *mem.Memory, start: u64, end: u64) void {
        self.memory = memory;
        self.address_space_start = start;
        self.address_space_end = end;
        self.manager.initialize(start, end);
    }

    pub fn map_new(self: *PageTable, address: u64, size: u64, svc_permission: u8, state: u32) bool {
        const memory = if (self.memory) |found| found else return false;
        if (!memory.map_new(address, size, svc_permission, state)) {
            return false;
        }
        self.manager.update(address, size / PAGE_SIZE, state, kb.convert_permission(svc_permission), kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NONE);
        return true;
    }

    pub fn map_alias(self: *PageTable, address: u64, source: u64, size: u64, svc_permission: u8, state: u32) bool {
        const memory = if (self.memory) |found| found else return false;
        if (!memory.map_alias(address, source, size, svc_permission, state)) {
            return false;
        }
        self.manager.update(address, size / PAGE_SIZE, state, kb.convert_permission(svc_permission), kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NONE);
        return true;
    }

    pub fn unmap(self: *PageTable, address: u64, size: u64) void {
        if (self.memory) |memory| {
            memory.unmap(address, size);
        }
        self.manager.update(address, size / PAGE_SIZE, kb.STATE_FREE, kb.PERM_NONE, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NONE);
    }

    pub fn set_heap_size(self: *PageTable, out: *u64, size: u64) u32 {
        if (size > self.heap_region_end - self.heap_region_start) {
            return results.OUT_OF_MEMORY;
        }
        if (size > self.max_heap_size) {
            return results.OUT_OF_MEMORY;
        }
        const current_size = self.current_heap_end - self.heap_region_start;
        if (size < current_size) {
            var checked: CheckOut = .{};
            const result = self.check_memory_state(&checked, self.heap_region_start + size, current_size - size, kb.STATE_ALL, kb.STATE_NORMAL, kb.PERM_ALL, kb.PERM_USER_READ_WRITE, kb.ATTR_ALL, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
            if (result != results.SUCCESS) {
                return result;
            }
            if (!self.manager.can_allocate(checked.blocks_needed)) {
                return results.OUT_OF_RESOURCE;
            }
            const num_pages = (current_size - size) / PAGE_SIZE;
            _ = self.operate_unmap(self.heap_region_start + size, num_pages);
            const clear_merge: u8 = if (size == 0) kb.MERGE_NORMAL else kb.MERGE_NONE;
            self.manager.update(self.heap_region_start + size, num_pages, kb.STATE_FREE, kb.PERM_NONE, kb.ATTR_NONE, kb.MERGE_NONE, clear_merge);
            self.current_heap_end = self.heap_region_start + size;
            out.* = self.heap_region_start;
            return results.SUCCESS;
        }
        if (size == current_size) {
            out.* = self.heap_region_start;
            return results.SUCCESS;
        }
        const allocation_size = size - current_size;
        var checked: CheckOut = .{};
        const result = self.check_memory_state(&checked, self.current_heap_end, allocation_size, kb.STATE_ALL, kb.STATE_FREE, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_NONE, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (result != results.SUCCESS) {
            return result;
        }
        if (!self.manager.can_allocate(checked.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const num_pages = allocation_size / PAGE_SIZE;
        const memory = if (self.memory) |found| found else return results.OUT_OF_MEMORY;
        if (!memory.map_new(self.current_heap_end, allocation_size, kb.PERM_USER_READ_WRITE & kb.PERM_USER_MASK, kb.STATE_NORMAL)) {
            return results.OUT_OF_MEMORY;
        }
        const set_merge: u8 = if (self.heap_region_start == self.current_heap_end) kb.MERGE_NORMAL else kb.MERGE_NONE;
        self.manager.update(self.current_heap_end, num_pages, kb.STATE_NORMAL, kb.PERM_USER_READ_WRITE, kb.ATTR_NONE, set_merge, kb.MERGE_NONE);
        self.current_heap_end = self.heap_region_start + size;
        out.* = self.heap_region_start;
        return results.SUCCESS;
    }

    pub fn map_physical_memory(self: *PageTable, address: u64, size: u64) u32 {
        const last_address = address + size - 1;
        var mapped_size: u64 = 0;
        var cur_address = address;
        var index = self.manager.find_index(cur_address);
        for (0..bm.MAX_BLOCKS) |_| {
            const info = bm.Manager.memory_info(&self.manager.blocks[index]);
            if (last_address <= info.last_address()) {
                if (info.state != kb.STATE_FREE) {
                    mapped_size = mapped_size + (last_address + 1 - cur_address);
                }
                break;
            }
            if (info.state != kb.STATE_FREE) {
                mapped_size = mapped_size + info.end_address() - cur_address;
            }
            cur_address = info.end_address();
            index = index + 1;
        }
        if (size == mapped_size) {
            return results.SUCCESS;
        }
        var num_allocator_blocks: usize = 0;
        cur_address = address;
        index = self.manager.find_index(cur_address);
        for (0..bm.MAX_BLOCKS) |_| {
            const info = bm.Manager.memory_info(&self.manager.blocks[index]);
            if (info.state == kb.STATE_FREE) {
                if (info.address < address) {
                    num_allocator_blocks = num_allocator_blocks + 1;
                }
                if (last_address < info.last_address()) {
                    num_allocator_blocks = num_allocator_blocks + 1;
                }
            }
            if (last_address <= info.last_address()) {
                break;
            }
            index = index + 1;
        }
        if (!self.manager.can_allocate(num_allocator_blocks)) {
            return results.OUT_OF_RESOURCE;
        }
        const memory = if (self.memory) |found| found else return results.OUT_OF_MEMORY;
        cur_address = address;
        index = self.manager.find_index(cur_address);
        for (0..bm.MAX_BLOCKS) |_| {
            const info = bm.Manager.memory_info(&self.manager.blocks[index]);
            if (info.state == kb.STATE_FREE) {
                const map_start = if (info.address > cur_address) info.address else cur_address;
                const map_end = if (info.end_address() < last_address + 1) info.end_address() else last_address + 1;
                if (!memory.map_new(map_start, map_end - map_start, kb.PERM_USER_READ_WRITE & kb.PERM_USER_MASK, kb.STATE_NORMAL)) {
                    return results.OUT_OF_MEMORY;
                }
            }
            if (last_address <= info.last_address()) {
                break;
            }
            cur_address = info.end_address();
            index = index + 1;
        }
        self.mapped_physical_memory_size = self.mapped_physical_memory_size + (size - mapped_size);
        const set_merge: u8 = if (address == self.alias_region_start) kb.MERGE_NORMAL else kb.MERGE_NONE;
        self.manager.update_if_match(address, size / PAGE_SIZE, kb.STATE_FREE, kb.PERM_NONE, kb.ATTR_NONE, kb.STATE_NORMAL, kb.PERM_USER_READ_WRITE, kb.ATTR_NONE, set_merge, kb.MERGE_NONE);
        return results.SUCCESS;
    }

    pub fn unmap_physical_memory(self: *PageTable, address: u64, size: u64) u32 {
        const last_address = address + size - 1;
        var map_start_address: u64 = 0;
        var map_last_address: u64 = 0;
        var cur_address = address;
        var mapped_size: u64 = 0;
        var num_allocator_blocks: usize = 0;
        var index = self.manager.find_index(cur_address);
        for (0..bm.MAX_BLOCKS) |_| {
            const info = bm.Manager.memory_info(&self.manager.blocks[index]);
            const is_normal = info.state == kb.STATE_NORMAL and info.attribute == kb.ATTR_NONE;
            const is_free = info.state == kb.STATE_FREE;
            if (!(is_normal or is_free)) {
                return results.INVALID_CURRENT_MEMORY;
            }
            if (is_normal) {
                if (map_start_address == 0) {
                    map_start_address = cur_address;
                }
                map_last_address = if (last_address >= info.last_address()) info.last_address() else last_address;
                if (info.address < address) {
                    num_allocator_blocks = num_allocator_blocks + 1;
                }
                if (last_address < info.last_address()) {
                    num_allocator_blocks = num_allocator_blocks + 1;
                }
                mapped_size = mapped_size + (map_last_address + 1 - cur_address);
            }
            if (last_address <= info.last_address()) {
                break;
            }
            cur_address = info.end_address();
            index = index + 1;
        }
        if (mapped_size == 0) {
            return results.SUCCESS;
        }
        if (!self.manager.can_allocate(num_allocator_blocks)) {
            return results.OUT_OF_RESOURCE;
        }
        cur_address = address;
        index = self.manager.find_index(cur_address);
        const first = bm.Manager.memory_info(&self.manager.blocks[index]);
        const clear_merge: u8 = if (first.state == kb.STATE_NORMAL and first.address == self.alias_region_start and first.address == address) kb.MERGE_NORMAL else kb.MERGE_NONE;
        for (0..bm.MAX_BLOCKS) |_| {
            const info = bm.Manager.memory_info(&self.manager.blocks[index]);
            if (info.state == kb.STATE_NORMAL) {
                const end = if (info.end_address() < last_address + 1) info.end_address() else last_address + 1;
                _ = self.operate_unmap(cur_address, (end - cur_address) / PAGE_SIZE);
            }
            if (last_address <= info.last_address()) {
                break;
            }
            cur_address = info.end_address();
            index = index + 1;
        }
        self.mapped_physical_memory_size = self.mapped_physical_memory_size - mapped_size;
        self.manager.update(address, size / PAGE_SIZE, kb.STATE_FREE, kb.PERM_NONE, kb.ATTR_NONE, kb.MERGE_NONE, clear_merge);
        return results.SUCCESS;
    }

    pub fn map_page_group(self: *PageTable, address: u64, source: u64, size: u64, state: u32, svc_permission: u8) u32 {
        if (!self.contains(address, size)) {
            return results.INVALID_CURRENT_MEMORY;
        }
        var checked: CheckOut = .{};
        const result = self.check_memory_state(&checked, address, size, kb.STATE_ALL, kb.STATE_FREE, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_NONE, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (result != results.SUCCESS) {
            return result;
        }
        if (!self.manager.can_allocate(checked.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const permission = kb.convert_permission(svc_permission);
        const mapped = self.operate_map_alias(address, source, size / PAGE_SIZE, permission, state);
        if (mapped != results.SUCCESS) {
            return mapped;
        }
        self.manager.update(address, size / PAGE_SIZE, state, permission, kb.ATTR_NONE, kb.MERGE_NORMAL, kb.MERGE_NONE);
        return results.SUCCESS;
    }

    pub fn unmap_page_group(self: *PageTable, address: u64, size: u64, state: u32) u32 {
        if (!self.contains(address, size)) {
            return results.INVALID_CURRENT_MEMORY;
        }
        var checked: CheckOut = .{};
        const result = self.check_memory_state(&checked, address, size, kb.STATE_ALL, state, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (result != results.SUCCESS) {
            return result;
        }
        if (!self.manager.can_allocate(checked.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        _ = self.operate_unmap(address, size / PAGE_SIZE);
        self.manager.update(address, size / PAGE_SIZE, kb.STATE_FREE, kb.PERM_NONE, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NORMAL);
        return results.SUCCESS;
    }

    pub fn lock_memory_and_open(self: *PageTable, address: u64, size: u64, state_mask: u32, state: u32, perm_mask: u8, permission: u8, attr_mask: u8, attribute: u8, new_permission: u8, lock_attr: u8) u32 {
        const num_pages = size / PAGE_SIZE;
        if (!self.contains(address, size)) {
            return results.INVALID_CURRENT_MEMORY;
        }
        var out: CheckOut = .{};
        const checked = self.check_memory_state(&out, address, size, state_mask | kb.FLAG_REFERENCE_COUNTED, state | kb.FLAG_REFERENCE_COUNTED, perm_mask, permission, attr_mask, attribute, DEFAULT_MEMORY_IGNORE_ATTR);
        if (checked != results.SUCCESS) {
            return checked;
        }
        if (!self.manager.can_allocate(out.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const new_perm = if (new_permission != kb.PERM_NONE) new_permission else out.permission;
        const new_attr = out.attribute | lock_attr;
        if (new_perm != out.permission) {
            const operated = self.operate_change_permissions(address, num_pages, new_perm);
            if (operated != results.SUCCESS) {
                return operated;
            }
        }
        self.manager.update(address, num_pages, out.state, new_perm, new_attr, kb.MERGE_LOCKED, kb.MERGE_NONE);
        return results.SUCCESS;
    }

    pub fn unlock_memory(self: *PageTable, address: u64, size: u64, state_mask: u32, state: u32, perm_mask: u8, permission: u8, attr_mask: u8, attribute: u8, new_permission: u8, lock_attr: u8) u32 {
        const num_pages = size / PAGE_SIZE;
        if (!self.contains(address, size)) {
            return results.INVALID_CURRENT_MEMORY;
        }
        var out: CheckOut = .{};
        const checked = self.check_memory_state(&out, address, size, state_mask | kb.FLAG_REFERENCE_COUNTED, state | kb.FLAG_REFERENCE_COUNTED, perm_mask, permission, attr_mask, attribute, DEFAULT_MEMORY_IGNORE_ATTR);
        if (checked != results.SUCCESS) {
            return checked;
        }
        const new_perm = if (new_permission != kb.PERM_NONE) new_permission else out.permission;
        const new_attr = out.attribute & ~lock_attr;
        if (!self.manager.can_allocate(out.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        if (new_perm != out.permission) {
            const operated = self.operate_change_permissions(address, num_pages, new_perm);
            if (operated != results.SUCCESS) {
                return operated;
            }
        }
        self.manager.update(address, num_pages, out.state, new_perm, new_attr, kb.MERGE_NONE, kb.MERGE_LOCKED);
        return results.SUCCESS;
    }

    pub fn lock_for_transfer_memory(self: *PageTable, address: u64, size: u64, svc_permission: u8) u32 {
        return self.lock_memory_and_open(address, size, kb.FLAG_CAN_TRANSFER, kb.FLAG_CAN_TRANSFER, kb.PERM_ALL, kb.PERM_USER_READ_WRITE, kb.ATTR_ALL, kb.ATTR_NONE, kb.convert_permission(svc_permission), kb.ATTR_LOCKED);
    }

    pub fn unlock_for_transfer_memory(self: *PageTable, address: u64, size: u64) u32 {
        return self.unlock_memory(address, size, kb.FLAG_CAN_TRANSFER, kb.FLAG_CAN_TRANSFER, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_LOCKED, kb.PERM_USER_READ_WRITE, kb.ATTR_LOCKED);
    }

    pub fn lock_for_code_memory(self: *PageTable, address: u64, size: u64) u32 {
        return self.lock_memory_and_open(address, size, kb.FLAG_CAN_CODE_MEMORY, kb.FLAG_CAN_CODE_MEMORY, kb.PERM_ALL, kb.PERM_USER_READ_WRITE, kb.ATTR_ALL, kb.ATTR_NONE, kb.PERM_NOT_MAPPED | kb.PERM_KERNEL_READ_WRITE, kb.ATTR_LOCKED);
    }

    pub fn unlock_for_code_memory(self: *PageTable, address: u64, size: u64) u32 {
        return self.unlock_memory(address, size, kb.FLAG_CAN_CODE_MEMORY, kb.FLAG_CAN_CODE_MEMORY, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_LOCKED, kb.PERM_USER_READ_WRITE, kb.ATTR_LOCKED);
    }

    pub fn set_process_memory_permission(self: *PageTable, address: u64, size: u64, svc_permission: u8) u32 {
        const num_pages = size / PAGE_SIZE;
        var out: CheckOut = .{};
        const checked = self.check_memory_state(&out, address, size, kb.FLAG_CODE, kb.FLAG_CODE, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (checked != results.SUCCESS) {
            return checked;
        }
        const new_permission = kb.convert_permission(svc_permission);
        var new_state = out.state;
        const is_write = (new_permission & kb.PERM_USER_WRITE) == kb.PERM_USER_WRITE;
        if (is_write) {
            if (out.state == kb.STATE_CODE) {
                new_state = kb.STATE_CODE_DATA;
            } else if (out.state == kb.STATE_ALIAS_CODE) {
                new_state = kb.STATE_ALIAS_CODE_DATA;
            } else {
                @panic("process memory permission error");
            }
        }
        if (out.permission == new_permission and out.state == new_state) {
            return results.SUCCESS;
        }
        if (!self.manager.can_allocate(out.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const operated = self.operate_change_permissions(address, num_pages, new_permission);
        if (operated != results.SUCCESS) {
            return operated;
        }
        self.manager.update(address, num_pages, new_state, new_permission, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NONE);
        return results.SUCCESS;
    }

    pub fn map_code_memory(self: *PageTable, dst_address: u64, src_address: u64, size: u64) u32 {
        if (!self.contains(dst_address, size)) {
            return results.INVALID_MEMORY_REGION;
        }
        var src: CheckOut = .{};
        const src_checked = self.check_memory_state(&src, src_address, size, kb.STATE_ALL, kb.STATE_NORMAL, kb.PERM_ALL, kb.PERM_USER_READ_WRITE, kb.ATTR_ALL, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (src_checked != results.SUCCESS) {
            return src_checked;
        }
        var dst: CheckOut = .{};
        const dst_checked = self.check_memory_state(&dst, dst_address, size, kb.STATE_ALL, kb.STATE_FREE, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_NONE, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (dst_checked != results.SUCCESS) {
            return dst_checked;
        }
        if (!self.manager.can_allocate(src.blocks_needed + dst.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const num_pages = size / PAGE_SIZE;
        const new_permission: u8 = kb.PERM_KERNEL_READ | kb.PERM_NOT_MAPPED;
        const protected = self.operate_change_permissions(src_address, num_pages, new_permission);
        if (protected != results.SUCCESS) {
            return protected;
        }
        const mapped = self.operate_map_alias(dst_address, src_address, num_pages, new_permission, kb.STATE_ALIAS_CODE);
        if (mapped != results.SUCCESS) {
            _ = self.operate_change_permissions(src_address, num_pages, src.permission);
            return mapped;
        }
        self.manager.update(src_address, num_pages, src.state, new_permission, kb.ATTR_LOCKED, kb.MERGE_LOCKED, kb.MERGE_NONE);
        self.manager.update(dst_address, num_pages, kb.STATE_ALIAS_CODE, new_permission, kb.ATTR_NONE, kb.MERGE_NORMAL, kb.MERGE_NONE);
        return results.SUCCESS;
    }

    pub fn unmap_code_memory(self: *PageTable, dst_address: u64, src_address: u64, size: u64) u32 {
        if (!self.contains(dst_address, size)) {
            return results.INVALID_MEMORY_REGION;
        }
        var src: CheckOut = .{};
        const src_checked = self.check_memory_state(&src, src_address, size, kb.STATE_ALL, kb.STATE_NORMAL, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_LOCKED, DEFAULT_MEMORY_IGNORE_ATTR);
        if (src_checked != results.SUCCESS) {
            return src_checked;
        }
        var dst: CheckOut = .{};
        const dst_checked = self.check_state_contiguous_out(&dst, dst_address, size, kb.FLAG_CAN_CODE_ALIAS, kb.FLAG_CAN_CODE_ALIAS, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL & ~kb.ATTR_PERMISSION_LOCKED, kb.ATTR_NONE);
        if (dst_checked != results.SUCCESS) {
            return dst_checked;
        }
        if (!self.manager.can_allocate(src.blocks_needed + dst.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        const num_pages = size / PAGE_SIZE;
        _ = self.operate_unmap(dst_address, num_pages);
        _ = self.operate_change_permissions(src_address, num_pages, kb.PERM_USER_READ_WRITE);
        self.manager.update(dst_address, num_pages, kb.STATE_FREE, kb.PERM_NONE, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NORMAL);
        self.manager.update(src_address, num_pages, kb.STATE_NORMAL, kb.PERM_USER_READ_WRITE, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_LOCKED);
        return results.SUCCESS;
    }

    fn check_state_contiguous_out(self: *const PageTable, out: *CheckOut, address: u64, size: u64, state_mask: u32, state: u32, perm_mask: u8, permission: u8, attr_mask: u8, attribute: u8) u32 {
        return self.check_memory_state(out, address, size, state_mask, state, perm_mask, permission, attr_mask, attribute, DEFAULT_MEMORY_IGNORE_ATTR);
    }

    pub fn map_process_memory(self: *PageTable, dst_address: u64, src_address: u64, size: u64) u32 {
        const checked = self.check_state(src_address, size, kb.FLAG_CAN_MAP_PROCESS | kb.FLAG_REFERENCE_COUNTED, kb.FLAG_CAN_MAP_PROCESS | kb.FLAG_REFERENCE_COUNTED, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_NONE);
        if (checked != results.SUCCESS) {
            return checked;
        }
        return self.map_page_group(dst_address, src_address, size, kb.STATE_SHARED_CODE, 3);
    }

    pub fn unmap_process_memory(self: *PageTable, dst_address: u64, size: u64, src_address: u64) u32 {
        var dst: CheckOut = .{};
        const dst_checked = self.check_memory_state(&dst, dst_address, size, kb.STATE_ALL, kb.STATE_SHARED_CODE, kb.PERM_USER_READ_WRITE, kb.PERM_USER_READ_WRITE, kb.ATTR_ALL, kb.ATTR_NONE, DEFAULT_MEMORY_IGNORE_ATTR);
        if (dst_checked != results.SUCCESS) {
            return dst_checked;
        }
        const src_checked = self.check_state(src_address, size, kb.FLAG_CAN_MAP_PROCESS, kb.FLAG_CAN_MAP_PROCESS, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_ALL, kb.ATTR_NONE);
        if (src_checked != results.SUCCESS) {
            return src_checked;
        }
        if (!self.manager.can_allocate(dst.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        _ = self.operate_unmap(dst_address, size / PAGE_SIZE);
        self.manager.update(dst_address, size / PAGE_SIZE, kb.STATE_FREE, kb.PERM_NONE, kb.ATTR_NONE, kb.MERGE_NONE, kb.MERGE_NORMAL);
        return results.SUCCESS;
    }

    pub fn lock_for_map_device_address_space(self: *PageTable, out_is_io: *bool, address: u64, size: u64, permission: u8, is_aligned: bool, check_heap: bool) u32 {
        const num_pages = size / PAGE_SIZE;
        if (!self.contains(address, size)) {
            return results.INVALID_CURRENT_MEMORY;
        }
        var test_state: u32 = if (is_aligned) kb.FLAG_CAN_ALIGNED_DEVICE_MAP else kb.FLAG_CAN_DEVICE_MAP;
        if (check_heap) {
            test_state = test_state | kb.FLAG_REFERENCE_COUNTED;
        }
        var out: CheckOut = .{};
        const checked = self.check_memory_state(&out, address, size, test_state, test_state, permission, permission, kb.ATTR_IPC_LOCKED | kb.ATTR_LOCKED, kb.ATTR_NONE, kb.ATTR_DEVICE_SHARED);
        if (checked != results.SUCCESS) {
            return checked;
        }
        if (!self.manager.can_allocate(out.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        self.manager.update_lock(address, num_pages, .share_to_device, kb.PERM_NONE);
        out_is_io.* = (out.state & kb.STATE_MASK) == kb.SVC_IO;
        return results.SUCCESS;
    }

    pub fn lock_for_unmap_device_address_space(self: *PageTable, address: u64, size: u64, check_heap: bool) u32 {
        const num_pages = size / PAGE_SIZE;
        if (!self.contains(address, size)) {
            return results.INVALID_CURRENT_MEMORY;
        }
        var test_state: u32 = kb.FLAG_CAN_DEVICE_MAP;
        if (check_heap) {
            test_state = test_state | kb.FLAG_REFERENCE_COUNTED;
        }
        var out: CheckOut = .{};
        const checked = self.check_memory_state(&out, address, size, test_state, test_state, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_DEVICE_SHARED | kb.ATTR_LOCKED, kb.ATTR_DEVICE_SHARED, DEFAULT_MEMORY_IGNORE_ATTR & ~kb.ATTR_DEVICE_SHARED);
        if (checked != results.SUCCESS) {
            return checked;
        }
        if (!self.manager.can_allocate(out.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        self.manager.update_lock(address, num_pages, .unshare_to_device_right, kb.PERM_NONE);
        return results.SUCCESS;
    }

    pub fn unlock_for_device_address_space(self: *PageTable, address: u64, size: u64) u32 {
        const num_pages = size / PAGE_SIZE;
        if (!self.contains(address, size)) {
            return results.INVALID_CURRENT_MEMORY;
        }
        var out: CheckOut = .{};
        const checked = self.check_memory_state(&out, address, size, kb.FLAG_CAN_DEVICE_MAP, kb.FLAG_CAN_DEVICE_MAP, kb.PERM_NONE, kb.PERM_NONE, kb.ATTR_DEVICE_SHARED | kb.ATTR_LOCKED, kb.ATTR_DEVICE_SHARED, DEFAULT_MEMORY_IGNORE_ATTR & ~kb.ATTR_DEVICE_SHARED);
        if (checked != results.SUCCESS) {
            return checked;
        }
        if (!self.manager.can_allocate(out.blocks_needed)) {
            return results.OUT_OF_RESOURCE;
        }
        self.manager.update_lock(address, num_pages, .unshare_to_device, kb.PERM_NONE);
        return results.SUCCESS;
    }
};
