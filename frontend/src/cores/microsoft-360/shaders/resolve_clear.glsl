#define RESOLVE_CLEAR
#include "resolve.glsl"

layout(std430, set = 0, binding = 0) writeonly buffer ResolveEdram {
    uint data[];
} edram;

void store_edram(uint address, uvec4 value) {
    uint index = address >> 2u;
    edram.data[index] = value.x;
    edram.data[index + 1u] = value.y;
    edram.data[index + 2u] = value.z;
    edram.data[index + 3u] = value.w;
}

void main() {
    ResolveInfo info = resolve_info();
    uvec2 extent_log2 = uvec2(greaterThanEqual(uvec2(info.edram_msaa_samples), uvec2(MSAA_4X, MSAA_2X)));
    if (gl_GlobalInvocationID.x >= info.width_div_8 << extent_log2.x) {
        return;
    }

    uvec2 sample_index = (gl_GlobalInvocationID.xy << uvec2(3u, 0u)) + (info.edram_offset << extent_log2);
#if RESOLVE_CLEAR_INTS_LOG2 == 0
    bool is_depth = info.edram_is_depth;
    uvec4 value = constants.clear_value.xxxx;
#else
    bool is_depth = false;
    uvec4 value = constants.clear_value.xyxy;
#endif
    uint address = scaled_edram_address(sample_index, info.edram_base_tiles, info.edram_pitch_tiles, MSAA_1X, is_depth, RESOLVE_CLEAR_INTS_LOG2, 0u, info.scale);
    store_edram(address, value);
    store_edram(address + 16u, value);
#if RESOLVE_CLEAR_INTS_LOG2 == 1
    store_edram(address + 32u, value);
    store_edram(address + 48u, value);
#endif
}
