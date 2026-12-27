pub const ENTRY_COUNT: usize = 32;
const PAGE_COUNT: usize = 0x100000;

pub const Entry = struct {
    mask: u32 = 0,
    vpn2: u32 = 0,
    g: u32 = 0,
    asid: u32 = 0,
    pfn_even: u32 = 0,
    c_even: u32 = 0,
    d_even: u32 = 0,
    v_even: u32 = 0,
    pfn_odd: u32 = 0,
    c_odd: u32 = 0,
    d_odd: u32 = 0,
    v_odd: u32 = 0,
    start_even: u32 = 0,
    end_even: u32 = 0,
    phys_even: u32 = 0,
    start_odd: u32 = 0,
    end_odd: u32 = 0,
    phys_odd: u32 = 0,
};

pub var entries: [ENTRY_COUNT]Entry = @splat(.{});
pub var lut_read: [PAGE_COUNT]u32 = @splat(0);
pub var lut_write: [PAGE_COUNT]u32 = @splat(0);

pub fn poweron() void {
    entries = @splat(.{});
    @memset(&lut_read, 0);
    @memset(&lut_write, 0);
}

fn clear_range(lut: *[PAGE_COUNT]u32, start: u32, end: u32) void {
    var address = start;

    for (0..PAGE_COUNT) |_| {
        if (address >= end) {
            break;
        }

        lut[address >> 12] = 0;
        address = address +% 0x1000;
    }
}

fn fill_range(lut: *[PAGE_COUNT]u32, start: u32, end: u32, physical: u32) void {
    var address = start;

    for (0..PAGE_COUNT) |_| {
        if (address >= end) {
            break;
        }

        lut[address >> 12] = 0x80000000 | (physical +% (address -% start) +% 0xFFF);
        address = address +% 0x1000;
    }
}

pub fn unmap(index: usize) void {
    const entry = &entries[index];

    if (entry.v_even != 0) {
        clear_range(&lut_read, entry.start_even, entry.end_even);

        if (entry.d_even != 0) {
            clear_range(&lut_write, entry.start_even, entry.end_even);
        }
    }

    if (entry.v_odd != 0) {
        clear_range(&lut_read, entry.start_odd, entry.end_odd);

        if (entry.d_odd != 0) {
            clear_range(&lut_write, entry.start_odd, entry.end_odd);
        }
    }
}

fn mappable(start: u32, end: u32, physical: u32) bool {
    if (start >= end) {
        return false;
    }

    if (start >= 0x80000000 and end < 0xC0000000) {
        return false;
    }

    return physical < 0x20000000;
}

pub fn map(index: usize) void {
    const entry = &entries[index];

    if (entry.v_even != 0 and mappable(entry.start_even, entry.end_even, entry.phys_even)) {
        fill_range(&lut_read, entry.start_even, entry.end_even, entry.phys_even);

        if (entry.d_even != 0) {
            fill_range(&lut_write, entry.start_even, entry.end_even, entry.phys_even);
        }
    }

    if (entry.v_odd != 0 and mappable(entry.start_odd, entry.end_odd, entry.phys_odd)) {
        fill_range(&lut_read, entry.start_odd, entry.end_odd, entry.phys_odd);

        if (entry.d_odd != 0) {
            fill_range(&lut_write, entry.start_odd, entry.end_odd, entry.phys_odd);
        }
    }
}

pub fn lookup(address: u32, write: bool) u32 {
    const page = address >> 12;
    var entry: u32 = 0;

    if (write) {
        entry = lut_write[page];
    } else {
        entry = lut_read[page];
    }

    if (entry == 0) {
        return 0;
    }

    return (entry & 0xFFFFF000) | (address & 0xFFF);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &entries, &lut_read, &lut_write });
}
