pub const NUM_CORES: usize = 4;
pub const LOWEST_PRIORITY: i32 = 63;
pub const HIGHEST_PRIORITY: i32 = 0;
pub const NUM_PRIORITY: usize = 64;
pub const MAX_THREADS: usize = 64;
pub const NONE: u32 = 0xFFFFFFFF;

pub const Entry = struct {
    prev: u32 = NONE,
    next: u32 = NONE,
};

pub const Member = struct {
    priority: i32 = 0,
    active_core: i32 = -1,
    affinity_mask: u64 = 0,
    dummy: bool = false,
};

pub fn is_valid_core(core: i32) bool {
    return 0 <= core and core < NUM_CORES;
}

pub fn is_valid_priority(priority: i32) bool {
    return HIGHEST_PRIORITY <= priority and priority <= LOWEST_PRIORITY + 1;
}

pub const Impl = struct {
    roots: [NUM_PRIORITY][NUM_CORES]Entry = @splat(@splat(.{})),
    entries: [MAX_THREADS][NUM_CORES]Entry = @splat(@splat(.{})),
    available: [NUM_CORES]u64 = @splat(0),

    fn entry_of(self: *Impl, priority: usize, core: usize, member: u32) *Entry {
        if (member == NONE) {
            return &self.roots[priority][core];
        }
        return &self.entries[member][core];
    }

    fn per_core_push_back(self: *Impl, priority: usize, core: usize, member: u32) bool {
        const tail = self.roots[priority][core].prev;
        const tail_entry = self.entry_of(priority, core, tail);
        self.entries[member][core].prev = tail;
        self.entries[member][core].next = NONE;
        tail_entry.next = member;
        self.roots[priority][core].prev = member;
        return tail == NONE;
    }

    fn per_core_push_front(self: *Impl, priority: usize, core: usize, member: u32) bool {
        const head = self.roots[priority][core].next;
        const head_entry = self.entry_of(priority, core, head);
        self.entries[member][core].prev = NONE;
        self.entries[member][core].next = head;
        head_entry.prev = member;
        self.roots[priority][core].next = member;
        return head == NONE;
    }

    fn per_core_remove(self: *Impl, priority: usize, core: usize, member: u32) bool {
        const prev = self.entries[member][core].prev;
        const next = self.entries[member][core].next;
        const prev_entry = self.entry_of(priority, core, prev);
        const next_entry = self.entry_of(priority, core, next);
        prev_entry.next = next;
        next_entry.prev = prev;
        return self.roots[priority][core].next == NONE;
    }

    pub fn push_back(self: *Impl, priority: i32, core: i32, member: u32) void {
        if (priority > LOWEST_PRIORITY) {
            return;
        }
        const p: usize = @intCast(priority);
        const c: usize = @intCast(core);
        if (self.per_core_push_back(p, c, member)) {
            self.available[c] = self.available[c] | (@as(u64, 1) << @intCast(p));
        }
    }

    pub fn push_front(self: *Impl, priority: i32, core: i32, member: u32) void {
        if (priority > LOWEST_PRIORITY) {
            return;
        }
        const p: usize = @intCast(priority);
        const c: usize = @intCast(core);
        if (self.per_core_push_front(p, c, member)) {
            self.available[c] = self.available[c] | (@as(u64, 1) << @intCast(p));
        }
    }

    pub fn remove(self: *Impl, priority: i32, core: i32, member: u32) void {
        if (priority > LOWEST_PRIORITY) {
            return;
        }
        const p: usize = @intCast(priority);
        const c: usize = @intCast(core);
        if (self.per_core_remove(p, c, member)) {
            self.available[c] = self.available[c] & ~(@as(u64, 1) << @intCast(p));
        }
    }

    pub fn get_front(self: *const Impl, core: i32) u32 {
        const c: usize = @intCast(core);
        if (self.available[c] == 0) {
            return NONE;
        }
        const priority: usize = @ctz(self.available[c]);
        return self.roots[priority][c].next;
    }

    pub fn get_front_priority(self: *const Impl, priority: i32, core: i32) u32 {
        if (priority <= LOWEST_PRIORITY) {
            const p: usize = @intCast(priority);
            const c: usize = @intCast(core);
            return self.roots[p][c].next;
        }
        return NONE;
    }

    pub fn get_next(self: *const Impl, members: *const [MAX_THREADS]Member, core: i32, member: u32) u32 {
        const c: usize = @intCast(core);
        var next = self.entries[member][c].next;
        if (next == NONE) {
            const current: u6 = @intCast(members[member].priority);
            var above: u64 = 0;
            if (current < 63) {
                above = self.available[c] & ~((@as(u64, 2) << current) - 1);
            }
            if (above != 0) {
                const priority: usize = @ctz(above);
                next = self.roots[priority][c].next;
            }
        }
        return next;
    }

    pub fn move_to_front(self: *Impl, priority: i32, core: i32, member: u32) void {
        if (priority <= LOWEST_PRIORITY) {
            const p: usize = @intCast(priority);
            const c: usize = @intCast(core);
            _ = self.per_core_remove(p, c, member);
            _ = self.per_core_push_front(p, c, member);
        }
    }

    pub fn move_to_back(self: *Impl, priority: i32, core: i32, member: u32) u32 {
        if (priority <= LOWEST_PRIORITY) {
            const p: usize = @intCast(priority);
            const c: usize = @intCast(core);
            _ = self.per_core_remove(p, c, member);
            _ = self.per_core_push_back(p, c, member);
            return self.roots[p][c].next;
        }
        return NONE;
    }
};

pub const Queue = struct {
    members: [MAX_THREADS]Member = @splat(.{}),
    scheduled: Impl = .{},
    suggested: Impl = .{},

    fn push_back_priority(self: *Queue, priority: i32, member: u32) void {
        var affinity = self.members[member].affinity_mask;
        const core = self.members[member].active_core;
        if (core >= 0) {
            self.scheduled.push_back(priority, core, member);
            affinity = affinity & ~(@as(u64, 1) << @intCast(core));
        }
        for (0..64) |_| {
            if (affinity == 0) {
                break;
            }
            const next_core: i32 = @intCast(@ctz(affinity));
            affinity = affinity & ~(@as(u64, 1) << @intCast(next_core));
            self.suggested.push_back(priority, next_core, member);
        }
    }

    fn push_front_priority(self: *Queue, priority: i32, member: u32) void {
        var affinity = self.members[member].affinity_mask;
        const core = self.members[member].active_core;
        if (core >= 0) {
            self.scheduled.push_front(priority, core, member);
            affinity = affinity & ~(@as(u64, 1) << @intCast(core));
        }
        for (0..64) |_| {
            if (affinity == 0) {
                break;
            }
            const next_core: i32 = @intCast(@ctz(affinity));
            affinity = affinity & ~(@as(u64, 1) << @intCast(next_core));
            self.suggested.push_back(priority, next_core, member);
        }
    }

    fn remove_priority(self: *Queue, priority: i32, member: u32) void {
        var affinity = self.members[member].affinity_mask;
        const core = self.members[member].active_core;
        if (core >= 0) {
            self.scheduled.remove(priority, core, member);
            affinity = affinity & ~(@as(u64, 1) << @intCast(core));
        }
        for (0..64) |_| {
            if (affinity == 0) {
                break;
            }
            const next_core: i32 = @intCast(@ctz(affinity));
            affinity = affinity & ~(@as(u64, 1) << @intCast(next_core));
            self.suggested.remove(priority, next_core, member);
        }
    }

    pub fn get_scheduled_front(self: *const Queue, core: i32) u32 {
        return self.scheduled.get_front(core);
    }

    pub fn get_scheduled_front_priority(self: *const Queue, core: i32, priority: i32) u32 {
        return self.scheduled.get_front_priority(priority, core);
    }

    pub fn get_suggested_front(self: *const Queue, core: i32) u32 {
        return self.suggested.get_front(core);
    }

    pub fn get_suggested_front_priority(self: *const Queue, core: i32, priority: i32) u32 {
        return self.suggested.get_front_priority(priority, core);
    }

    pub fn get_scheduled_next(self: *const Queue, core: i32, member: u32) u32 {
        return self.scheduled.get_next(&self.members, core, member);
    }

    pub fn get_suggested_next(self: *const Queue, core: i32, member: u32) u32 {
        return self.suggested.get_next(&self.members, core, member);
    }

    pub fn get_same_priority_next(self: *const Queue, core: i32, member: u32) u32 {
        const c: usize = @intCast(core);
        return self.suggested.entries[member][c].next;
    }

    pub fn push_back(self: *Queue, member: u32) void {
        if (self.members[member].dummy) {
            return;
        }
        self.push_back_priority(self.members[member].priority, member);
    }

    pub fn remove(self: *Queue, member: u32) void {
        if (self.members[member].dummy) {
            return;
        }
        self.remove_priority(self.members[member].priority, member);
    }

    pub fn move_to_scheduled_front(self: *Queue, member: u32) void {
        if (self.members[member].dummy) {
            return;
        }
        self.scheduled.move_to_front(self.members[member].priority, self.members[member].active_core, member);
    }

    pub fn move_to_scheduled_back(self: *Queue, member: u32) u32 {
        if (self.members[member].dummy) {
            return NONE;
        }
        return self.scheduled.move_to_back(self.members[member].priority, self.members[member].active_core, member);
    }

    pub fn change_priority(self: *Queue, prev_priority: i32, is_running: bool, member: u32) void {
        if (self.members[member].dummy) {
            return;
        }
        const new_priority = self.members[member].priority;
        self.remove_priority(prev_priority, member);
        if (is_running) {
            self.push_front_priority(new_priority, member);
        } else {
            self.push_back_priority(new_priority, member);
        }
    }

    pub fn change_affinity_mask(self: *Queue, prev_core: i32, prev_affinity: u64, member: u32) void {
        if (self.members[member].dummy) {
            return;
        }
        const priority = self.members[member].priority;
        const new_affinity = self.members[member].affinity_mask;
        const new_core = self.members[member].active_core;
        for (0..NUM_CORES) |index| {
            const core: i32 = @intCast(index);
            if (((prev_affinity >> @intCast(index)) & 1) != 0) {
                if (core == prev_core) {
                    self.scheduled.remove(priority, core, member);
                } else {
                    self.suggested.remove(priority, core, member);
                }
            }
        }
        for (0..NUM_CORES) |index| {
            const core: i32 = @intCast(index);
            if (((new_affinity >> @intCast(index)) & 1) != 0) {
                if (core == new_core) {
                    self.scheduled.push_back(priority, core, member);
                } else {
                    self.suggested.push_back(priority, core, member);
                }
            }
        }
    }

    pub fn change_core(self: *Queue, prev_core: i32, member: u32, to_front: bool) void {
        if (self.members[member].dummy) {
            return;
        }
        const new_core = self.members[member].active_core;
        const priority = self.members[member].priority;
        if (prev_core != new_core) {
            if (prev_core >= 0) {
                self.scheduled.remove(priority, prev_core, member);
            }
            if (new_core >= 0) {
                self.suggested.remove(priority, new_core, member);
                if (to_front) {
                    self.scheduled.push_front(priority, new_core, member);
                } else {
                    self.scheduled.push_back(priority, new_core, member);
                }
            }
            if (prev_core >= 0) {
                self.suggested.push_back(priority, prev_core, member);
            }
        }
    }
};
