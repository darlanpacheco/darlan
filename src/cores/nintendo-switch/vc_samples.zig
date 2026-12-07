const texture = @import("vc_texture.zig");

pub fn samples_log2(num_samples_value: u32) [2]u32 {
    switch (num_samples_value) {
        1 => return .{ 0, 0 },
        2 => return .{ 1, 0 },
        4 => return .{ 1, 1 },
        8 => return .{ 2, 1 },
        16 => return .{ 2, 2 },
        else => @panic("sample count error"),
    }
}

pub fn num_samples(mode: texture.MsaaMode) u32 {
    switch (mode) {
        .msaa_1x1 => return 1,
        .msaa_2x1, .msaa_2x1_d3d => return 2,
        .msaa_2x2, .msaa_2x2_vc4, .msaa_2x2_vc12 => return 4,
        .msaa_4x2, .msaa_4x2_d3d, .msaa_4x2_vc8, .msaa_4x2_vc24 => return 8,
        .msaa_4x4 => return 16,
        else => @panic("msaa mode error"),
    }
}

pub fn num_samples_x(mode: texture.MsaaMode) u32 {
    switch (mode) {
        .msaa_1x1 => return 1,
        .msaa_2x1, .msaa_2x1_d3d, .msaa_2x2, .msaa_2x2_vc4, .msaa_2x2_vc12 => return 2,
        .msaa_4x2, .msaa_4x2_d3d, .msaa_4x2_vc8, .msaa_4x2_vc24, .msaa_4x4 => return 4,
        else => @panic("msaa mode error"),
    }
}

pub fn num_samples_y(mode: texture.MsaaMode) u32 {
    switch (mode) {
        .msaa_1x1, .msaa_2x1, .msaa_2x1_d3d => return 1,
        .msaa_2x2, .msaa_2x2_vc4, .msaa_2x2_vc12, .msaa_4x2, .msaa_4x2_d3d, .msaa_4x2_vc8, .msaa_4x2_vc24 => return 2,
        .msaa_4x4 => return 4,
        else => @panic("msaa mode error"),
    }
}
