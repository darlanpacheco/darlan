const results = @import("svc_results.zig");

pub const MAX_TABLE_SIZE: usize = 1024;
pub const MIN_LINEAR_ID: u16 = 1;
pub const MAX_LINEAR_ID: u16 = 0x7FFF;
pub const PSEUDO_CURRENT_THREAD: u32 = 0xFFFF8000;
pub const PSEUDO_CURRENT_PROCESS: u32 = 0xFFFF8001;

pub const Object = struct {
    kind: u8 = 0,
    index: u32 = 0,
    valid: bool = false,
};

pub const EntryInfo = struct {
    linear_id: u16 = 0,
    next_free_index: i16 = -1,
};

pub fn is_pseudo_handle(handle: u32) bool {
    return handle == PSEUDO_CURRENT_THREAD or handle == PSEUDO_CURRENT_PROCESS;
}

fn encode_handle(index: u16, linear_id: u16) u32 {
    return (@as(u32, linear_id) << 15) | index;
}

pub const HandleTable = struct {
    entry_infos: [MAX_TABLE_SIZE]EntryInfo = @splat(.{}),
    objects: [MAX_TABLE_SIZE]Object = @splat(.{}),
    free_head_index: i32 = -1,
    table_size: u16 = 0,
    max_count: u16 = 0,
    next_linear_id: u16 = MIN_LINEAR_ID,
    count: u16 = 0,

    pub fn initialize(self: *HandleTable, size: i32) u32 {
        if (size > MAX_TABLE_SIZE) {
            return results.OUT_OF_MEMORY;
        }
        self.max_count = 0;
        self.table_size = if (size <= 0) @intCast(MAX_TABLE_SIZE) else @intCast(size);
        self.next_linear_id = MIN_LINEAR_ID;
        self.count = 0;
        self.free_head_index = -1;
        for (0..self.table_size) |i| {
            self.objects[i] = .{};
            self.entry_infos[i].next_free_index = @intCast(@as(i32, @intCast(i)) - 1);
            self.free_head_index = @intCast(i);
        }
        return results.SUCCESS;
    }

    fn allocate_entry(self: *HandleTable) i32 {
        const index = self.free_head_index;
        self.free_head_index = self.entry_infos[@intCast(index)].next_free_index;
        self.count = self.count + 1;
        self.max_count = @max(self.max_count, self.count);
        return index;
    }

    fn free_entry(self: *HandleTable, index: i32) void {
        self.objects[@intCast(index)] = .{};
        self.entry_infos[@intCast(index)].next_free_index = @intCast(self.free_head_index);
        self.free_head_index = index;
        self.count = self.count - 1;
    }

    fn allocate_linear_id(self: *HandleTable) u16 {
        const id = self.next_linear_id;
        self.next_linear_id = self.next_linear_id + 1;
        if (self.next_linear_id > MAX_LINEAR_ID) {
            self.next_linear_id = MIN_LINEAR_ID;
        }
        return id;
    }

    pub fn is_valid_handle(self: *const HandleTable, handle: u32) bool {
        const index = handle & 0x7FFF;
        const linear_id: u16 = @intCast((handle >> 15) & 0x7FFF);
        if (handle == 0) {
            return false;
        }
        if (linear_id == 0) {
            return false;
        }
        if (index >= self.table_size) {
            return false;
        }
        if (self.entry_infos[index].linear_id != linear_id) {
            return false;
        }
        return self.objects[index].valid;
    }

    pub fn remove(self: *HandleTable, handle: u32) bool {
        if (is_pseudo_handle(handle)) {
            return false;
        }
        if ((handle >> 30) != 0) {
            return false;
        }
        if (!self.is_valid_handle(handle)) {
            return false;
        }
        self.free_entry(@intCast(handle & 0x7FFF));
        return true;
    }

    pub fn add(self: *HandleTable, out_handle: *u32, object: Object) u32 {
        if (self.count >= self.table_size) {
            return results.OUT_OF_HANDLES;
        }
        const linear_id = self.allocate_linear_id();
        const index = self.allocate_entry();
        self.entry_infos[@intCast(index)].linear_id = linear_id;
        self.objects[@intCast(index)] = object;
        self.objects[@intCast(index)].valid = true;
        out_handle.* = encode_handle(@intCast(index), linear_id);
        return results.SUCCESS;
    }

    pub fn get_object_without_pseudo_handle(self: *const HandleTable, handle: u32) ?*const Object {
        if (self.is_valid_handle(handle)) {
            return &self.objects[handle & 0x7FFF];
        }
        return null;
    }

    pub fn reserve(self: *HandleTable, out_handle: *u32) u32 {
        if (self.count >= self.table_size) {
            return results.OUT_OF_HANDLES;
        }
        const index = self.allocate_entry();
        const linear_id = self.allocate_linear_id();
        out_handle.* = encode_handle(@intCast(index), linear_id);
        return results.SUCCESS;
    }

    pub fn unreserve(self: *HandleTable, handle: u32) void {
        const index = handle & 0x7FFF;
        if (index < self.table_size) {
            self.free_entry(@intCast(index));
        }
    }

    pub fn register(self: *HandleTable, handle: u32, object: Object) void {
        const index = handle & 0x7FFF;
        const linear_id: u16 = @intCast((handle >> 15) & 0x7FFF);
        if (index < self.table_size) {
            self.entry_infos[index].linear_id = linear_id;
            self.objects[index] = object;
            self.objects[index].valid = true;
        }
    }
};
