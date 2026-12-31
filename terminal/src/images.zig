const std = @import("std");
const c = @import("c");
const webp = @import("webp");
const gif = @import("gif.zig");
const Term = @import("term.zig").Term;

pub const Image = struct {
    id: u32,
    number: u32,
    serial: u64,
    width: u32,
    height: u32,
    pixels: []u8,
    delays: []u32 = &.{},
    started: u64 = 0,

    pub fn frameBytes(image: *const Image) []const u8 {
        const size = @as(usize, image.width) * image.height * 4;
        return image.pixels[image.frameAt(milliseconds()).index * size ..][0..size];
    }

    pub fn frameAt(image: *const Image, now: u64) gif.Frame {
        if (image.delays.len < 2) return .{ .index = 0, .remaining = 0 };
        return gif.frameAt(image.delays, now -| image.started);
    }

    pub fn free(image: Image, gpa: std.mem.Allocator) void {
        gpa.free(image.pixels);
        gpa.free(image.delays);
    }
};

pub fn milliseconds() u64 {
    var time: c.struct_timespec = undefined;
    _ = c.clock_gettime(c.CLOCK_MONOTONIC, &time);
    return @as(u64, @intCast(time.tv_sec)) * 1000 + @as(u64, @intCast(time.tv_nsec)) / 1_000_000;
}

pub const Placement = struct {
    image: u64,
    id: u32,
    alternate: bool,
    line: u64,
    col: u32,
    offset_x: u32,
    offset_y: u32,
    source: [4]u32,
    width: u32,
    height: u32,
    rows: u32,
    z: i32,
};

const Command = struct {
    action: u8 = 't',
    format: u32 = 32,
    medium: u8 = 'd',
    compression: u8 = 0,
    delete: u8 = 'a',
    width: u32 = 0,
    height: u32 = 0,
    size: u32 = 0,
    offset: u32 = 0,
    id: u32 = 0,
    number: u32 = 0,
    placement: u32 = 0,
    more: u32 = 0,
    quiet: u32 = 0,
    cols: u32 = 0,
    rows: u32 = 0,
    x: u32 = 0,
    y: u32 = 0,
    w: u32 = 0,
    h: u32 = 0,
    offset_x: u32 = 0,
    offset_y: u32 = 0,
    stay: u32 = 0,
    z: i32 = 0,
};

const max_bytes = 320 * 1024 * 1024;
const max_side = 10_000;

pub const Store = struct {
    gpa: std.mem.Allocator,
    list: std.ArrayList(Image) = .empty,
    placements: std.ArrayList(Placement) = .empty,
    pending: ?Command = null,
    payload: std.ArrayList(u8) = .empty,
    next_serial: u64 = 1,
    bytes: usize = 0,

    pub fn deinit(s: *Store) void {
        s.clear();
        s.list.deinit(s.gpa);
        s.placements.deinit(s.gpa);
        s.payload.deinit(s.gpa);
    }

    pub fn clear(s: *Store) void {
        for (s.list.items) |image| image.free(s.gpa);
        s.list.clearRetainingCapacity();
        s.placements.clearRetainingCapacity();
        s.bytes = 0;
    }

    pub fn find(s: *Store, serial: u64) ?*Image {
        for (s.list.items) |*image| if (image.serial == serial) return image;
        return null;
    }

    fn remove(s: *Store, index: usize) void {
        const image = s.list.orderedRemove(index);
        var i = s.placements.items.len;
        while (i > 0) {
            i -= 1;
            if (s.placements.items[i].image == image.serial) _ = s.placements.orderedRemove(i);
        }
        s.bytes -= image.pixels.len;
        image.free(s.gpa);
    }

    pub fn eraseRows(s: *Store, alternate: bool, from: u64, to: u64) void {
        var i = s.placements.items.len;
        while (i > 0) {
            i -= 1;
            const p = s.placements.items[i];
            if (p.alternate == alternate and p.line < to and p.line +| p.rows > from) _ = s.placements.orderedRemove(i);
        }
    }

    pub fn scroll(s: *Store, alternate: bool, top: u64, bottom: u64, delta: i2) void {
        var i = s.placements.items.len;
        while (i > 0) {
            i -= 1;
            const p = &s.placements.items[i];
            if (p.alternate != alternate or p.line < top or p.line > bottom) continue;
            if ((delta < 0 and p.line == top) or (delta > 0 and p.line == bottom)) {
                _ = s.placements.orderedRemove(i);
            } else p.line = if (delta < 0) p.line - 1 else p.line + 1;
        }
    }

    pub fn forgetBefore(s: *Store, line: u64) void {
        var i = s.placements.items.len;
        while (i > 0) {
            i -= 1;
            const p = s.placements.items[i];
            if (!p.alternate and p.line + p.rows <= line) _ = s.placements.orderedRemove(i);
        }
    }
};

fn parse(control: []const u8) Command {
    var command_: Command = .{};
    var parts = std.mem.splitScalar(u8, control, ',');
    while (parts.next()) |part| {
        if (part.len < 3 or part[1] != '=') continue;
        const value = part[2..];
        const number = std.fmt.parseInt(u32, value, 10) catch 0;
        switch (part[0]) {
            'a' => command_.action = value[0],
            'f' => command_.format = number,
            't' => command_.medium = value[0],
            'o' => command_.compression = value[0],
            'd' => command_.delete = value[0],
            's' => command_.width = number,
            'v' => command_.height = number,
            'S' => command_.size = number,
            'O' => command_.offset = number,
            'i' => command_.id = number,
            'I' => command_.number = number,
            'p' => command_.placement = number,
            'm' => command_.more = number,
            'q' => command_.quiet = number,
            'c' => command_.cols = number,
            'r' => command_.rows = number,
            'x' => command_.x = number,
            'y' => command_.y = number,
            'w' => command_.w = number,
            'h' => command_.h = number,
            'X' => command_.offset_x = number,
            'Y' => command_.offset_y = number,
            'C' => command_.stay = number,
            'z' => command_.z = std.fmt.parseInt(i32, value, 10) catch 0,
            else => {},
        }
    }
    return command_;
}

pub fn command(t: *Term, data: []const u8) !void {
    const s = &t.images;
    const split = std.mem.indexOfScalar(u8, data, ';') orelse data.len;
    const cmd = parse(data[0..split]);
    const payload = if (split < data.len) data[split + 1 ..] else "";

    if (s.pending) |first| {
        if (cmd.action != 'd') {
            if (s.payload.items.len + payload.len > max_bytes) {
                s.pending = null;
                return;
            }
            try s.payload.appendSlice(s.gpa, payload);
            if (cmd.more == 1) return;
            var whole = first;
            whole.more = 0;
            s.pending = null;
            defer s.payload.clearAndFree(s.gpa);
            return run(t, whole, s.payload.items);
        }
        s.pending = null;
        s.payload.clearAndFree(s.gpa);
    }
    if (cmd.more == 1) {
        s.pending = cmd;
        s.payload.clearRetainingCapacity();
        try s.payload.appendSlice(s.gpa, payload);
        return;
    }
    return run(t, cmd, payload);
}

fn answer(t: *Term, cmd: Command, id: u32, message: []const u8) !void {
    const ok = std.mem.eql(u8, message, "OK");
    if ((cmd.id == 0 and cmd.number == 0) or cmd.quiet >= 2 or (ok and cmd.quiet == 1)) return;
    try t.reply.print(t.gpa, "\x1b_Gi={d}", .{id});
    if (cmd.number != 0) try t.reply.print(t.gpa, ",I={d}", .{cmd.number});
    if (cmd.placement != 0) try t.reply.print(t.gpa, ",p={d}", .{cmd.placement});
    try t.reply.print(t.gpa, ";{s}\x1b\\", .{message});
}

fn run(t: *Term, cmd: Command, payload: []const u8) !void {
    const s = &t.images;
    switch (cmd.action) {
        't', 'T', 'q' => {
            const image = load(s, cmd, payload) catch |err| {
                return answer(t, cmd, cmd.id, if (err == error.NoFile) "ENOENT:cannot read" else "EINVAL:bad image data");
            };
            if (cmd.action == 'q') {
                image.free(s.gpa);
                return answer(t, cmd, cmd.id, "OK");
            }
            var stored = image;
            if (stored.id != 0) {
                var i = s.list.items.len;
                while (i > 0) {
                    i -= 1;
                    if (s.list.items[i].id == stored.id) s.remove(i);
                }
            } else if (cmd.number != 0) stored.id = @intCast(0x8000_0000 | stored.serial);
            while (s.bytes + stored.pixels.len > max_bytes and s.list.items.len > 0) s.remove(0);
            try s.list.append(s.gpa, stored);
            s.bytes += stored.pixels.len;
            if (cmd.action == 'T') try place(t, cmd, stored);
            try answer(t, cmd, stored.id, "OK");
        },
        'p' => {
            var i = s.list.items.len;
            while (i > 0) {
                i -= 1;
                const image = s.list.items[i];
                if ((cmd.id != 0 and image.id == cmd.id) or (cmd.id == 0 and cmd.number != 0 and image.number == cmd.number)) {
                    try place(t, cmd, image);
                    return answer(t, cmd, image.id, "OK");
                }
            }
            try answer(t, cmd, cmd.id, "ENOENT:no such image");
        },
        'd' => delete(t, cmd),
        else => try answer(t, cmd, cmd.id, "EINVAL:unsupported action"),
    }
}

fn delete(t: *Term, cmd: Command) void {
    const s = &t.images;
    const free = std.ascii.isUpper(cmd.delete);
    var i = s.placements.items.len;
    while (i > 0) {
        i -= 1;
        const p = s.placements.items[i];
        const image = s.find(p.image) orelse continue;
        const match = switch (std.ascii.toLower(cmd.delete)) {
            'a' => p.alternate == t.on_alternate,
            'i' => image.id == cmd.id and (cmd.placement == 0 or p.id == cmd.placement),
            'n' => image.number == cmd.number and (cmd.placement == 0 or p.id == cmd.placement),
            else => false,
        };
        if (match) _ = s.placements.orderedRemove(i);
    }
    if (!free) return;
    var j = s.list.items.len;
    while (j > 0) {
        j -= 1;
        const image = s.list.items[j];
        const wanted = switch (cmd.delete) {
            'A' => true,
            'I' => image.id == cmd.id,
            'N' => image.number == cmd.number,
            else => false,
        };
        if (!wanted) continue;
        for (s.placements.items) |p| {
            if (p.image == image.serial) break;
        } else s.remove(j);
    }
}

fn place(t: *Term, cmd: Command, image: Image) !void {
    const s = &t.images;
    const x = @min(cmd.x, image.width - 1);
    const y = @min(cmd.y, image.height - 1);
    const w = if (cmd.w == 0) image.width - x else @min(cmd.w, image.width - x);
    const h = if (cmd.h == 0) image.height - y else @min(cmd.h, image.height - y);
    const cw: u64 = t.cell_w;
    const ch: u64 = t.cell_h;
    var width: u64 = w;
    var height: u64 = h;
    if (cmd.cols != 0 and cmd.rows != 0) {
        width = cmd.cols * cw;
        height = cmd.rows * ch;
    } else if (cmd.cols != 0) {
        width = cmd.cols * cw;
        height = width * h / w;
    } else if (cmd.rows != 0) {
        height = cmd.rows * ch;
        width = height * w / h;
    }
    width = std.math.clamp(width, 1, 1 << 16);
    height = std.math.clamp(height, 1, 1 << 16);
    const rows: u32 = @intCast((height + cmd.offset_y + ch - 1) / ch);
    const cols: usize = @intCast((width + cmd.offset_x + cw - 1) / cw);
    const screen = t.screen();

    if (cmd.placement != 0) {
        var i = s.placements.items.len;
        while (i > 0) {
            i -= 1;
            const p = s.placements.items[i];
            if (p.image == image.serial and p.id == cmd.placement) _ = s.placements.orderedRemove(i);
        }
    }
    try s.placements.append(s.gpa, .{
        .image = image.serial,
        .id = cmd.placement,
        .alternate = t.on_alternate,
        .line = t.base() + screen.cursor.y,
        .col = @intCast(screen.cursor.x),
        .offset_x = @min(cmd.offset_x, @as(u32, @intCast(cw - 1))),
        .offset_y = @min(cmd.offset_y, @as(u32, @intCast(ch - 1))),
        .source = .{ x, y, w, h },
        .width = @intCast(width),
        .height = @intCast(height),
        .rows = rows,
        .z = cmd.z,
    });
    if (cmd.stay != 1) {
        const column = screen.cursor.x + cols;
        for (1..@min(rows, t.rows * 4)) |_| try t.lineFeed();
        t.screen().cursor.x = @min(column, t.cols - 1);
    }
}

fn load(s: *Store, cmd: Command, payload: []const u8) !Image {
    const gpa = s.gpa;
    const decoder = std.base64.standard_no_pad.Decoder;
    const encoded = std.mem.trimEnd(u8, payload, "=");
    const buffer = try gpa.alloc(u8, try decoder.calcSizeForSlice(encoded));
    defer gpa.free(buffer);
    try decoder.decode(buffer, encoded);
    var data: []const u8 = buffer;

    var file: ?[]u8 = null;
    defer if (file) |bytes| gpa.free(bytes);
    if (cmd.medium != 'd') {
        file = readMedium(gpa, cmd, data) catch return error.NoFile;
        data = file.?;
    }

    var inflated: std.Io.Writer.Allocating = .init(gpa);
    defer inflated.deinit();
    if (cmd.compression == 'z') {
        var input: std.Io.Reader = .fixed(data);
        const window = try gpa.alloc(u8, std.compress.flate.max_window_len);
        defer gpa.free(window);
        var stream: std.compress.flate.Decompress = .init(&input, .zlib, window);
        _ = try stream.reader.streamRemaining(&inflated.writer);
        data = inflated.written();
    }

    if (cmd.format == 100) {
        if (try gif.decode(gpa, data, max_bytes, max_side)) |animation| {
            const serial = s.next_serial;
            s.next_serial += 1;
            return .{ .id = cmd.id, .number = cmd.number, .serial = serial, .width = animation.width, .height = animation.height, .pixels = animation.pixels, .delays = animation.delays, .started = milliseconds() };
        }
    }

    var width = cmd.width;
    var height = cmd.height;
    var pixels: []u8 = undefined;
    if (cmd.format == 100 and data.len > 12 and std.mem.eql(u8, data[0..4], "RIFF") and std.mem.eql(u8, data[8..12], "WEBP")) {
        const picture = webp.decode(data) orelse return error.BadImage;
        defer std.heap.page_allocator.free(picture.pixels);
        if (picture.width == 0 or picture.height == 0 or picture.width > max_side or picture.height > max_side) return error.BadImage;
        width = @intCast(picture.width);
        height = @intCast(picture.height);
        pixels = try gpa.dupe(u8, std.mem.sliceAsBytes(picture.pixels));
        var alpha: usize = 3;
        while (alpha < pixels.len) : (alpha += 4) pixels[alpha] = 255;
    } else if (cmd.format == 100) {
        const surface = c.plutovg_surface_load_from_image_data(data.ptr, @intCast(data.len)) orelse return error.BadImage;
        defer c.plutovg_surface_destroy(surface);
        width = @intCast(c.plutovg_surface_get_width(surface));
        height = @intCast(c.plutovg_surface_get_height(surface));
        if (width == 0 or height == 0 or width > max_side or height > max_side) return error.BadImage;
        const stride: usize = @intCast(c.plutovg_surface_get_stride(surface));
        const source = c.plutovg_surface_get_data(surface);
        pixels = try gpa.alloc(u8, @as(usize, width) * height * 4);
        for (0..height) |row| @memcpy(pixels[row * width * 4 ..][0 .. width * 4], source[row * stride ..][0 .. width * 4]);
    } else {
        const channels: usize = if (cmd.format == 24) 3 else if (cmd.format == 32) 4 else return error.BadImage;
        if (width == 0 or height == 0 or width > max_side or height > max_side) return error.BadImage;
        const count = @as(usize, width) * height;
        if (data.len < count * channels) return error.BadImage;
        pixels = try gpa.alloc(u8, count * 4);
        for (0..count) |i| {
            const in = data[i * channels ..];
            const a: u32 = if (channels == 4) in[3] else 255;
            pixels[i * 4 + 0] = @intCast(in[2] * a / 255);
            pixels[i * 4 + 1] = @intCast(in[1] * a / 255);
            pixels[i * 4 + 2] = @intCast(in[0] * a / 255);
            pixels[i * 4 + 3] = @intCast(a);
        }
    }
    const serial = s.next_serial;
    s.next_serial += 1;
    return .{ .id = cmd.id, .number = cmd.number, .serial = serial, .width = width, .height = height, .pixels = pixels };
}

fn readMedium(gpa: std.mem.Allocator, cmd: Command, name: []const u8) ![]u8 {
    var path_buffer: [4096]u8 = undefined;
    const prefix: []const u8 = if (cmd.medium == 's') "/dev/shm/" else "";
    const clean = if (cmd.medium == 's') std.mem.trimStart(u8, name, "/") else name;
    if (cmd.medium == 's' and std.mem.indexOfScalar(u8, clean, '/') != null) return error.NoFile;
    const path = try std.fmt.bufPrintSentinel(&path_buffer, "{s}{s}", .{ prefix, clean }, 0);
    const fd = c.open(path.ptr, c.O_RDONLY | c.O_NONBLOCK | c.O_CLOEXEC);
    if (fd < 0) return error.NoFile;
    defer _ = c.close(fd);
    var info: c.struct_stat = undefined;
    if (c.fstat(fd, &info) != 0 or (info.st_mode & c.S_IFMT) != c.S_IFREG) return error.NoFile;
    const size: usize = @intCast(info.st_size);
    if (cmd.offset > size) return error.NoFile;
    const length = if (cmd.size != 0) @min(cmd.size, size - cmd.offset) else size - cmd.offset;
    if (length > max_bytes) return error.NoFile;
    const bytes = try gpa.alloc(u8, length);
    errdefer gpa.free(bytes);
    var done: usize = 0;
    while (done < length) {
        const n = c.pread(fd, bytes.ptr + done, length - done, @intCast(cmd.offset + done));
        if (n <= 0) return error.NoFile;
        done += @intCast(n);
    }
    const temporary = cmd.medium == 't' and std.mem.indexOf(u8, clean, "tty-graphics-protocol") != null and
        (std.mem.startsWith(u8, clean, "/tmp/") or std.mem.startsWith(u8, clean, "/dev/shm/"));
    if (temporary or cmd.medium == 's') _ = c.unlink(path.ptr);
    return bytes;
}
