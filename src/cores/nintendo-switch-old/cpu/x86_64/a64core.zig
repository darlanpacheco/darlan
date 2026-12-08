pub const Bus = struct {
    read: *const fn (u64, u32) u64,
    write: *const fn (u64, u32, u64) void,
    read128: *const fn (u64) u128,
    write128: *const fn (u64, u128) void,
    svc: *const fn (*Core, u32) void,
    cas: *const fn (u64, u32, u64, u64) u64,
    cas_pair: *const fn (u64, *const [2]u64, *const [2]u64, *[2]u64) void,
};

pub const Core = struct {
    bus: *const Bus,
    x: [32]u64 = @splat(0),
    sp: u64 = 0,
    pc: u64 = 0,
    next_pc: u64 = 0,
    n: bool = false,
    z: bool = false,
    c: bool = false,
    v: bool = false,
    q: [32]u128 = @splat(0),
    fpcr: u32 = 0,
    fpsr: u32 = 0,
    tpidr_el0: u64 = 0,
    tpidrro_el0: u64 = 0,
    counter: u64 = 0,
    exclusive_address: u64 = 0,
    exclusive_value: u64 = 0,
    exclusive_value2: u64 = 0,
    exclusive_valid: bool = false,
    halted: bool = false,
    undefined_instruction: bool = false,

    pub fn reg(self: *const Core, index: u32) u64 {
        if (index == 31) {
            return 0;
        }
        return self.x[index];
    }

    pub fn reg_sp(self: *const Core, index: u32) u64 {
        if (index == 31) {
            return self.sp;
        }
        return self.x[index];
    }

    pub fn set_reg(self: *Core, index: u32, value: u64) void {
        if (index != 31) {
            self.x[index] = value;
        }
    }

    pub fn set_reg_sp(self: *Core, index: u32, value: u64) void {
        if (index == 31) {
            self.sp = value;
        } else {
            self.x[index] = value;
        }
    }

    pub fn nzcv(self: *const Core) u32 {
        return (@as(u32, @intFromBool(self.n)) << 31) | (@as(u32, @intFromBool(self.z)) << 30) | (@as(u32, @intFromBool(self.c)) << 29) | (@as(u32, @intFromBool(self.v)) << 28);
    }

    pub fn set_nzcv(self: *Core, value: u32) void {
        self.n = (value >> 31) & 1 != 0;
        self.z = (value >> 30) & 1 != 0;
        self.c = (value >> 29) & 1 != 0;
        self.v = (value >> 28) & 1 != 0;
    }

    pub fn condition(self: *const Core, cond: u32) bool {
        var result = false;
        switch (cond >> 1) {
            0 => result = self.z,
            1 => result = self.c,
            2 => result = self.n,
            3 => result = self.v,
            4 => result = self.c and !self.z,
            5 => result = self.n == self.v,
            6 => result = (self.n == self.v) and !self.z,
            else => result = true,
        }
        if ((cond & 1) != 0 and cond != 15) {
            return !result;
        }
        return result;
    }
};
