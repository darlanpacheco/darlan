const builtin = @import("builtin");

const is_x86_64 = builtin.target.cpu.arch == .x86_64;

pub const m68000 = if (is_x86_64)
    @import("cpu/x86_64/m68000.zig")
else
    void;

pub const z80 = if (is_x86_64)
    @import("cpu/x86_64/z80.zig")
else
    void;
