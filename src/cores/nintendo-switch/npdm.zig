const pfs = @import("pfs.zig");

pub const ADDRESS_SPACE_32: u32 = 0;
pub const ADDRESS_SPACE_36: u32 = 1;
pub const ADDRESS_SPACE_32_NO_MAP: u32 = 2;
pub const ADDRESS_SPACE_39: u32 = 3;

pub const Npdm = struct {
    is_64_bit: bool = true,
    address_space: u32 = ADDRESS_SPACE_39,
    main_thread_priority: u8 = 44,
    main_thread_core: u8 = 0,
    system_resource_size: u32 = 0,
    process_category: u32 = 0,
    main_stack_size: u32 = 0x100000,
    title_id: u64 = 0,
    pool_partition: u32 = 0,
    capability_count: usize = 0,
    capabilities: [128]u32 = @splat(0),
    handle_table_size: u32 = 0x200,
    kernel_version: u32 = 0,
    application_type: u32 = 0,
    syscall_mask: [8]u32 = @splat(0xFFFFFFFF),
    core_mask: u64 = 0xF,
    priority_mask: u64 = 0xFFFFFFFFFFFFFFFF,
};

pub fn parse(data: []const u8) ?Npdm {
    if (data.len < 0x80 or !pfs.equal(data[0..4], "META")) {
        return null;
    }
    var result: Npdm = .{};
    const flags = data[0x0C];
    result.is_64_bit = (flags & 1) != 0;
    result.address_space = (@as(u32, flags) >> 1) & 7;
    result.main_thread_priority = data[0x0E];
    result.main_thread_core = data[0x0F];
    result.system_resource_size = pfs.read_u32(data, 0x14);
    result.process_category = pfs.read_u32(data, 0x18);
    result.main_stack_size = pfs.read_u32(data, 0x1C);
    const aci_offset = pfs.read_u32(data, 0x70);
    const aci_size = pfs.read_u32(data, 0x74);
    const acid_offset = pfs.read_u32(data, 0x78);
    const acid_size = pfs.read_u32(data, 0x7C);
    if (aci_offset + aci_size > data.len or acid_offset + acid_size > data.len or aci_size < 0x40) {
        return null;
    }
    result.title_id = pfs.read_u64(data, aci_offset + 0x10);
    const kac_offset = pfs.read_u32(data, aci_offset + 0x30);
    const kac_size = pfs.read_u32(data, aci_offset + 0x34);
    if (kac_offset + kac_size > aci_size) {
        return null;
    }
    const count: usize = kac_size / 4;
    var stored: usize = 0;
    for (0..count) |i| {
        const value = pfs.read_u32(data, aci_offset + kac_offset + i * 4);
        if (stored < result.capabilities.len) {
            result.capabilities[stored] = value;
            stored = stored + 1;
        }
    }
    result.capability_count = stored;
    if (acid_size >= 0x240) {
        const flags_acid = pfs.read_u32(data, acid_offset + 0x200 + 8);
        result.pool_partition = (flags_acid >> 2) & 0xF;
    }
    for (0..stored) |i| {
        const descriptor = result.capabilities[i];
        var ones: u32 = 0;
        for (0..32) |bit| {
            if (((descriptor >> @as(u5, @intCast(bit))) & 1) == 0) {
                break;
            }
            ones = ones + 1;
        }
        switch (ones) {
            3 => {
                const lowest: u32 = (descriptor >> 4) & 0x3F;
                const highest: u32 = (descriptor >> 10) & 0x3F;
                const min_core: u32 = (descriptor >> 16) & 0xFF;
                const max_core: u32 = (descriptor >> 24) & 0xFF;
                var pm: u64 = 0;
                for (0..64) |bit| {
                    if (bit >= highest and bit <= lowest) {
                        pm = pm | (@as(u64, 1) << @as(u6, @intCast(bit)));
                    }
                }
                var cm: u64 = 0;
                for (0..64) |bit| {
                    if (bit >= min_core and bit <= max_core) {
                        cm = cm | (@as(u64, 1) << @as(u6, @intCast(bit)));
                    }
                }
                result.priority_mask = pm;
                result.core_mask = cm;
            },
            4 => {
                const index = (descriptor >> 29) & 7;
                result.syscall_mask[index] = (descriptor >> 5) & 0xFFFFFF;
            },
            13 => result.application_type = (descriptor >> 14) & 7,
            14 => result.kernel_version = descriptor >> 15,
            15 => result.handle_table_size = (descriptor >> 16) & 0x3FF,
            else => {},
        }
    }
    return result;
}
