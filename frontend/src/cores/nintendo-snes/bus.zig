const cpu_module = @import("cpu.zig");

const w65816 = cpu_module.w65816;

pub const ReadFn = w65816.ReadFn;
pub const WriteFn = w65816.WriteFn;

pub const MEMCYC_FAST: u32 = 6;
pub const MEMCYC_SLOW: u32 = 8;
pub const MEMCYC_XSLOW: u32 = 12;

pub const EVENT_MAXTS: u32 = 0x20000000;

pub var rw_index_storage: [256 * 65536 + 1]u8 = @splat(0);

pub var cpum: w65816.Misc = .{ .rw_index = &rw_index_storage };

pub const EventFn = *const fn (u32) u32;

pub const EVENT_FIRST: usize = 0;
pub const EVENT_PPU: usize = 1;
pub const EVENT_PPU_LINEIRQ: usize = 2;
pub const EVENT_DMA: usize = 3;
pub const EVENT_CART: usize = 4;
pub const EVENT_LAST: usize = 5;
pub const EVENT_COUNT: usize = 6;

fn empty_event(timestamp: u32) u32 {
    _ = timestamp;
    return EVENT_MAXTS;
}

var event_time: [EVENT_COUNT]u32 = @splat(0);
var event_previous: [EVENT_COUNT]usize = @splat(0);
var event_next: [EVENT_COUNT]usize = @splat(0);
var event_handlers: [EVENT_COUNT]EventFn = @splat(&empty_event);

var handler_used: [256]bool = @splat(false);

pub fn ob_read_xslow(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% MEMCYC_XSLOW;
    return cpum.mdr;
}

pub fn ob_read_slow(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% MEMCYC_SLOW;
    return cpum.mdr;
}

pub fn ob_read_fast(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% MEMCYC_FAST;
    return cpum.mdr;
}

pub fn ob_read_var(address: u32) u8 {
    _ = address;
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
    return cpum.mdr;
}

pub fn ob_write_xslow(address: u32, value: u8) void {
    _ = address;
    _ = value;
    cpum.timestamp = cpum.timestamp +% MEMCYC_XSLOW;
}

pub fn ob_write_slow(address: u32, value: u8) void {
    _ = address;
    _ = value;
    cpum.timestamp = cpum.timestamp +% MEMCYC_SLOW;
}

pub fn ob_write_fast(address: u32, value: u8) void {
    _ = address;
    _ = value;
    cpum.timestamp = cpum.timestamp +% MEMCYC_FAST;
}

pub fn ob_write_var(address: u32, value: u8) void {
    _ = address;
    _ = value;
    cpum.timestamp = cpum.timestamp +% cpum.mem_select_cycles;
}

fn handler_index(read_handler: ReadFn, write_handler: WriteFn) usize {
    var index: usize = 0;
    for (0..255) |_| {
        if (index < 255 and handler_used[index] and (cpum.read_funcs[index] != read_handler or cpum.write_funcs[index] != write_handler)) {
            index = index + 1;
        }
    }
    return index;
}

fn install(index: usize, read_handler: ReadFn, write_handler: WriteFn, b_bus: bool) void {
    handler_used[index] = true;
    cpum.read_funcs[index] = read_handler;
    cpum.write_funcs[index] = write_handler;
    cpum.read_funcs_a[index] = if (b_bus) &ob_read_fast else read_handler;
    cpum.write_funcs_a[index] = if (b_bus) &ob_write_fast else write_handler;
}

pub fn set_a_handlers(first: u32, last: u32, read_handler: ReadFn, write_handler: WriteFn) void {
    const index = handler_index(read_handler, write_handler);
    install(index, read_handler, write_handler, false);
    for (first..last + 1) |address| {
        cpum.rw_index[address] = @intCast(index);
    }
    cpum.rw_index[256 * 65536] = cpum.rw_index[0];
}

pub fn set_a_handler(address: u32, read_handler: ReadFn, write_handler: WriteFn) void {
    set_a_handlers(address, address, read_handler, write_handler);
}

pub fn set_b_handlers(first: u8, last: u8, read_handler: ReadFn, write_handler: WriteFn) void {
    const index = handler_index(read_handler, write_handler);
    install(index, read_handler, write_handler, true);
    for (0..256) |bank| {
        if (bank <= 0x3F or (bank >= 0x80 and bank <= 0xBF)) {
            for (first..@as(usize, last) + 1) |baddr| {
                cpum.dm_read_funcs_b[baddr] = read_handler;
                cpum.dm_write_funcs_b[baddr] = write_handler;
                cpum.rw_index[(bank << 16) + 0x2100 + baddr] = @intCast(index);
            }
        }
    }
    cpum.rw_index[256 * 65536] = cpum.rw_index[0];
}

pub fn set_b_handler(address: u8, read_handler: ReadFn, write_handler: WriteFn) void {
    set_b_handlers(address, address, read_handler, write_handler);
}

pub fn reset_handlers() void {
    handler_used = @splat(false);
    @memset(cpum.rw_index, 0);
}

pub fn init_events(ppu: EventFn, line_irq: EventFn, dma: EventFn, cart: EventFn) void {
    for (0..EVENT_COUNT) |index| {
        if (index == EVENT_FIRST) {
            event_time[index] = 0;
        } else if (index == EVENT_LAST) {
            event_time[index] = 0xFFFFFFFF;
        } else {
            event_time[index] = EVENT_MAXTS;
        }
        event_previous[index] = if (index > 0) index - 1 else 0;
        event_next[index] = if (index < EVENT_COUNT - 1) index + 1 else 0;
    }
    event_handlers[EVENT_PPU] = ppu;
    event_handlers[EVENT_PPU_LINEIRQ] = line_irq;
    event_handlers[EVENT_DMA] = dma;
    event_handlers[EVENT_CART] = cart;
}

pub fn event_time_of(index: usize) u32 {
    return event_time[index];
}

pub fn set_event(index: usize, next_timestamp: u32) void {
    if (next_timestamp < event_time[index]) {
        var found = index;
        for (0..EVENT_COUNT) |_| {
            found = event_previous[found];
            if (next_timestamp >= event_time[found]) {
                break;
            }
        }
        event_next[event_previous[index]] = event_next[index];
        event_previous[event_next[index]] = event_previous[index];
        event_previous[index] = found;
        event_next[index] = event_next[found];
        event_previous[event_next[found]] = index;
        event_next[found] = index;
        event_time[index] = next_timestamp;
    } else if (next_timestamp > event_time[index]) {
        var found = index;
        for (0..EVENT_COUNT) |_| {
            found = event_next[found];
            if (next_timestamp <= event_time[found]) {
                break;
            }
        }
        event_next[event_previous[index]] = event_next[index];
        event_previous[event_next[index]] = event_previous[index];
        event_previous[index] = event_previous[found];
        event_next[index] = found;
        event_next[event_previous[found]] = index;
        event_previous[found] = index;
        event_time[index] = next_timestamp;
    }
    cpum.next_event_ts = event_time[event_next[EVENT_FIRST]] & cpum.running_mask;
}

pub fn force_event_updates(timestamp: u32) void {
    for (EVENT_FIRST + 1..EVENT_LAST) |index| {
        set_event(index, event_handlers[index](timestamp));
    }
    cpum.next_event_ts = event_time[event_next[EVENT_FIRST]];
}

pub fn rebase_timestamps(timestamp: u32) void {
    for (EVENT_FIRST + 1..EVENT_LAST) |index| {
        event_time[index] = event_time[index] -% timestamp;
    }
    cpum.next_event_ts = event_time[event_next[EVENT_FIRST]];
}

pub fn handle_events() void {
    var current = event_next[EVENT_FIRST];
    for (0..1 << 20) |_| {
        if (cpum.timestamp < event_time[current]) {
            break;
        }
        const previous = event_previous[current];
        const next_time = event_handlers[current](event_time[current]);
        set_event(current, next_time);
        current = event_next[previous];
    }
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &event_time,
        &event_previous,
        &event_next,
        &event_handlers,
        &handler_used,
    });
}
