pub const PHYSICAL_MEMORY_MAX: usize = 0;
pub const THREAD_COUNT_MAX: usize = 1;
pub const EVENT_COUNT_MAX: usize = 2;
pub const TRANSFER_MEMORY_COUNT_MAX: usize = 3;
pub const SESSION_COUNT_MAX: usize = 4;
pub const COUNT: usize = 5;

pub const ResourceLimit = struct {
    limit_values: [COUNT]i64 = @splat(0),
    current_values: [COUNT]i64 = @splat(0),
    current_hints: [COUNT]i64 = @splat(0),
    peak_values: [COUNT]i64 = @splat(0),

    pub fn get_limit_value(self: *const ResourceLimit, which: usize) i64 {
        return self.limit_values[which];
    }

    pub fn get_current_value(self: *const ResourceLimit, which: usize) i64 {
        return self.current_values[which];
    }

    pub fn get_peak_value(self: *const ResourceLimit, which: usize) i64 {
        return self.peak_values[which];
    }

    pub fn get_free_value(self: *const ResourceLimit, which: usize) i64 {
        return self.limit_values[which] - self.current_values[which];
    }

    pub fn set_limit_value(self: *ResourceLimit, which: usize, value: i64) u32 {
        if (self.current_values[which] > value) {
            return 0xFA01;
        }
        self.limit_values[which] = value;
        self.peak_values[which] = self.current_values[which];
        return 0;
    }

    pub fn reserve(self: *ResourceLimit, which: usize, value: i64) bool {
        if (self.current_hints[which] >= self.limit_values[which]) {
            return false;
        }
        if (self.current_values[which] +% value <= self.current_values[which]) {
            return false;
        }
        if (self.current_values[which] + value <= self.limit_values[which]) {
            self.current_values[which] = self.current_values[which] + value;
            self.current_hints[which] = self.current_hints[which] + value;
            self.peak_values[which] = @max(self.peak_values[which], self.current_values[which]);
            return true;
        }
        return false;
    }

    pub fn release(self: *ResourceLimit, which: usize, value: i64) void {
        self.current_values[which] = self.current_values[which] - value;
        self.current_hints[which] = self.current_hints[which] - value;
    }
};

pub fn create_for_process(physical_memory_size: i64) ResourceLimit {
    var limit: ResourceLimit = .{};
    _ = limit.set_limit_value(PHYSICAL_MEMORY_MAX, physical_memory_size);
    _ = limit.set_limit_value(THREAD_COUNT_MAX, 800);
    _ = limit.set_limit_value(EVENT_COUNT_MAX, 900);
    _ = limit.set_limit_value(TRANSFER_MEMORY_COUNT_MAX, 200);
    _ = limit.set_limit_value(SESSION_COUNT_MAX, 1133);
    return limit;
}
