#include "scaled_address.glsl"

#define MSAA_1X 0u
#define MSAA_2X 1u
#define MSAA_4X 2u

#ifndef RESOLVE_GROUP_SIZE_X
#define RESOLVE_GROUP_SIZE_X 8
#define RESOLVE_GROUP_SIZE_Y 8
#endif
layout(local_size_x = RESOLVE_GROUP_SIZE_X, local_size_y = RESOLVE_GROUP_SIZE_Y, local_size_z = 1) in;

layout(push_constant) uniform ResolveConstants {
#ifdef RESOLVE_CLEAR
    uvec2 clear_value;
#endif
    uint edram_info;
    uint coordinate_info;
#ifndef RESOLVE_CLEAR
    uint dest_info;
    uint dest_coordinate_info;
    uint source_origin;
    uint dest_origin;
    uint dest_base;
    uint compare_functions;
    uint compare_reference;
    uint compare_mask;
#endif
} constants;

struct ResolveInfo {
    uint edram_pitch_tiles;
    uint edram_msaa_samples;
    bool edram_is_depth;
    uint edram_base_tiles;
    uint edram_format;
    uint edram_format_ints_log2;
    bool decode_pwl_gamma;
    uvec2 scale;
    bool fill_half_pixel;
    uvec2 edram_offset;
    uint width_div_8;
};

ResolveInfo resolve_info() {
    ResolveInfo info;
    uint edram = constants.edram_info;
    uint coordinates = constants.coordinate_info;
    info.edram_pitch_tiles = edram & 1023u;
    info.edram_msaa_samples = (edram >> 10u) & 3u;
    info.edram_is_depth = (edram & (1u << 12u)) != 0u;
    info.edram_base_tiles = (edram >> 13u) & 2047u;
    info.edram_format = (edram >> 24u) & 15u;
    info.edram_format_ints_log2 = (edram >> 28u) & 1u;
    info.decode_pwl_gamma = (edram & (1u << 30u)) != 0u;
    info.scale = uvec2(LAYOUT_SCALE);
    info.fill_half_pixel = (edram & (1u << 29u)) != 0u;
    info.edram_offset = (((uvec2(coordinates) >> uvec2(0u, 4u)) & uvec2(15u, 1u)) << 3u) * LAYOUT_SCALE;
    info.width_div_8 = ((coordinates >> 5u) & 2047u) * LAYOUT_SCALE;
    return info;
}
