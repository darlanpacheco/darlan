#include "resolve_copy.glsl"

uvec4 swap_red_blue(uvec4 pixels) {
    return (pixels & ~0xFFFFu) | (pixels.yxwz & 0xFFFFu);
}

void main() {
    ResolveInfo info = resolve_info();
    ResolveDestInfo dest_info = resolve_dest_info(info.scale);
    uvec2 pixel_index = gl_GlobalInvocationID.xy << uvec2(2u, 0u);
    if (pixel_index.x >= info.width_div_8 << 3u) {
        return;
    }

    uint sample_index = first_sample_index(dest_info.sample_select);
#define SOURCE_ADDRESS(x) source_address(info, pixel_index + uvec2(x, 0u), sample_index, info.edram_is_depth)
    uvec4 pixels_01;
    uvec4 pixels_23;
#ifdef RESOLVE_FAST_1X2XMSAA
    if (info.edram_msaa_samples == MSAA_1X) {
        uint address = SOURCE_ADDRESS(0u);
        pixels_01 = load_edram_4(address);
        pixels_23 = load_edram_4(address + 16u);
    } else
#endif
    {
        pixels_01.xy = load_edram_2(SOURCE_ADDRESS(0u));
        pixels_01.zw = load_edram_2(SOURCE_ADDRESS(1u));
        pixels_23.xy = load_edram_2(SOURCE_ADDRESS(2u));
        pixels_23.zw = load_edram_2(SOURCE_ADDRESS(3u));
    }

    FILL_HALF_PIXEL(info, pixel_index, pixels_01.xy, pixels_01.zw, pixels_23.xy, pixels_23.zw)
    if (dest_info.swap && (info.edram_format == COLOR_16_16_16_16 || info.edram_format == COLOR_16_16_16_16_FLOAT)) {
        pixels_01 = swap_red_blue(pixels_01);
        pixels_23 = swap_red_blue(pixels_23);
    }

    uint address = dest_address(info, dest_info, pixel_index, 3u);
    store_dest_4(address, endian_swap_64(pixels_01, dest_info.endian));
    store_dest_4(address + 16u, endian_swap_64(pixels_23, dest_info.endian));
}
