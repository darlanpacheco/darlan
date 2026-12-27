// The save state of a core: every variable of the machine, in the order the core walks them.
const std = @import("std");

pub const Blob = extern struct {
    data: [*]const u8,
    size: usize,
};

const Mode = enum { measure, save, load };

// Only types whose bytes mean the same in another run: no pointers.
fn plain(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .int, .float, .bool, .@"enum", .void => true,
        .array => |array| plain(array.child),
        .vector => |vector| plain(vector.child),
        .optional => |optional| plain(optional.child),
        .@"struct" => |info| {
            inline for (info.field_types) |Field| {
                if (!plain(Field)) {
                    return false;
                }
            }
            return true;
        },
        else => false,
    };
}

pub const Stream = struct {
    mode: Mode,
    bytes: []u8 = &.{},
    at: usize = 0,
    layout: u64 = 0,

    pub fn slice(self: *Stream, memory: []u8) void {
        self.layout = self.layout *% 1099511628211 +% memory.len;
        switch (self.mode) {
            .measure => {},
            .save => @memcpy(self.bytes[self.at..][0..memory.len], memory),
            .load => @memcpy(memory, self.bytes[self.at..][0..memory.len]),
        }
        self.at += memory.len;
    }

    pub fn fields(self: *Stream, targets: anytype) void {
        inline for (targets) |target| {
            self.value(target);
        }
    }

    // Every field of a struct but the named ones, which the core rebuilds itself.
    pub fn fields_except(self: *Stream, target: anytype, comptime skipped: []const []const u8) void {
        inline for (@typeInfo(@TypeOf(target.*)).@"struct".field_names) |name| {
            comptime var kept = true;
            inline for (skipped) |other| {
                if (comptime std.mem.eql(u8, name, other)) {
                    kept = false;
                }
            }
            if (kept) {
                self.value(&@field(target, name));
            }
        }
    }

    // Function pointers are the wiring of the machine and stay as they are; any other pointer is an error.
    fn value(self: *Stream, target: anytype) void {
        const T = @TypeOf(target.*);
        if (comptime plain(T)) {
            self.slice(std.mem.asBytes(target));
            return;
        }
        switch (@typeInfo(T)) {
            .@"struct" => |info| {
                inline for (info.field_names) |name| {
                    self.value(&@field(target, name));
                }
            },
            .array => {
                for (target) |*element| {
                    self.value(element);
                }
            },
            .pointer => |pointer_info| {
                if (@typeInfo(pointer_info.child) != .@"fn") {
                    @compileError("state holds a pointer: " ++ @typeName(T));
                }
            },
            .optional => |optional| {
                if (@typeInfo(optional.child) != .pointer or @typeInfo(@typeInfo(optional.child).pointer.child) != .@"fn") {
                    @compileError("state holds a pointer: " ++ @typeName(T));
                }
            },
            else => @compileError("state cannot hold: " ++ @typeName(T)),
        }
    }

    // A pointer into one of the given memories is stored as which memory and where in it.
    pub fn pointer(self: *Stream, target: anytype, regions: []const []const u8) void {
        const optional = @typeInfo(@TypeOf(target.*)) == .optional;
        var code: u64 = 0;
        if (self.mode == .save) {
            const address: usize = if (optional) (if (target.*) |found| @intFromPtr(found) else 0) else @intFromPtr(target.*);
            for (regions, 1..) |region, number| {
                const start = @intFromPtr(region.ptr);
                if (address >= start and address < start + region.len) {
                    code = (@as(u64, number) << 40) | (address - start);
                }
            }
        }
        self.slice(std.mem.asBytes(&code));
        if (self.mode != .load) {
            return;
        }
        if (code == 0) {
            if (optional) {
                target.* = null;
            }
            return;
        }
        const region = regions[@intCast((code >> 40) - 1)];
        target.* = @ptrFromInt(@intFromPtr(region.ptr) + @as(usize, @intCast(code & 0xFFFFFFFFFF)));
    }
};

fn Exports(comptime walk: fn (*Stream) void) type {
    return struct {
        var buffer: []u8 = &.{};

        fn measure() Stream {
            var stream: Stream = .{ .mode = .measure };
            walk(&stream);
            return stream;
        }

        fn get(target: *Blob) callconv(.c) void {
            const measured = measure();
            const size = measured.at + 8;
            if (buffer.len != size) {
                if (buffer.len > 0) {
                    std.heap.page_allocator.free(buffer);
                }
                buffer = std.heap.page_allocator.alloc(u8, size) catch @panic("state memory error");
            }
            std.mem.writeInt(u64, buffer[0..8], measured.layout, .little);
            var stream: Stream = .{ .mode = .save, .bytes = buffer[8..] };
            walk(&stream);
            target.* = .{ .data = buffer.ptr, .size = size };
        }

        fn set(data: [*]const u8, size: usize) callconv(.c) bool {
            const measured = measure();
            if (size != measured.at + 8 or std.mem.readInt(u64, data[0..8], .little) != measured.layout) {
                return false;
            }
            var stream: Stream = .{ .mode = .load, .bytes = @constCast(data[8..size]) };
            walk(&stream);
            return true;
        }
    };
}

pub fn declare(comptime walk: fn (*Stream) void) void {
    const exports = Exports(walk);
    @export(&exports.get, .{ .name = "core_get_state" });
    @export(&exports.set, .{ .name = "core_set_state" });
}
