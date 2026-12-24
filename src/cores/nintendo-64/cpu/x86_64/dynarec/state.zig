pub const HotState = extern struct {
    dynarec_local: [32]u64,
    cycle_count: i32,
    pending_exception: i32,
    pcaddr: i32,
    stop: i32,
    invc_ptr: [*]u8,
    address: u32,
    rdword: u64,
    wdword: u64,
    wword: u32,
    cp1_fcr0: u32,
    cp1_fcr31: u32,
    regs: [32]i64,
    hi: i64,
    lo: i64,
    cp0_regs: [32]u32,
    cp0_latch: u64,
    cp1_regs_simple: [32]*f32,
    cp1_regs_double: [32]*f64,
    cp2_latch: u64,
    rounding_modes: [4]u32,
    branch_target: i32,
    pc: *anyopaque,
    fake_pc: [208]u8,
    rs: i64,
    rt: i64,
    rd: i64,
    ram_offset: isize,
    mini_ht: [32][2]usize,
    memory_map: [1048576]usize,
};

pub var hot: HotState = undefined;
pub var invalid_code: [0x100000]u8 = undefined;
pub var count_per_op: u32 = 2;

pub const Links = struct {
    dmult: i64,
    dmultu: i64,
    ddiv: i64,
    ddivu: i64,
};

pub var links: Links = .{ .dmult = 0, .dmultu = 0, .ddiv = 0, .ddivu = 0 };
