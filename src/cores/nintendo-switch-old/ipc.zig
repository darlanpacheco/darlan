const kernel = @import("kernel.zig");

pub const COMMAND_REQUEST: u32 = 4;
pub const COMMAND_CONTROL: u32 = 5;
pub const COMMAND_REQUEST_CONTEXT: u32 = 6;
pub const COMMAND_CONTROL_CONTEXT: u32 = 7;
pub const COMMAND_CLOSE: u32 = 2;
pub const COMMAND_TIPC_CLOSE: u32 = 15;
pub const COMMAND_TIPC_FIRST: u32 = 16;

pub const Descriptor = struct {
    address: u64 = 0,
    size: u64 = 0,
};

pub const Request = struct {
    command_type: u32 = 0,
    command: u32 = 0,
    raw: [256]u8 = @splat(0),
    raw_length: usize = 0,
    has_pid: bool = false,
    pid: u64 = 0,
    copy_handles: [8]u32 = @splat(0),
    copy_count: u32 = 0,
    move_handles: [8]u32 = @splat(0),
    move_count: u32 = 0,
    x: [8]Descriptor = @splat(.{}),
    x_count: u32 = 0,
    a: [8]Descriptor = @splat(.{}),
    a_count: u32 = 0,
    b: [8]Descriptor = @splat(.{}),
    b_count: u32 = 0,
    w: [8]Descriptor = @splat(.{}),
    w_count: u32 = 0,
    c: [8]Descriptor = @splat(.{}),
    c_count: u32 = 0,
    base: usize = 0,
    tipc: bool = false,
    domain_command: u32 = 0,
    domain_object: u32 = 0,
    domain_input_count: u32 = 0,
    domain_data_size: u32 = 0,
    input_objects: [8]u32 = @splat(0),

    pub fn param(self: *const Request, offset: usize) usize {
        if (self.tipc) {
            return offset;
        }
        return self.base + 16 + offset;
    }

    pub fn u32_at(self: *const Request, offset: usize) u32 {
        return @as(u32, self.raw[offset]) | (@as(u32, self.raw[offset + 1]) << 8) | (@as(u32, self.raw[offset + 2]) << 16) | (@as(u32, self.raw[offset + 3]) << 24);
    }

    pub fn u64_at(self: *const Request, offset: usize) u64 {
        return @as(u64, self.u32_at(offset)) | (@as(u64, self.u32_at(offset + 4)) << 32);
    }
};

pub const Response = struct {
    result: u32 = 0,
    data: [256]u8 = @splat(0),
    length: usize = 0,
    copy_handles: [8]u32 = @splat(0),
    copy_count: u32 = 0,
    move_handles: [8]u32 = @splat(0),
    move_count: u32 = 0,
    domain: bool = false,
    tipc: bool = false,
    objects: [8]u32 = @splat(0),
    object_count: u32 = 0,

    pub fn push32(self: *Response, value: u32) void {
        for (0..4) |i| {
            self.data[self.length + i] = @truncate(value >> @as(u5, @intCast(i * 8)));
        }
        self.length = self.length + 4;
    }

    pub fn push64(self: *Response, value: u64) void {
        self.push32(@truncate(value));
        self.push32(@truncate(value >> 32));
    }

    pub fn push_bytes(self: *Response, bytes: []const u8) void {
        for (0..bytes.len) |i| {
            self.data[self.length + i] = bytes[i];
        }
        self.length = self.length + ((bytes.len + 3) & ~@as(usize, 3));
    }

    pub fn add_move(self: *Response, handle: u32) void {
        self.move_handles[self.move_count] = handle;
        self.move_count = self.move_count + 1;
    }

    pub fn add_copy(self: *Response, handle: u32) void {
        self.copy_handles[self.copy_count] = handle;
        self.copy_count = self.copy_count + 1;
    }

    pub fn add_object(self: *Response, id: u32) void {
        self.objects[self.object_count] = id;
        self.object_count = self.object_count + 1;
    }
};

fn read32(address: u64) u32 {
    return @truncate(kernel.memory.read(address, 4));
}

fn abw(base: u64) Descriptor {
    const low = read32(base);
    const address_low = read32(base + 4);
    const bits = read32(base + 8);
    const address: u64 = @as(u64, address_low) | (@as(u64, (bits >> 28) & 0xF) << 32) | (@as(u64, (bits >> 2) & 0x7) << 36);
    const size: u64 = @as(u64, low) | (@as(u64, (bits >> 24) & 0xF) << 32);
    return .{ .address = address, .size = size };
}

pub fn parse(tls: u64, request: *Request) bool {
    const w0 = read32(tls);
    const w1 = read32(tls + 4);
    request.command_type = w0 & 0xFFFF;
    const nx = (w0 >> 16) & 0xF;
    const na = (w0 >> 20) & 0xF;
    const nb = (w0 >> 24) & 0xF;
    const nw = (w0 >> 28) & 0xF;
    const raw_words = w1 & 0x3FF;
    const recv_flags = (w1 >> 10) & 0xF;
    var offset: u64 = 8;
    if ((w1 >> 31) != 0) {
        const special = read32(tls + 8);
        request.has_pid = (special & 1) != 0;
        const copies = (special >> 1) & 0xF;
        const moves = (special >> 5) & 0xF;
        offset = 12;
        if (request.has_pid) {
            request.pid = kernel.memory.read(tls + offset, 8);
            offset = offset + 8;
        }
        if (copies > 8 or moves > 8) {
            return false;
        }
        for (0..copies) |i| {
            request.copy_handles[i] = read32(tls + offset);
            offset = offset + 4;
        }
        request.copy_count = copies;
        for (0..moves) |i| {
            request.move_handles[i] = read32(tls + offset);
            offset = offset + 4;
        }
        request.move_count = moves;
    }
    if (nx > 8 or na > 8 or nb > 8 or nw > 8) {
        return false;
    }
    for (0..nx) |i| {
        const bitfield = read32(tls + offset);
        const low = read32(tls + offset + 4);
        const address: u64 = @as(u64, low) | (@as(u64, (bitfield >> 12) & 0xF) << 32) | (@as(u64, (bitfield >> 6) & 0x7) << 36);
        request.x[i] = .{ .address = address, .size = bitfield >> 16 };
        offset = offset + 8;
    }
    request.x_count = nx;
    for (0..na) |i| {
        request.a[i] = abw(tls + offset);
        offset = offset + 12;
    }
    request.a_count = na;
    for (0..nb) |i| {
        request.b[i] = abw(tls + offset);
        offset = offset + 12;
    }
    request.b_count = nb;
    for (0..nw) |i| {
        request.w[i] = abw(tls + offset);
        offset = offset + 12;
    }
    request.w_count = nw;
    request.tipc = request.command_type >= COMMAND_TIPC_FIRST;
    const raw_start = if (request.tipc) offset else (offset + 15) & ~@as(u64, 15);
    const length: usize = raw_words * 4;
    if (length > request.raw.len) {
        return false;
    }
    for (0..length) |i| {
        request.raw[i] = @truncate(kernel.memory.read(tls + raw_start + i, 1));
    }
    request.raw_length = length;
    var c_offset = offset + length;
    var c_count: u32 = 0;
    if (recv_flags == 2) {
        c_count = 1;
    } else if (recv_flags > 2) {
        c_count = recv_flags - 2;
    }
    if (c_count > 8) {
        return false;
    }
    for (0..c_count) |i| {
        const low = read32(tls + c_offset);
        const bits = read32(tls + c_offset + 4);
        request.c[i] = .{ .address = @as(u64, low) | (@as(u64, bits & 0xFFFF) << 32), .size = bits >> 16 };
        c_offset = c_offset + 8;
    }
    request.c_count = c_count;
    return true;
}

pub fn write_response(tls: u64, response: *const Response) void {
    if (response.tipc) {
        write_tipc(tls, response);
        return;
    }
    var offset: u64 = 8;
    var has_special: u32 = 0;
    if (response.copy_count != 0 or response.move_count != 0) {
        has_special = 1;
        offset = 12;
    }
    const header_end = offset + @as(u64, response.copy_count + response.move_count) * 4;
    const raw_start = (header_end + 15) & ~@as(u64, 15);
    const padding_words: u32 = @intCast((raw_start - header_end) / 4);
    const payload_words: u32 = @intCast(response.length / 4);
    const domain_words: u32 = if (response.domain) 4 else 0;
    const raw_words: u32 = padding_words + domain_words + 4 + payload_words + response.object_count;
    kernel.memory.write(tls, 4, 0);
    kernel.memory.write(tls + 4, 4, raw_words | (has_special << 31));
    if (has_special != 0) {
        kernel.memory.write(tls + 8, 4, (response.copy_count << 1) | (response.move_count << 5));
        var o: u64 = 12;
        for (0..response.copy_count) |i| {
            kernel.memory.write(tls + o, 4, response.copy_handles[i]);
            o = o + 4;
        }
        for (0..response.move_count) |i| {
            kernel.memory.write(tls + o, 4, response.move_handles[i]);
            o = o + 4;
        }
    }
    var cursor = tls + raw_start;
    if (response.domain) {
        kernel.memory.write(cursor, 4, response.object_count);
        kernel.memory.write(cursor + 4, 4, 0);
        kernel.memory.write(cursor + 8, 4, 0);
        kernel.memory.write(cursor + 12, 4, 0);
        cursor = cursor + 16;
    }
    kernel.memory.write(cursor, 4, 0x4F434653);
    kernel.memory.write(cursor + 4, 4, 0);
    kernel.memory.write(cursor + 8, 4, response.result);
    kernel.memory.write(cursor + 12, 4, 0);
    for (0..response.length) |i| {
        kernel.memory.write(cursor + 16 + i, 1, response.data[i]);
    }
    cursor = cursor + 16 + response.length;
    for (0..response.object_count) |i| {
        kernel.memory.write(cursor + i * 4, 4, response.objects[i]);
    }
}

fn write_tipc(tls: u64, response: *const Response) void {
    var offset: u64 = 8;
    var has_special: u32 = 0;
    if (response.copy_count != 0 or response.move_count != 0) {
        has_special = 1;
        offset = 12;
    }
    const payload_words: u32 = @intCast(response.length / 4);
    kernel.memory.write(tls, 4, 0);
    kernel.memory.write(tls + 4, 4, (1 + payload_words) | (has_special << 31));
    if (has_special != 0) {
        kernel.memory.write(tls + 8, 4, (response.copy_count << 1) | (response.move_count << 5));
        for (0..response.copy_count) |i| {
            kernel.memory.write(tls + offset, 4, response.copy_handles[i]);
            offset = offset + 4;
        }
        for (0..response.move_count) |i| {
            kernel.memory.write(tls + offset, 4, response.move_handles[i]);
            offset = offset + 4;
        }
    }
    kernel.memory.write(tls + offset, 4, response.result);
    for (0..response.length) |i| {
        kernel.memory.write(tls + offset + 4 + i, 1, response.data[i]);
    }
}
