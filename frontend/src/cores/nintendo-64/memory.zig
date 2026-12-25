pub const REGION_COUNT: usize = 0x2000;

fn open_bus_read(address: u32) u32 {
    const value = address & 0xFFFF;
    return value | (value << 16);
}

fn open_bus_write(_: u32, _: u32, _: u32) void {}

pub const Handler = struct {
    read: *const fn (u32) u32 = open_bus_read,
    write: *const fn (u32, u32, u32) void = open_bus_write,
};

var handlers: [REGION_COUNT]Handler = @splat(.{});

pub fn masked_write(destination: *u32, value: u32, mask: u32) void {
    destination.* = (destination.* & ~mask) | (value & mask);
}

pub fn reset() void {
    handlers = @splat(.{});
}

pub fn map(begin: u32, end: u32, handler: Handler) void {
    var region = begin >> 16;
    const last = end >> 16;

    for (0..REGION_COUNT) |_| {
        if (region > last or region >= REGION_COUNT) {
            break;
        }

        handlers[region] = handler;
        region = region + 1;
    }
}

pub fn read_word(address: u32) u32 {
    return handlers[address >> 16].read(address);
}

pub fn write_word(address: u32, value: u32, mask: u32) void {
    handlers[address >> 16].write(address, value, mask);
}
