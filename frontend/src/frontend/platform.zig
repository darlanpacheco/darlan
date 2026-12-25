const builtin = @import("builtin");

const is_desktop = builtin.target.os.tag == .linux or builtin.target.os.tag == .windows;

pub const api = if (is_desktop)
    @import("platform/desktop/global.zig").api
else
    void;

pub const global = if (is_desktop)
    @import("platform/desktop/global.zig")
else
    void;

pub const window = if (is_desktop)
    @import("platform/desktop/window.zig")
else
    void;

pub const gpu = if (is_desktop)
    @import("platform/desktop/gpu.zig")
else
    void;

pub const effects = if (is_desktop)
    @import("platform/desktop/effects.zig")
else
    void;

pub const audio = if (is_desktop)
    @import("platform/desktop/audio.zig")
else
    void;

pub const input = if (is_desktop)
    @import("platform/desktop/input.zig")
else
    void;

pub const library = if (is_desktop)
    @import("platform/desktop/library.zig")
else
    void;

pub const file = if (is_desktop)
    @import("platform/desktop/file.zig")
else
    void;
