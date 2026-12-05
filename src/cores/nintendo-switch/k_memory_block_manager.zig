const kb = @import("k_memory_block.zig");

pub const PAGE_SIZE: u64 = 0x1000;
pub const MAX_BLOCKS: usize = 1 << 14;

pub const Block = struct {
    device_disable_merge_left_count: u16 = 0,
    device_disable_merge_right_count: u16 = 0,
    address: u64 = 0,
    num_pages: u64 = 0,
    state: u32 = kb.STATE_NONE,
    ipc_lock_count: u16 = 0,
    device_use_count: u16 = 0,
    ipc_disable_merge_count: u16 = 0,
    permission: u8 = kb.PERM_NONE,
    original_permission: u8 = kb.PERM_NONE,
    attribute: u8 = kb.ATTR_NONE,
    disable_merge_attribute: u8 = kb.MERGE_NONE,

    pub fn size(self: *const Block) u64 {
        return self.num_pages * PAGE_SIZE;
    }

    pub fn end_address(self: *const Block) u64 {
        return self.address + self.size();
    }

    pub fn last_address(self: *const Block) u64 {
        return self.end_address() - 1;
    }

    pub fn has_properties(self: *const Block, state: u32, permission: u8, attribute: u8) bool {
        const ignore: u8 = kb.ATTR_IPC_LOCKED | kb.ATTR_DEVICE_SHARED;
        return self.state == state and self.permission == permission and (self.attribute | ignore) == (attribute | ignore);
    }

    pub fn has_same_properties(self: *const Block, other: *const Block) bool {
        return self.state == other.state and self.permission == other.permission and
            self.original_permission == other.original_permission and self.attribute == other.attribute and
            self.ipc_lock_count == other.ipc_lock_count and self.device_use_count == other.device_use_count;
    }

    pub fn can_merge_with(self: *const Block, other: *const Block) bool {
        return self.has_same_properties(other) and (self.disable_merge_attribute & kb.MERGE_ALL_RIGHT) == kb.MERGE_NONE and
            (other.disable_merge_attribute & kb.MERGE_ALL_LEFT) == kb.MERGE_NONE;
    }

    pub fn contains(self: *const Block, address: u64) bool {
        return self.address <= address and address <= self.end_address();
    }

    pub fn add(self: *Block, added: *const Block) void {
        self.num_pages = self.num_pages + added.num_pages;
        self.disable_merge_attribute = self.disable_merge_attribute | added.disable_merge_attribute;
        self.device_disable_merge_right_count = added.device_disable_merge_right_count;
    }

    pub fn update(self: *Block, state: u32, permission: u8, attribute: u8, set_disable_merge_attr: bool, set_mask: u8, clear_mask: u8) void {
        self.state = state;
        self.permission = permission;
        self.attribute = attribute | (self.attribute & (kb.ATTR_IPC_LOCKED | kb.ATTR_DEVICE_SHARED));
        if (set_disable_merge_attr and set_mask != 0) {
            self.disable_merge_attribute = self.disable_merge_attribute | set_mask;
        }
        if (clear_mask != 0) {
            self.disable_merge_attribute = self.disable_merge_attribute & ~clear_mask;
        }
    }

    pub fn update_attribute(self: *Block, mask: u8, attribute: u8) void {
        self.attribute = (self.attribute & ~mask) | attribute;
    }

    pub fn split(self: *Block, front: *Block, address: u64) void {
        front.address = self.address;
        front.num_pages = (address - self.address) / PAGE_SIZE;
        front.state = self.state;
        front.ipc_lock_count = self.ipc_lock_count;
        front.device_use_count = self.device_use_count;
        front.permission = self.permission;
        front.original_permission = self.original_permission;
        front.attribute = self.attribute;
        front.disable_merge_attribute = self.disable_merge_attribute & kb.MERGE_ALL_LEFT;
        front.ipc_disable_merge_count = self.ipc_disable_merge_count;
        front.device_disable_merge_left_count = self.device_disable_merge_left_count;
        front.device_disable_merge_right_count = 0;
        self.address = address;
        self.num_pages = self.num_pages - front.num_pages;
        self.ipc_disable_merge_count = 0;
        self.device_disable_merge_left_count = 0;
        self.disable_merge_attribute = self.disable_merge_attribute & kb.MERGE_ALL_RIGHT;
    }

    fn device_share_left(self: *Block, left: bool) void {
        if (left) {
            self.disable_merge_attribute = self.disable_merge_attribute | kb.MERGE_DEVICE_LEFT;
            self.device_disable_merge_left_count = self.device_disable_merge_left_count + 1;
        }
    }

    fn device_share_right(self: *Block, right: bool) void {
        if (right) {
            self.disable_merge_attribute = self.disable_merge_attribute | kb.MERGE_DEVICE_RIGHT;
            self.device_disable_merge_right_count = self.device_disable_merge_right_count + 1;
        }
    }

    pub fn share_to_device(self: *Block, permission: u8, left: bool, right: bool) void {
        _ = permission;
        self.device_use_count = self.device_use_count + 1;
        self.attribute = self.attribute | kb.ATTR_DEVICE_SHARED;
        self.device_share_left(left);
        self.device_share_right(right);
    }

    fn device_unshare_left(self: *Block, left: bool) void {
        if (left) {
            if (self.device_disable_merge_left_count == 0) {
                return;
            }
            self.device_disable_merge_left_count = self.device_disable_merge_left_count - 1;
        }
        self.device_disable_merge_left_count = @min(self.device_disable_merge_left_count, self.device_use_count);
        if (self.device_disable_merge_left_count == 0) {
            self.disable_merge_attribute = self.disable_merge_attribute & ~kb.MERGE_DEVICE_LEFT;
        }
    }

    fn device_unshare_right(self: *Block, right: bool) void {
        if (right) {
            const old = self.device_disable_merge_right_count;
            self.device_disable_merge_right_count = old - 1;
            if (old == 1) {
                self.disable_merge_attribute = self.disable_merge_attribute & ~kb.MERGE_DEVICE_RIGHT;
            }
        }
    }

    pub fn unshare_to_device(self: *Block, permission: u8, left: bool, right: bool) void {
        _ = permission;
        const old = self.device_use_count;
        self.device_use_count = old - 1;
        if (old == 1) {
            self.attribute = self.attribute & ~kb.ATTR_DEVICE_SHARED;
        }
        self.device_unshare_left(left);
        self.device_unshare_right(right);
    }

    pub fn unshare_to_device_right(self: *Block, permission: u8, left: bool, right: bool) void {
        _ = permission;
        _ = left;
        const old = self.device_use_count;
        self.device_use_count = old - 1;
        if (old == 1) {
            self.attribute = self.attribute & ~kb.ATTR_DEVICE_SHARED;
        }
        self.device_unshare_right(right);
    }

    pub fn lock_for_ipc(self: *Block, permission: u8, left: bool, right: bool) void {
        _ = right;
        self.ipc_lock_count = self.ipc_lock_count + 1;
        if (self.ipc_lock_count == 1) {
            self.original_permission = self.permission;
            self.permission = (permission & kb.PERM_IPC_LOCK_CHANGE_MASK) | (self.original_permission & ~kb.PERM_IPC_LOCK_CHANGE_MASK);
        }
        self.attribute = self.attribute | kb.ATTR_IPC_LOCKED;
        if (left) {
            self.disable_merge_attribute = self.disable_merge_attribute | kb.MERGE_IPC_LEFT;
            self.ipc_disable_merge_count = self.ipc_disable_merge_count + 1;
        }
    }

    pub fn unlock_for_ipc(self: *Block, permission: u8, left: bool, right: bool) void {
        _ = permission;
        _ = right;
        const old_lock = self.ipc_lock_count;
        self.ipc_lock_count = old_lock - 1;
        if (old_lock == 1) {
            self.permission = self.original_permission;
            self.original_permission = kb.PERM_NONE;
            self.attribute = self.attribute & ~kb.ATTR_IPC_LOCKED;
        }
        if (left) {
            const old_merge = self.ipc_disable_merge_count;
            self.ipc_disable_merge_count = old_merge - 1;
            if (old_merge == 1) {
                self.disable_merge_attribute = self.disable_merge_attribute & ~kb.MERGE_IPC_LEFT;
            }
        }
    }
};

pub const LockFunction = enum { lock_for_ipc, unlock_for_ipc, share_to_device, unshare_to_device, unshare_to_device_right };

pub const Info = struct {
    address: u64,
    size: u64,
    state: u32,
    device_disable_merge_left_count: u16,
    device_disable_merge_right_count: u16,
    ipc_lock_count: u16,
    device_use_count: u16,
    ipc_disable_merge_count: u16,
    permission: u8,
    attribute: u8,
    original_permission: u8,
    disable_merge_attribute: u8,

    pub fn end_address(self: *const Info) u64 {
        return self.address + self.size;
    }

    pub fn last_address(self: *const Info) u64 {
        return self.end_address() - 1;
    }

    pub fn num_pages(self: *const Info) u64 {
        return self.size / PAGE_SIZE;
    }
};

pub const Manager = struct {
    blocks: [MAX_BLOCKS]Block = undefined,
    count: usize = 0,
    start_address: u64 = 0,
    end_address: u64 = 0,
    overflow: bool = false,

    pub fn initialize(self: *Manager, start: u64, end: u64) void {
        self.start_address = start;
        self.end_address = end;
        self.overflow = false;
        self.blocks[0] = .{ .address = start, .num_pages = (end - start) / PAGE_SIZE, .state = kb.STATE_FREE, .permission = kb.PERM_NONE, .attribute = kb.ATTR_NONE };
        self.count = 1;
    }

    pub fn can_allocate(self: *const Manager, extra: usize) bool {
        return self.count + extra + 2 <= MAX_BLOCKS;
    }

    pub fn find_index(self: *const Manager, address: u64) usize {
        var low: usize = 0;
        var high: usize = self.count;
        for (0..32) |_| {
            if (low >= high) {
                break;
            }
            const middle = (low + high) / 2;
            if (self.blocks[middle].last_address() < address) {
                low = middle + 1;
            } else {
                high = middle;
            }
        }
        return low;
    }

    pub fn find_block(self: *const Manager, address: u64) ?*const Block {
        const index = self.find_index(address);
        if (index < self.count and self.blocks[index].address <= address) {
            return &self.blocks[index];
        }
        return null;
    }

    pub fn memory_info(block: *const Block) Info {
        return .{
            .address = block.address,
            .size = block.size(),
            .state = block.state,
            .device_disable_merge_left_count = block.device_disable_merge_left_count,
            .device_disable_merge_right_count = block.device_disable_merge_right_count,
            .ipc_lock_count = block.ipc_lock_count,
            .device_use_count = block.device_use_count,
            .ipc_disable_merge_count = block.ipc_disable_merge_count,
            .permission = block.permission,
            .attribute = block.attribute,
            .original_permission = block.original_permission,
            .disable_merge_attribute = block.disable_merge_attribute,
        };
    }

    fn insert_at(self: *Manager, index: usize, block: Block) void {
        if (self.count == MAX_BLOCKS) {
            self.overflow = true;
            return;
        }
        var i = self.count;
        for (0..MAX_BLOCKS) |_| {
            if (i <= index) {
                break;
            }
            self.blocks[i] = self.blocks[i - 1];
            i = i - 1;
        }
        self.blocks[index] = block;
        self.count = self.count + 1;
    }

    fn erase_at(self: *Manager, index: usize) void {
        var i = index;
        for (0..MAX_BLOCKS) |_| {
            if (i + 1 >= self.count) {
                break;
            }
            self.blocks[i] = self.blocks[i + 1];
            i = i + 1;
        }
        self.count = self.count - 1;
    }

    fn split_front(self: *Manager, index: usize, address: u64) usize {
        var front: Block = .{};
        self.blocks[index].split(&front, address);
        self.insert_at(index, front);
        return index + 1;
    }

    pub fn find_free_area(self: *const Manager, region_start: u64, region_num_pages: u64, num_pages: u64, alignment: u64, offset: u64, guard_pages: u64) u64 {
        if (num_pages == 0) {
            return 0;
        }
        const region_end = region_start + region_num_pages * PAGE_SIZE;
        const region_last = region_end - 1;
        var index = self.find_index(region_start);
        for (0..MAX_BLOCKS) |_| {
            if (index >= self.count) {
                break;
            }
            const info = memory_info(&self.blocks[index]);
            index = index + 1;
            if (region_last < info.address) {
                break;
            }
            if (info.state != kb.STATE_FREE) {
                continue;
            }
            var area = if (info.address <= region_start) region_start else info.address;
            area = area + guard_pages * PAGE_SIZE;
            const offset_area = (area / alignment) * alignment + offset;
            area = if (area <= offset_area) offset_area else offset_area + alignment;
            const area_end = area + num_pages * PAGE_SIZE + guard_pages * PAGE_SIZE;
            const area_last = area_end - 1;
            if (info.address <= area and area < area_last and area_last <= region_last and area_last <= info.last_address()) {
                return area;
            }
        }
        return 0;
    }

    fn coalesce_for_update(self: *Manager, address: u64, num_pages: u64) void {
        var it = self.find_index(address);
        if (address != self.start_address and it > 0) {
            it = it - 1;
        }
        for (0..MAX_BLOCKS) |_| {
            const prev = it;
            it = it + 1;
            if (it >= self.count) {
                break;
            }
            if (self.blocks[prev].can_merge_with(&self.blocks[it])) {
                const removed = self.blocks[it];
                self.erase_at(it);
                self.blocks[prev].add(&removed);
                it = prev;
            }
            if (address + num_pages * PAGE_SIZE < self.blocks[it].end_address()) {
                break;
            }
        }
    }

    pub fn update(self: *Manager, address: u64, num_pages: u64, state: u32, permission: u8, attribute: u8, set_disable_attr: u8, clear_disable_attr: u8) void {
        var cur_address = address;
        var remaining_pages = num_pages;
        var it = self.find_index(address);
        for (0..MAX_BLOCKS) |_| {
            if (remaining_pages == 0 or self.overflow or it >= self.count) {
                break;
            }
            const remaining_size = remaining_pages * PAGE_SIZE;
            var cur_info = memory_info(&self.blocks[it]);
            if (self.blocks[it].has_properties(state, permission, attribute)) {
                if (cur_address + remaining_size < cur_info.end_address()) {
                    remaining_pages = 0;
                    cur_address = cur_address + remaining_size;
                } else {
                    remaining_pages = (cur_address + remaining_size - cur_info.end_address()) / PAGE_SIZE;
                    cur_address = cur_info.end_address();
                }
            } else {
                if (cur_info.address != cur_address) {
                    it = self.split_front(it, cur_address);
                    cur_info = memory_info(&self.blocks[it]);
                    cur_address = cur_info.address;
                }
                if (cur_info.size > remaining_size) {
                    _ = self.split_front(it, cur_address + remaining_size);
                    cur_info = memory_info(&self.blocks[it]);
                }
                self.blocks[it].update(state, permission, attribute, self.blocks[it].address == address, set_disable_attr, clear_disable_attr);
                cur_address = cur_address + cur_info.size;
                remaining_pages = remaining_pages - cur_info.num_pages();
            }
            it = it + 1;
        }
        self.coalesce_for_update(address, num_pages);
    }

    pub fn update_if_match(self: *Manager, address: u64, num_pages: u64, test_state: u32, test_permission: u8, test_attribute: u8, state: u32, permission: u8, attribute: u8, set_disable_attr: u8, clear_disable_attr: u8) void {
        var cur_address = address;
        var remaining_pages = num_pages;
        var it = self.find_index(address);
        for (0..MAX_BLOCKS) |_| {
            if (remaining_pages == 0 or self.overflow or it >= self.count) {
                break;
            }
            const remaining_size = remaining_pages * PAGE_SIZE;
            var cur_info = memory_info(&self.blocks[it]);
            if (self.blocks[it].has_properties(test_state, test_permission, test_attribute) and !self.blocks[it].has_properties(state, permission, attribute)) {
                if (cur_info.address != cur_address) {
                    it = self.split_front(it, cur_address);
                    cur_info = memory_info(&self.blocks[it]);
                    cur_address = cur_info.address;
                }
                if (cur_info.size > remaining_size) {
                    _ = self.split_front(it, cur_address + remaining_size);
                    cur_info = memory_info(&self.blocks[it]);
                }
                self.blocks[it].update(state, permission, attribute, false, set_disable_attr, clear_disable_attr);
                cur_address = cur_address + cur_info.size;
                remaining_pages = remaining_pages - cur_info.num_pages();
            } else {
                if (cur_address + remaining_size < cur_info.end_address()) {
                    remaining_pages = 0;
                    cur_address = cur_address + remaining_size;
                } else {
                    remaining_pages = (cur_address + remaining_size - cur_info.end_address()) / PAGE_SIZE;
                    cur_address = cur_info.end_address();
                }
            }
            it = it + 1;
        }
        self.coalesce_for_update(address, num_pages);
    }

    pub fn update_lock(self: *Manager, address: u64, num_pages: u64, function: LockFunction, permission: u8) void {
        var cur_address = address;
        var remaining_pages = num_pages;
        var it = self.find_index(address);
        const end = address + num_pages * PAGE_SIZE;
        for (0..MAX_BLOCKS) |_| {
            if (remaining_pages == 0 or self.overflow or it >= self.count) {
                break;
            }
            const remaining_size = remaining_pages * PAGE_SIZE;
            var cur_info = memory_info(&self.blocks[it]);
            if (cur_info.address != cur_address) {
                it = self.split_front(it, cur_address);
                cur_info = memory_info(&self.blocks[it]);
                cur_address = cur_info.address;
            }
            if (cur_info.size > remaining_size) {
                _ = self.split_front(it, cur_address + remaining_size);
                cur_info = memory_info(&self.blocks[it]);
            }
            const left = cur_info.address == address;
            const right = cur_info.end_address() == end;
            switch (function) {
                .lock_for_ipc => self.blocks[it].lock_for_ipc(permission, left, right),
                .unlock_for_ipc => self.blocks[it].unlock_for_ipc(permission, left, right),
                .share_to_device => self.blocks[it].share_to_device(permission, left, right),
                .unshare_to_device => self.blocks[it].unshare_to_device(permission, left, right),
                .unshare_to_device_right => self.blocks[it].unshare_to_device_right(permission, left, right),
            }
            cur_address = cur_address + cur_info.size;
            remaining_pages = remaining_pages - cur_info.num_pages();
            it = it + 1;
        }
        self.coalesce_for_update(address, num_pages);
    }

    pub fn update_attribute(self: *Manager, address: u64, num_pages: u64, mask: u8, attribute: u8) void {
        var cur_address = address;
        var remaining_pages = num_pages;
        var it = self.find_index(address);
        for (0..MAX_BLOCKS) |_| {
            if (remaining_pages == 0 or self.overflow or it >= self.count) {
                break;
            }
            const remaining_size = remaining_pages * PAGE_SIZE;
            var cur_info = memory_info(&self.blocks[it]);
            if ((self.blocks[it].attribute & mask) != attribute) {
                if (cur_info.address != cur_address) {
                    it = self.split_front(it, cur_address);
                    cur_info = memory_info(&self.blocks[it]);
                    cur_address = cur_info.address;
                }
                if (cur_info.size > remaining_size) {
                    _ = self.split_front(it, cur_address + remaining_size);
                    cur_info = memory_info(&self.blocks[it]);
                }
                self.blocks[it].update_attribute(mask, attribute);
                cur_address = cur_address + cur_info.size;
                remaining_pages = remaining_pages - cur_info.num_pages();
            } else {
                if (cur_address + remaining_size < cur_info.end_address()) {
                    remaining_pages = 0;
                    cur_address = cur_address + remaining_size;
                } else {
                    remaining_pages = (cur_address + remaining_size - cur_info.end_address()) / PAGE_SIZE;
                    cur_address = cur_info.end_address();
                }
            }
            it = it + 1;
        }
        self.coalesce_for_update(address, num_pages);
    }

    pub fn check_state(self: *const Manager) bool {
        for (1..self.count) |i| {
            const prev = &self.blocks[i - 1];
            const cur = &self.blocks[i];
            if (prev.can_merge_with(cur) or prev.end_address() != cur.address) {
                return false;
            }
            if ((cur.attribute & kb.ATTR_IPC_LOCKED) != 0 and cur.ipc_lock_count == 0) {
                return false;
            }
            if ((cur.attribute & kb.ATTR_DEVICE_SHARED) != 0 and cur.device_use_count == 0) {
                return false;
            }
        }
        return true;
    }
};
