const std = @import("std");
const api = @import("platform");
const system = api.global.system;

pub const Library = *anyopaque;

pub fn open(path: []const u8) Library {
    var path_buffer: [1024]u8 = undefined;
    const c_path = api.global.c_string(&path_buffer, path);

    const handle = system.dlopen(c_path.ptr, system.RTLD_NOW | system.RTLD_LOCAL);

    if (handle) |opened| {
        return opened;
    }

    const message = system.dlerror();
    if (message != null) {
        api.global.print(std.mem.span(message));
    }

    @panic("core library error");
}
pub fn close(handle: Library) void {
    _ = system.dlclose(handle);
}

pub fn get_symbol(handle: Library, name: []const u8) *anyopaque {
    var name_buffer: [256]u8 = undefined;
    const c_name = api.global.c_string(&name_buffer, name);

    const symbol = system.dlsym(handle, c_name.ptr);

    if (symbol) |found| {
        return found;
    }

    api.global.print(name);
    @panic("core symbol error");
}

pub fn find_symbol(handle: Library, name: []const u8) ?*anyopaque {
    var name_buffer: [256]u8 = undefined;
    const c_name = api.global.c_string(&name_buffer, name);

    return system.dlsym(handle, c_name.ptr);
}
