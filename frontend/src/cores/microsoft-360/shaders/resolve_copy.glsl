#include "resolve.glsl"
#include "endian.glsl"

#define COLOR_8_8_8_8 0u
#define COLOR_8_8_8_8_GAMMA 1u
#define COLOR_2_10_10_10 2u
#define COLOR_2_10_10_10_FLOAT 3u
#define COLOR_16_16 4u
#define COLOR_16_16_16_16 5u
#define COLOR_16_16_FLOAT 6u
#define COLOR_16_16_16_16_FLOAT 7u
#define COLOR_2_10_10_10_AS_10_10_10_10 10u
#define COLOR_2_10_10_10_FLOAT_AS_16_16_16_16 12u

#define NEXT_STORE_BYTES 32u

#define SAMPLE_SELECT_3 3u
#define SAMPLE_SELECT_01 4u
#define SAMPLE_SELECT_23 5u
#define SAMPLE_SELECT_0123 6u

layout(std430, set = 0, binding = 0) readonly buffer ResolveEdram {
    uint data[];
} edram;

layout(std430, set = 1, binding = 0) writeonly buffer ResolveDest {
    uint data[];
} dest;

struct ResolveDestInfo {
    uint endian;
    bool is_array;
    uint slice;
    uint format;
    uint num_format;
    float exp_bias_factor;
    bool swap;
    uint row_pitch_macro_tiles;
    uint slice_pitch_macro_tiles;
    uvec2 offset;
    uint sample_select;
};

ResolveDestInfo resolve_dest_info() {
    ResolveDestInfo info;
    uint dest_bits = constants.dest_info;
    uint coordinates = constants.dest_coordinate_info;
    info.endian = dest_bits & 7u;
    info.is_array = (dest_bits & (1u << 3u)) != 0u;
    info.slice = (dest_bits >> 4u) & 7u;
    info.format = (dest_bits >> 7u) & 63u;
    info.num_format = (dest_bits >> 13u) & 7u;
    info.exp_bias_factor = intBitsToFloat((int(dest_bits) << 10 >> 26 << 23) + floatBitsToInt(1.0));
    info.swap = (dest_bits & (1u << 24u)) != 0u;
    info.row_pitch_macro_tiles = coordinates & 1023u;
    info.slice_pitch_macro_tiles = ((coordinates >> 10u) & 1023u) << 1u;
    info.offset = (((uvec2(coordinates) >> uvec2(20u, 24u)) & 15u) << 3u) * LAYOUT_SCALE;
    info.sample_select = (coordinates >> 28u) & 7u;
    return info;
}

uint dest_address(ResolveInfo info, ResolveDestInfo dest_info, uvec2 pixel_index, uint bytes_per_pixel_log2) {
    return constants.dest_base + scaled_texture_address(uvec3(pixel_index + dest_info.offset, dest_info.slice), dest_info.is_array,
        dest_info.row_pitch_macro_tiles, dest_info.slice_pitch_macro_tiles, info.scale, bytes_per_pixel_log2);
}

uint first_sample_index(uint sample_select) {
    if (sample_select <= SAMPLE_SELECT_3) {
        return sample_select;
    }
    return sample_select == SAMPLE_SELECT_23 ? 2u : 0u;
}

uvec2 source_pixel(ResolveInfo info, uvec2 pixel_index) {
    uvec2 source_origin = uvec2(constants.source_origin & 0xFFFFu, constants.source_origin >> 16u);
    uvec2 dest_origin = uvec2(constants.dest_origin & 0xFFFFu, constants.dest_origin >> 16u);
    uvec2 size = uvec2(info.width_div_8 << 3u, gl_NumWorkGroups.y << 3u);
#ifdef RESOLVE_GUEST_ROWS
    size.x /= LAYOUT_SCALE;
#else
    size /= LAYOUT_SCALE;
#endif
    uvec2 host = layout_to_host(pixel_index + dest_origin * LAYOUT_SCALE);
    if (info.fill_half_pixel) {
        host = max(host, guest_to_host(dest_origin) + HALF_PIXEL_HOST);
    }
    uvec2 shift_down = guest_to_host(max(dest_origin, source_origin) - source_origin);
    uvec2 shift_up = guest_to_host(max(dest_origin, source_origin) - dest_origin);
    host = clamp(host + shift_up, shift_down + guest_to_host(source_origin), shift_down + guest_to_host(source_origin + size) - 1u) - shift_down;
    return host_to_layout(host) - source_origin * LAYOUT_SCALE;
}

uint source_address(ResolveInfo info, uvec2 pixel_index, uint sample_index, bool is_depth) {
    return scaled_edram_address(source_pixel(info, pixel_index) + info.edram_offset, info.edram_base_tiles, info.edram_pitch_tiles,
        info.edram_msaa_samples, is_depth, info.edram_format_ints_log2, sample_index, info.scale);
}

uint load_edram(uint address) {
    return edram.data[address >> 2u];
}

uvec2 load_edram_2(uint address) {
    uint index = address >> 2u;
    return uvec2(edram.data[index], edram.data[index + 1u]);
}

void store_dest_2(uint address, uvec2 value) {
    uint index = address >> 2u;
    dest.data[index] = value.x;
    dest.data[index + 1u] = value.y;
}

void store_dest_4(uint address, uvec4 value) {
    uint index = address >> 2u;
    dest.data[index] = value.x;
    dest.data[index + 1u] = value.y;
    dest.data[index + 2u] = value.z;
    dest.data[index + 3u] = value.w;
}
