const std = @import("std");
const builtin = @import("builtin");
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
pub fn map(path: []const u8) []u8 {
    if (builtin.os.tag == .windows) {
        return read(path);
    }

    var path_buffer: [1024]u8 = undefined;
    const c_path = api.global.c_string(&path_buffer, path);

    const descriptor = system.open(c_path.ptr, system.O_RDONLY);
    if (descriptor < 0) {
        api.global.print(path);
        @panic("file read error");
    }
    defer _ = system.close(descriptor);

    const size: usize = @intCast(system.lseek(descriptor, 0, system.SEEK_END));
    if (size == 0) {
        return &.{};
    }

    const found = system.mmap(null, size, system.PROT_READ | system.PROT_WRITE, system.MAP_PRIVATE, descriptor, 0);
    if (@intFromPtr(found) == ~@as(usize, 0)) {
        @panic("file memory error");
    }

    return @as([*]u8, @ptrCast(found))[0..size];
}

pub fn unmap(data: []u8) void {
    if (builtin.os.tag == .windows) {
        free(data);
        return;
    }

    if (data.len > 0) {
        _ = system.munmap(data.ptr, data.len);
    }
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

pub fn rename(from: []const u8, to: []const u8) void {
    var from_buffer: [1024]u8 = undefined;
    var to_buffer: [1024]u8 = undefined;
    const c_from = api.global.c_string(&from_buffer, from);
    const c_to = api.global.c_string(&to_buffer, to);

    if (builtin.os.tag == .windows) {
        _ = stdio.remove(c_to.ptr);
    }
    if (stdio.rename(c_from.ptr, c_to.ptr) != 0) {
        api.global.print(to);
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
