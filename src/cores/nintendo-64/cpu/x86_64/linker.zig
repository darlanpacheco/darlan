const d = @import("decode.zig");

pub const Link = struct {
    addr: i64,
    target: u32,
    internal: bool,
};

pub var links: [d.MAXBLOCK]Link = undefined;
pub var count: usize = 0;

pub var check_addr: *const fn (u32) i64 = &missing_address;
pub var add_link: *const fn (u32, i64) void = &ignore_link;

fn missing_address(vaddr: u32) i64 {
    _ = vaddr;
    return 0;
}

fn ignore_link(vaddr: u32, source: i64) void {
    _ = vaddr;
    _ = source;
}

pub fn add(addr: i64, target: u32, internal: bool) void {
    links[count] = .{ .addr = addr, .target = target, .internal = internal };
    count = count + 1;
}
