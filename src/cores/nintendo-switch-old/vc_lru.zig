const list = @import("vc_list.zig");

pub const NONE: usize = 0xFFFFFFFFFFFFFFFF;

const Item = struct {
    obj: u32 = 0,
    tick: u64 = 0,
    next: usize = NONE,
    prev: usize = NONE,
};

pub const LeastRecentlyUsedCache = struct {
    item_pool: list.List(Item) = .{},
    free_items: list.List(usize) = .{},
    first_item: usize = NONE,
    last_item: usize = NONE,

    pub fn insert(self: *LeastRecentlyUsedCache, obj: u32, tick: u64) usize {
        const new_id = self.build();
        self.item_pool.items[new_id].obj = obj;
        self.item_pool.items[new_id].tick = tick;
        self.attach(new_id);
        return new_id;
    }

    pub fn touch(self: *LeastRecentlyUsedCache, id: usize, tick: u64) void {
        if (self.item_pool.items[id].tick >= tick) {
            return;
        }
        self.item_pool.items[id].tick = tick;
        if (id == self.last_item) {
            return;
        }
        self.detach(id);
        self.attach(id);
    }

    pub fn free(self: *LeastRecentlyUsedCache, id: usize) void {
        self.detach(id);
        self.item_pool.items[id].prev = NONE;
        self.item_pool.items[id].next = NONE;
        self.free_items.push(id);
    }

    pub fn first(self: *const LeastRecentlyUsedCache) usize {
        return self.first_item;
    }

    pub fn next(self: *const LeastRecentlyUsedCache, id: usize) usize {
        return self.item_pool.items[id].next;
    }

    pub fn item_tick(self: *const LeastRecentlyUsedCache, id: usize) u64 {
        return self.item_pool.items[id].tick;
    }

    pub fn item_obj(self: *const LeastRecentlyUsedCache, id: usize) u32 {
        return self.item_pool.items[id].obj;
    }

    fn build(self: *LeastRecentlyUsedCache) usize {
        if (self.free_items.len == 0) {
            const item_id = self.item_pool.len;
            self.item_pool.push(.{});
            return item_id;
        }
        const item_id = self.free_items.items[0];
        self.free_items.remove_at(0);
        self.item_pool.items[item_id].next = NONE;
        self.item_pool.items[item_id].prev = NONE;
        return item_id;
    }

    fn attach(self: *LeastRecentlyUsedCache, id: usize) void {
        if (self.first_item == NONE) {
            self.first_item = id;
        }
        if (self.last_item == NONE) {
            self.last_item = id;
        } else {
            self.item_pool.items[id].prev = self.last_item;
            self.item_pool.items[self.last_item].next = id;
            self.item_pool.items[id].next = NONE;
            self.last_item = id;
        }
    }

    fn detach(self: *LeastRecentlyUsedCache, id: usize) void {
        const prev = self.item_pool.items[id].prev;
        const following = self.item_pool.items[id].next;
        if (prev != NONE) {
            self.item_pool.items[prev].next = following;
        }
        if (following != NONE) {
            self.item_pool.items[following].prev = prev;
        }
        if (id == self.first_item) {
            self.first_item = following;
            if (self.first_item != NONE) {
                self.item_pool.items[self.first_item].prev = NONE;
            }
        }
        if (id == self.last_item) {
            self.last_item = prev;
            if (self.last_item != NONE) {
                self.item_pool.items[self.last_item].next = NONE;
            }
        }
    }
};
