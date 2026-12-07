const kernel = @import("kernel.zig");
const ipc = @import("ipc.zig");
const nvdrv = @import("nvdrv.zig");
const render = @import("render.zig");

pub const WIDTH: u32 = 1920;
pub const HEIGHT: u32 = 1080;
pub const SLOTS: usize = 8;
pub const BUFFER_SIZE: usize = 0x16C;
pub const BINDER_ID: u32 = 1;
pub const STATUS_OK: u32 = 0;
pub const STATUS_BAD_VALUE: u32 = 0xFFFFFFEA;
pub const STATUS_WOULD_BLOCK: u32 = 0xFFFFFFF5;
pub const PARCEL_HEADER: usize = 16;

pub const FREE: u8 = 0;
pub const DEQUEUED: u8 = 1;
pub const QUEUED: u8 = 2;
pub const ACQUIRED: u8 = 3;

pub const Slot = struct {
    present: bool = false,
    dequeued: bool = false,
    queued: bool = false,
    state: u8 = FREE,
    frame_number: u64 = 0,
    flip: bool = false,
    data: [BUFFER_SIZE]u8 = @splat(0),
};

pub var frame_width: u32 = 0;
pub var frame_height: u32 = 0;
pub var frame_serial: u64 = 0;
pub var front_slot: u32 = 0xFFFFFFFF;
pub var buffer_event: u32 = 0;
pub var buffer_event_valid: bool = false;
var queue_counter: u64 = 0;

fn data32(slot: usize, offset: usize) u32 {
    const d = &slots[slot].data;
    return @as(u32, d[offset]) | (@as(u32, d[offset + 1]) << 8) | (@as(u32, d[offset + 2]) << 16) | (@as(u32, d[offset + 3]) << 24);
}

pub fn signal_buffer_event() void {
    if (buffer_event_valid) {
        kernel.event_signal(buffer_event);
    }
}

fn compose(slot: usize, flip: bool) void {
    const width = data32(slot, 4);
    const height = data32(slot, 8);
    const handle = data32(slot, 116);
    const offset = data32(slot, 120);
    if (handle == 0 or handle >= nvdrv.MAX_MAPS or !nvdrv.maps[handle].used or width == 0 or height == 0 or width > WIDTH or height > HEIGHT) {
        return;
    }
    const base = nvdrv.maps[handle].address + offset;
    if (!render.present(base, width, height, flip)) {
        return;
    }
    frame_width = width;
    frame_height = height;
    frame_serial = frame_serial + 1;
}

pub var slots: [SLOTS]Slot = @splat(.{});
pub var frames: u64 = 0;
pub var last_queued: u32 = 0;
pub var connected: bool = false;
pub var transactions: u32 = 0;
pub var last_code: u32 = 0;
pub var null_chain: [24]u64 = @splat(0);
pub var null_seen: bool = false;
pub var first_buffer: [BUFFER_SIZE]u8 = @splat(0);
pub var first_input: [96]u8 = @splat(0);
pub var code_log: [32][2]u32 = @splat(@splat(0));

const Writer = struct {
    data: [1024]u8 = @splat(0),
    length: usize = 0,

    fn u32w(self: *Writer, value: u32) void {
        for (0..4) |i| {
            self.data[self.length + i] = @truncate(value >> @intCast(i * 8));
        }
        self.length = self.length + 4;
    }

    fn u64w(self: *Writer, value: u64) void {
        self.u32w(@truncate(value));
        self.u32w(@truncate(value >> 32));
    }

    fn bytes(self: *Writer, source: []const u8) void {
        for (0..source.len) |i| {
            self.data[self.length + i] = source[i];
        }
        self.length = self.length + ((source.len + 3) & ~@as(usize, 3));
    }
};

pub fn native_window(out: []u8) usize {
    var writer: Writer = .{};
    writer.u32w(2);
    writer.u32w(1);
    writer.u64w(BINDER_ID);
    writer.u32w(0);
    writer.u32w(0);
    writer.bytes("dispdrv\x00");
    writer.u32w(0);
    writer.u32w(0);
    const header = [4]u32{ @intCast(writer.length), PARCEL_HEADER, 4, @intCast(PARCEL_HEADER + writer.length) };
    for (0..4) |i| {
        for (0..4) |b| {
            out[i * 4 + b] = @truncate(header[i] >> @intCast(b * 8));
        }
    }
    for (0..writer.length) |i| {
        out[PARCEL_HEADER + i] = writer.data[i];
    }
    for (0..4) |i| {
        out[PARCEL_HEADER + writer.length + i] = 0;
    }
    return PARCEL_HEADER + writer.length + 4;
}

const Reader = struct {
    data: []const u8,
    index: usize = 0,

    fn u32r(self: *Reader) u32 {
        if (self.index + 4 > self.data.len) {
            self.index = self.data.len;
            return 0;
        }
        const value = @as(u32, self.data[self.index]) | (@as(u32, self.data[self.index + 1]) << 8) | (@as(u32, self.data[self.index + 2]) << 16) | (@as(u32, self.data[self.index + 3]) << 24);
        self.index = self.index + 4;
        return value;
    }

    fn skip(self: *Reader, count: usize) void {
        self.index = @min(self.data.len, self.index + ((count + 3) & ~@as(usize, 3)));
    }
};

fn open_reader(data: []const u8) Reader {
    var reader: Reader = .{ .data = data };
    reader.index = PARCEL_HEADER;
    _ = reader.u32r();
    const length = reader.u32r();
    reader.skip((@as(usize, length) + 1) * 2);
    return reader;
}

fn finish(writer: *Writer, status: u32, out: []u8) usize {
    writer.u32w(status);
    const header = [4]u32{ @intCast(writer.length), PARCEL_HEADER, 0, @intCast(PARCEL_HEADER + writer.length) };
    for (0..4) |i| {
        for (0..4) |b| {
            out[i * 4 + b] = @truncate(header[i] >> @intCast(b * 8));
        }
    }
    for (0..writer.length) |i| {
        out[PARCEL_HEADER + i] = writer.data[i];
    }
    return PARCEL_HEADER + writer.length;
}

fn write_buffer_object(writer: *Writer, slot: usize) void {
    writer.u32w(1);
    writer.u64w(BUFFER_SIZE);
    writer.bytes(&slots[slot].data);
}

fn write_queue_output(writer: *Writer) void {
    writer.u32w(WIDTH);
    writer.u32w(HEIGHT);
    writer.u32w(0);
    writer.u32w(0);
}

pub fn has_queued() bool {
    for (0..SLOTS) |i| {
        if (slots[i].present and slots[i].state == QUEUED) {
            return true;
        }
    }
    return false;
}

pub fn on_vsync() void {
    var next: u32 = 0xFFFFFFFF;
    for (0..SLOTS) |i| {
        if (slots[i].present and slots[i].state == QUEUED) {
            if (next == 0xFFFFFFFF or slots[i].frame_number < slots[next].frame_number) {
                next = @intCast(i);
            }
        }
    }
    if (next == 0xFFFFFFFF) {
        return;
    }
    compose(next, slots[next].flip);
    if (front_slot < SLOTS and front_slot != next) {
        slots[front_slot].state = FREE;
        slots[front_slot].dequeued = false;
    }
    slots[next].state = ACQUIRED;
    front_slot = next;
    frames = frames + 1;
    signal_buffer_event();
}

pub fn transact(code: u32, input: []const u8, out: []u8) usize {
    var reader = open_reader(input);
    var writer: Writer = .{};
    var status: u32 = STATUS_OK;
    transactions = transactions + 1;
    last_code = code;
    switch (code) {
        1 => {
            const slot = reader.u32r();
            if (slot >= SLOTS or !slots[slot].present or slots[slot].state != DEQUEUED) {
                writer.u32w(0);
                status = STATUS_BAD_VALUE;
            } else {
                write_buffer_object(&writer, slot);
            }
        },
        2, 4, 11 => {},
        3 => {
            var found: u32 = 0xFFFFFFFF;
            for (0..SLOTS) |i| {
                if (slots[i].present and slots[i].state == FREE) {
                    if (found == 0xFFFFFFFF or slots[i].frame_number < slots[found].frame_number) {
                        found = @intCast(i);
                    }
                }
            }
            if (found == 0xFFFFFFFF) {
                if (buffer_event_valid) {
                    kernel.event_clear(buffer_event);
                }
                writer.u32w(0);
                status = STATUS_WOULD_BLOCK;
            } else {
                slots[found].state = DEQUEUED;
                slots[found].dequeued = true;
                writer.u32w(found);
            }
            writer.u32w(1);
            writer.u64w(36);
            const fence: [36]u8 = @splat(0);
            writer.bytes(&fence);
        },
        7 => {
            const slot = reader.u32r();
            var probe = reader;
            for (0..10) |_| {
                _ = probe.u32r();
            }
            const transform = probe.u32r();
            if (slot >= SLOTS or !slots[slot].present or slots[slot].state != DEQUEUED) {
                status = STATUS_BAD_VALUE;
            } else {
                queue_counter = queue_counter + 1;
                slots[slot].frame_number = queue_counter;
                slots[slot].state = QUEUED;
                slots[slot].flip = (transform & 2) != 0;
                last_queued = slot;
            }
            write_queue_output(&writer);
        },
        8 => {
            const slot = reader.u32r();
            if (slot < SLOTS and slots[slot].state == DEQUEUED) {
                slots[slot].state = FREE;
                slots[slot].dequeued = false;
                signal_buffer_event();
            }
        },
        9 => {
            const what = reader.u32r();
            var count: u32 = 0;
            for (0..SLOTS) |i| {
                if (slots[i].present) {
                    count = count + 1;
                }
            }
            const value: u32 = switch (what) {
                0 => WIDTH,
                1 => HEIGHT,
                2 => 1,
                3 => 1,
                10, 11 => 0,
                9 => 0,
                12 => if (count < 2) 2 else count,
                else => 0xFFFFFFFF,
            };
            if (value == 0xFFFFFFFF) {
                status = STATUS_BAD_VALUE;
                writer.u32w(0);
            } else {
                writer.u32w(value);
            }
        },
        10 => {
            connected = true;
            write_queue_output(&writer);
        },
        14 => {
            const slot = reader.u32r();
            const valid = reader.u32r();
            if (slot < SLOTS and valid != 0) {
                _ = reader.u32r();
                _ = reader.u32r();
                const end = reader.index + BUFFER_SIZE;
                if (end <= input.len) {
                    @memcpy(&slots[slot].data, input[reader.index..end]);
                    if (first_buffer[0] == 0) {
                        @memcpy(&first_buffer, input[reader.index..end]);
                        @memcpy(&first_input, input[0..96]);
                    }
                    slots[slot].present = true;
                    slots[slot].state = FREE;
                    slots[slot].frame_number = 0;
                    signal_buffer_event();
                }
            } else if (slot < SLOTS) {
                if (!null_seen) {
                    null_seen = true;
                    var fp = kernel.threads[kernel.current].core.x[29];
                    for (0..24) |i| {
                        null_chain[i] = kernel.memory.read(fp + 8, 8);
                        fp = kernel.memory.read(fp, 8);
                    }
                }
                slots[slot] = .{};
            }
        },
        else => {
            status = STATUS_BAD_VALUE;
        },
    }
    code_log[transactions % 32] = .{ code, status };
    return finish(&writer, status, out);
}

pub fn handle_transact(request: *ipc.Request, response: *ipc.Response) void {
    var input: [1024]u8 = @splat(0);
    var out: [1024]u8 = @splat(0);
    const source = if (request.a_count != 0 and request.a[0].size != 0) request.a[0] else if (request.x_count != 0) request.x[0] else {
        response.result = 0xF601;
        return;
    };
    const length: usize = @intCast(@min(source.size, input.len));
    _ = kernel.memory.read_bytes(source.address, input[0..length]);
    const code = request.u32_at(request.param(4));
    const produced = transact(code, input[0..length], &out);
    const target = if (request.b_count != 0 and request.b[0].size != 0) request.b[0] else if (request.c_count != 0) request.c[0] else return;
    const count: usize = @intCast(@min(produced, target.size));
    _ = kernel.memory.write_bytes(target.address, out[0..count]);
}

pub const MAX_LAYERS: usize = 16;
pub const Layer = struct {
    used: bool = false,
    id: u64 = 0,
    visible: bool = false,
    blending: bool = false,
    z_index: i32 = 0,
    stack_mask: u32 = 0,
};
pub var layers: [MAX_LAYERS]Layer = @splat(.{});
var next_layer_id: u64 = 1;

pub fn layer_create(stack_mask: u32) u64 {
    for (0..MAX_LAYERS) |i| {
        if (!layers[i].used) {
            layers[i] = .{ .used = true, .id = next_layer_id, .stack_mask = stack_mask };
            next_layer_id = next_layer_id + 1;
            return layers[i].id;
        }
    }
    return 0;
}

pub fn layer_find(id: u64) ?usize {
    for (0..MAX_LAYERS) |i| {
        if (layers[i].used and layers[i].id == id) {
            return i;
        }
    }
    return null;
}

pub fn layer_destroy(id: u64) void {
    if (layer_find(id)) |i| {
        layers[i] = .{};
    }
}

pub fn layer_set_visibility(id: u64, visible: bool) void {
    if (layer_find(id)) |i| {
        layers[i].visible = visible;
    }
}

pub fn layer_set_blending(id: u64, enabled: bool) void {
    if (layer_find(id)) |i| {
        layers[i].blending = enabled;
    }
}

pub fn layer_set_z_index(id: u64, z: i32) void {
    if (layer_find(id)) |i| {
        layers[i].z_index = z;
    }
}
