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

ResolveDestInfo resolve_dest_info(uvec2 scale) {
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
    info.offset = scaled_pixels(((uvec2(coordinates) >> uvec2(20u, 24u)) & 15u) << 3u, scale);
    info.sample_select = (coordinates >> 28u) & 7u;
    return info;
}

uint dest_address(ResolveInfo info, ResolveDestInfo dest_info, uvec2 pixel_index, uint bytes_per_pixel_log2) {
    return scaled_texture_address(uvec3(pixel_index + dest_info.offset, dest_info.slice), dest_info.is_array,
        dest_info.row_pitch_macro_tiles, dest_info.slice_pitch_macro_tiles, info.scale, bytes_per_pixel_log2);
}

uint first_sample_index(uint sample_select) {
    if (sample_select <= SAMPLE_SELECT_3) {
        return sample_select;
    }
    return sample_select == SAMPLE_SELECT_23 ? 2u : 0u;
}

uint source_address(ResolveInfo info, uvec2 pixel_index, uint sample_index, bool is_depth) {
    uvec2 filled = uvec2(pixel_index.x, max(pixel_index.y, info.half_pixel_fill.y));
    return scaled_edram_address(filled + info.edram_offset, info.edram_base_tiles, info.edram_pitch_tiles,
        info.edram_msaa_samples, is_depth, info.edram_format_ints_log2, sample_index, info.scale);
}

uint load_edram(uint address) {
    return edram.data[address >> 2u];
}

uvec2 load_edram_2(uint address) {
    uint index = address >> 2u;
    return uvec2(edram.data[index], edram.data[index + 1u]);
}

uvec4 load_edram_4(uint address) {
    uint index = address >> 2u;
    return uvec4(edram.data[index], edram.data[index + 1u], edram.data[index + 2u], edram.data[index + 3u]);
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

#define FILL_HALF_PIXEL(info, pixel_index, pixel_0, pixel_1, pixel_2, pixel_3) \
    if (pixel_index.x == 0u && info.half_pixel_fill.x != 0u) { \
        if (info.half_pixel_fill.x >= 2u) { \
            if (info.half_pixel_fill.x >= 3u) { \
                pixel_2 = pixel_3; \
            } \
            pixel_1 = pixel_2; \
        } \
        pixel_0 = pixel_1; \
    }
