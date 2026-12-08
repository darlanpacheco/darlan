const surface = @import("vc_surface.zig");
const PixelFormat = surface.PixelFormat;

const FORMAT_COUNT: usize = surface.PIXEL_FORMAT_COUNT;
const Table = [4][FORMAT_COUNT][2]u64;

const view_class_128_bits = [_]PixelFormat{ .R32G32B32A32_FLOAT, .R32G32B32A32_UINT, .R32G32B32A32_SINT };

const view_class_96_bits = [_]PixelFormat{.R32G32B32_FLOAT};

const view_class_64_bits = [_]PixelFormat{ .R32G32_FLOAT, .R32G32_UINT, .R32G32_SINT, .R16G16B16A16_FLOAT, .R16G16B16A16_UNORM, .R16G16B16A16_SNORM, .R16G16B16A16_UINT, .R16G16B16A16_SINT };

const view_class_32_bits = [_]PixelFormat{ .R16G16_FLOAT, .B10G11R11_FLOAT, .R32_FLOAT, .A2B10G10R10_UNORM, .R16G16_UINT, .R32_UINT, .R16G16_SINT, .R32_SINT, .A8B8G8R8_UNORM, .R16G16_UNORM, .A8B8G8R8_SNORM, .R16G16_SNORM, .A8B8G8R8_SRGB, .E5B9G9R9_FLOAT, .B8G8R8A8_UNORM, .B8G8R8A8_SRGB, .A8B8G8R8_UINT, .A8B8G8R8_SINT, .A2B10G10R10_UINT };

const view_class_32_bits_no_bgr = [_]PixelFormat{ .R16G16_FLOAT, .B10G11R11_FLOAT, .R32_FLOAT, .A2B10G10R10_UNORM, .R16G16_UINT, .R32_UINT, .R16G16_SINT, .R32_SINT, .A8B8G8R8_UNORM, .R16G16_UNORM, .A8B8G8R8_SNORM, .R16G16_SNORM, .A8B8G8R8_SRGB, .E5B9G9R9_FLOAT, .A8B8G8R8_UINT, .A8B8G8R8_SINT, .A2B10G10R10_UINT };

const view_class_16_bits = [_]PixelFormat{ .R16_FLOAT, .R8G8_UINT, .R16_UINT, .R16_SINT, .R8G8_UNORM, .R16_UNORM, .R8G8_SNORM, .R16_SNORM, .R8G8_SINT };

const view_class_8_bits = [_]PixelFormat{ .R8_UINT, .R8_UNORM, .R8_SINT, .R8_SNORM };

const view_class_rgtc1_red = [_]PixelFormat{ .BC4_UNORM, .BC4_SNORM };

const view_class_rgtc2_rg = [_]PixelFormat{ .BC5_UNORM, .BC5_SNORM };

const view_class_bptc_unorm = [_]PixelFormat{ .BC7_UNORM, .BC7_SRGB };

const view_class_bptc_float = [_]PixelFormat{ .BC6H_SFLOAT, .BC6H_UFLOAT };

const view_class_astc_4x4_rgba = [_]PixelFormat{ .ASTC_2D_4X4_UNORM, .ASTC_2D_4X4_SRGB };

const view_class_astc_5x4_rgba = [_]PixelFormat{ .ASTC_2D_5X4_UNORM, .ASTC_2D_5X4_SRGB };

const view_class_astc_5x5_rgba = [_]PixelFormat{ .ASTC_2D_5X5_UNORM, .ASTC_2D_5X5_SRGB };

const view_class_astc_6x5_rgba = [_]PixelFormat{ .ASTC_2D_6X5_UNORM, .ASTC_2D_6X5_SRGB };

const view_class_astc_6x6_rgba = [_]PixelFormat{ .ASTC_2D_6X6_UNORM, .ASTC_2D_6X6_SRGB };

const view_class_astc_8x5_rgba = [_]PixelFormat{ .ASTC_2D_8X5_UNORM, .ASTC_2D_8X5_SRGB };

const view_class_astc_8x8_rgba = [_]PixelFormat{ .ASTC_2D_8X8_UNORM, .ASTC_2D_8X8_SRGB };

const view_class_astc_10x5_rgba = [_]PixelFormat{ .ASTC_2D_10X5_UNORM, .ASTC_2D_10X5_SRGB };

const view_class_astc_10x6_rgba = [_]PixelFormat{ .ASTC_2D_10X6_UNORM, .ASTC_2D_10X6_SRGB };

const view_class_astc_10x8_rgba = [_]PixelFormat{ .ASTC_2D_10X8_UNORM, .ASTC_2D_10X8_SRGB };

const view_class_astc_10x10_rgba = [_]PixelFormat{ .ASTC_2D_10X10_UNORM, .ASTC_2D_10X10_SRGB };

const view_class_astc_12x10_rgba = [_]PixelFormat{ .ASTC_2D_12X10_UNORM, .ASTC_2D_12X10_SRGB };

const view_class_astc_12x12_rgba = [_]PixelFormat{ .ASTC_2D_12X12_UNORM, .ASTC_2D_12X12_SRGB };

const copy_class_128_bits = [_]PixelFormat{ .R32G32B32A32_UINT, .R32G32B32A32_FLOAT, .R32G32B32A32_SINT, .BC2_UNORM, .BC2_SRGB, .BC3_UNORM, .BC3_SRGB, .BC5_UNORM, .BC5_SNORM, .BC7_UNORM, .BC7_SRGB, .BC6H_SFLOAT, .BC6H_UFLOAT };

const copy_class_64_bits = [_]PixelFormat{ .R16G16B16A16_FLOAT, .R16G16B16A16_UINT, .R16G16B16A16_UNORM, .R16G16B16A16_SNORM, .R16G16B16A16_SINT, .R32G32_UINT, .R32G32_FLOAT, .R32G32_SINT, .BC1_RGBA_UNORM, .BC1_RGBA_SRGB };

const TABLE_NATIVE_BGR_VIEW: usize = 0;
const TABLE_NON_NATIVE_BGR_VIEW: usize = 1;
const TABLE_NATIVE_BGR_COPY: usize = 2;
const TABLE_NON_NATIVE_BGR_COPY: usize = 3;

var tables: Table = @splat(@splat(.{ 0, 0 }));
var tables_ready: bool = false;

fn enable_index(table: usize, format_a: usize, format_b: usize) void {
    tables[table][format_a][format_b / 64] = tables[table][format_a][format_b / 64] | (@as(u64, 1) << @intCast(format_b % 64));
    tables[table][format_b][format_a / 64] = tables[table][format_b][format_a / 64] | (@as(u64, 1) << @intCast(format_a % 64));
}

fn enable_range(table: usize, range: []const PixelFormat) void {
    for (0..range.len) |a| {
        for (a..range.len) |b| {
            enable_index(table, @backingInt(range[a]), @backingInt(range[b]));
        }
    }
}

fn make_view_table(table: usize) void {
    for (0..FORMAT_COUNT) |i| {
        enable_index(table, i, i);
    }
    enable_range(table, &view_class_128_bits);
    enable_range(table, &view_class_96_bits);
    enable_range(table, &view_class_64_bits);
    enable_range(table, &view_class_16_bits);
    enable_range(table, &view_class_8_bits);
    enable_range(table, &view_class_rgtc1_red);
    enable_range(table, &view_class_rgtc2_rg);
    enable_range(table, &view_class_bptc_unorm);
    enable_range(table, &view_class_bptc_float);
    enable_range(table, &view_class_astc_4x4_rgba);
    enable_range(table, &view_class_astc_5x4_rgba);
    enable_range(table, &view_class_astc_5x5_rgba);
    enable_range(table, &view_class_astc_6x5_rgba);
    enable_range(table, &view_class_astc_6x6_rgba);
    enable_range(table, &view_class_astc_8x5_rgba);
    enable_range(table, &view_class_astc_8x8_rgba);
    enable_range(table, &view_class_astc_10x5_rgba);
    enable_range(table, &view_class_astc_10x6_rgba);
    enable_range(table, &view_class_astc_10x8_rgba);
    enable_range(table, &view_class_astc_10x10_rgba);
    enable_range(table, &view_class_astc_12x10_rgba);
    enable_range(table, &view_class_astc_12x12_rgba);
}

fn make_copy_table(table: usize) void {
    make_view_table(table);
    enable_range(table, &copy_class_128_bits);
    enable_range(table, &copy_class_64_bits);
}

fn ensure_tables() void {
    if (tables_ready) {
        return;
    }
    make_view_table(TABLE_NATIVE_BGR_VIEW);
    enable_range(TABLE_NATIVE_BGR_VIEW, &view_class_32_bits);
    make_view_table(TABLE_NON_NATIVE_BGR_VIEW);
    enable_range(TABLE_NON_NATIVE_BGR_VIEW, &view_class_32_bits_no_bgr);
    make_copy_table(TABLE_NATIVE_BGR_COPY);
    enable_range(TABLE_NATIVE_BGR_COPY, &view_class_32_bits);
    make_copy_table(TABLE_NON_NATIVE_BGR_COPY);
    enable_range(TABLE_NON_NATIVE_BGR_COPY, &view_class_32_bits);
    tables_ready = true;
}

fn is_supported(table: usize, format_a: PixelFormat, format_b: PixelFormat) bool {
    const a: usize = @backingInt(format_a);
    const b: usize = @backingInt(format_b);
    return ((tables[table][a][b / 64] >> @intCast(b % 64)) & 1) != 0;
}

pub fn is_view_compatible(format_a: PixelFormat, format_b: PixelFormat, broken_views: bool, native_bgr: bool) bool {
    if (format_a == format_b) {
        return true;
    }
    if (broken_views) {
        return false;
    }
    ensure_tables();
    return is_supported(if (native_bgr) TABLE_NATIVE_BGR_VIEW else TABLE_NON_NATIVE_BGR_VIEW, format_a, format_b);
}

pub fn is_copy_compatible(format_a: PixelFormat, format_b: PixelFormat, native_bgr: bool) bool {
    if (format_a == format_b) {
        return true;
    }
    ensure_tables();
    return is_supported(if (native_bgr) TABLE_NATIVE_BGR_COPY else TABLE_NON_NATIVE_BGR_COPY, format_a, format_b);
}
