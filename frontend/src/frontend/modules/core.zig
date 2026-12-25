const api = @import("platform");
const native = @import("native.zig");
const libretro = @import("libretro.zig");

const Kind = enum { none, native, libretro };

var kind: Kind = .none;

pub fn get_vulkan_needs(core_path: []const u8) ?api.gpu.NeedsFunction {
    const handle = api.library.open(core_path);
    return @ptrCast(api.library.find_symbol(handle, "core_get_vulkan_needs"));
}

pub fn start(window: api.api, core_path: []const u8, content_path: []const u8) void {
    const handle = api.library.open(core_path);
    const is_native = native.is_native(handle);
    api.library.close(handle);

    if (is_native) {
        kind = .native;
        native.start(window, core_path, content_path);
    } else {
        kind = .libretro;
        libretro.start(window, core_path, content_path);
    }
}

pub fn set_list(list: []const []const u8) void {
    native.list = list;
}

pub fn next(wrap: bool) bool {
    return switch (kind) {
        .native => native.next(wrap),
        else => false,
    };
}

pub fn take_edge() i32 {
    return switch (kind) {
        .native => native.take_edge(),
        else => 0,
    };
}

pub fn previous() bool {
    return switch (kind) {
        .native => native.previous(),
        else => false,
    };
}

pub fn stop() void {
    switch (kind) {
        .native => native.stop(),
        .libretro => libretro.stop(),
        .none => {},
    }
    kind = .none;
}

pub fn get_loaded() bool {
    return switch (kind) {
        .native => native.get_loaded(),
        .libretro => libretro.get_loaded(),
        .none => false,
    };
}

pub fn get_frame_time() f64 {
    return switch (kind) {
        .native => native.get_frame_time(),
        .libretro => libretro.get_frame_time(),
        .none => 1.0 / 60.0,
    };
}

pub fn run() void {
    switch (kind) {
        .native => native.run(),
        .libretro => libretro.run(),
        .none => {},
    }
}

pub fn get_frame() ?api.gpu.Frame {
    return switch (kind) {
        .native => native.get_frame(),
        .libretro => libretro.get_frame(),
        .none => null,
    };
}
