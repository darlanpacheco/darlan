const builtin = @import("builtin");

pub const z80 = if (builtin.target.cpu.arch == .x86_64)
    @import("cpu/x86_64/z80.zig")
else
    @compileError("no z80 for this host");
