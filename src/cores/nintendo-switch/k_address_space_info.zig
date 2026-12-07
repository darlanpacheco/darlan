pub const Kind = enum { map_small, map_large, map_39_bit, heap, stack, alias };

const INVALID: u64 = 0xFFFFFFFFFFFFFFFF;
const MIB: u64 = 1 << 20;
const GIB: u64 = 1 << 30;

const Info = struct {
    bit_width: u32,
    address: u64,
    size: u64,
    kind: Kind,
};

const INFOS = [13]Info{
    .{ .bit_width = 32, .address = 2 * MIB, .size = GIB - 2 * MIB, .kind = .map_small },
    .{ .bit_width = 32, .address = GIB, .size = 4 * GIB - GIB, .kind = .map_large },
    .{ .bit_width = 32, .address = INVALID, .size = GIB, .kind = .alias },
    .{ .bit_width = 32, .address = INVALID, .size = GIB, .kind = .heap },
    .{ .bit_width = 36, .address = 128 * MIB, .size = 2 * GIB - 128 * MIB, .kind = .map_small },
    .{ .bit_width = 36, .address = 2 * GIB, .size = 64 * GIB - 2 * GIB, .kind = .map_large },
    .{ .bit_width = 36, .address = INVALID, .size = 8 * GIB, .kind = .heap },
    .{ .bit_width = 36, .address = INVALID, .size = 6 * GIB, .kind = .alias },
    .{ .bit_width = 39, .address = 128 * MIB, .size = 512 * GIB - 128 * MIB, .kind = .map_39_bit },
    .{ .bit_width = 39, .address = INVALID, .size = 64 * GIB, .kind = .map_small },
    .{ .bit_width = 39, .address = INVALID, .size = 8 * GIB, .kind = .heap },
    .{ .bit_width = 39, .address = INVALID, .size = 64 * GIB, .kind = .alias },
    .{ .bit_width = 39, .address = INVALID, .size = 2 * GIB, .kind = .stack },
};

fn find(width: u32, kind: Kind) usize {
    for (0..INFOS.len) |i| {
        if (INFOS[i].bit_width == width and INFOS[i].kind == kind) {
            return i;
        }
    }
    @panic("address space info error");
}

pub fn get_address_space_start(width: u32, kind: Kind) u64 {
    return INFOS[find(width, kind)].address;
}

pub fn get_address_space_size(width: u32, kind: Kind) u64 {
    return INFOS[find(width, kind)].size;
}
