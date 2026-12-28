#include "resolve_copy.glsl"

uvec4 swap_red_blue(uvec4 pixels, uint format) {
    switch (format) {
        case COLOR_8_8_8_8:
        case COLOR_8_8_8_8_GAMMA:
            return (pixels & ~0xFF00FFu) | ((pixels & 0xFFu) << 16u) | ((pixels >> 16u) & 0xFFu);
        case COLOR_2_10_10_10:
        case COLOR_2_10_10_10_FLOAT:
        case COLOR_2_10_10_10_AS_10_10_10_10:
        case COLOR_2_10_10_10_FLOAT_AS_16_16_16_16:
            return (pixels & ~0x3FF003FFu) | ((pixels & 0x3FFu) << 20u) | ((pixels >> 20u) & 0x3FFu);
    }
    return pixels;
}

void main() {
    ResolveInfo info = resolve_info();
    ResolveDestInfo dest_info = resolve_dest_info(info.scale);
    if (gl_GlobalInvocationID.x >= info.width_div_8) {
        return;
    }

    uvec2 pixel_index = gl_GlobalInvocationID.xy << uvec2(3u, 0u);
    uint sample_index = first_sample_index(dest_info.sample_select);
#define SOURCE_ADDRESS(x) source_address(info, pixel_index + uvec2(x, 0u), sample_index, info.edram_is_depth)
    uvec4 pixels_0123;
    uvec4 pixels_4567;
#ifdef RESOLVE_FAST_1X2XMSAA
    if (info.edram_msaa_samples == MSAA_1X) {
        uint address = SOURCE_ADDRESS(0u);
        pixels_0123 = load_edram_4(address);
        pixels_4567 = load_edram_4(address + 16u);
    } else
#endif
    {
        pixels_0123.x = load_edram(SOURCE_ADDRESS(0u));
        pixels_0123.y = load_edram(SOURCE_ADDRESS(1u));
        pixels_0123.z = load_edram(SOURCE_ADDRESS(2u));
        pixels_0123.w = load_edram(SOURCE_ADDRESS(3u));
        pixels_4567.x = load_edram(SOURCE_ADDRESS(4u));
        pixels_4567.y = load_edram(SOURCE_ADDRESS(5u));
        pixels_4567.z = load_edram(SOURCE_ADDRESS(6u));
        pixels_4567.w = load_edram(SOURCE_ADDRESS(7u));
    }

    FILL_HALF_PIXEL(info, pixel_index, pixels_0123.x, pixels_0123.y, pixels_0123.z, pixels_0123.w)
    if (dest_info.swap) {
        pixels_0123 = swap_red_blue(pixels_0123, info.edram_format);
        pixels_4567 = swap_red_blue(pixels_4567, info.edram_format);
    }

    uint address = dest_address(info, dest_info, pixel_index, 2u);
    store_dest_4(address, endian_swap_32(pixels_0123, dest_info.endian));
    store_dest_4(address + 16u, endian_swap_32(pixels_4567, dest_info.endian));
}
