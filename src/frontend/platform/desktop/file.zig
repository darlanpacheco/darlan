const std = @import("std");
const api = @import("platform");
const stdio = api.global.stdio;
const system = api.global.system;

pub fn exists(path: []const u8) bool {
    var path_buffer: [1024]u8 = undefined;
    const c_path = api.global.c_string(&path_buffer, path);

    const handle = stdio.fopen(c_path.ptr, "rb");
    if (handle == null) {
        return false;
    }

    _ = stdio.fclose(handle);
    return true;
}

pub fn read(path: []const u8) []u8 {
    var path_buffer: [1024]u8 = undefined;
    const c_path = api.global.c_string(&path_buffer, path);

    const handle = stdio.fopen(c_path.ptr, "rb");
    if (handle == null) {
        api.global.print(path);
        @panic("file read error");
    }
    defer _ = stdio.fclose(handle);

    _ = stdio.fseek(handle, 0, stdio.SEEK_END);
    const size: usize = @intCast(stdio.ftell(handle));
    _ = stdio.fseek(handle, 0, stdio.SEEK_SET);

    const data = if (std.heap.page_allocator.alloc(u8, size)) |unwrapped| unwrapped else |_| @panic("file memory error");

    if (stdio.fread(data.ptr, 1, size, handle) != size) {
        @panic("file read error");
    }

    return data;
}
pub fn free(data: []u8) void {
    std.heap.page_allocator.free(data);
}

pub fn write(path: []const u8, data: []const u8) void {
    var path_buffer: [1024]u8 = undefined;
    const c_path = api.global.c_string(&path_buffer, path);

    const handle = stdio.fopen(c_path.ptr, "wb");
    if (handle == null) {
        api.global.print(path);
        @panic("file write error");
    }
    defer _ = stdio.fclose(handle);

    if (stdio.fwrite(data.ptr, 1, data.len, handle) != data.len) {
        @panic("file write error");
    }
}

pub fn make_directory(path: []const u8) void {
    var path_buffer: [1024]u8 = undefined;
    const c_path = api.global.c_string(&path_buffer, path);

    _ = system.mkdir(c_path.ptr, 0o755);
}

pub fn get_home() []const u8 {
    const home = system.getenv("HOME");

    if (home == null) {
        @panic("home directory error");
    }

    return std.mem.span(home);
}
