#extension GL_EXT_samplerless_texture_functions : require

#include "scaled_address.glsl"

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(push_constant) uniform HostDepthStoreConstants {
    uint rectangle;
    uint render_target;
} constants;

layout(std430, set = 0, binding = 0) writeonly buffer HostDepthStoreDest {
    uvec4 data[];
} dest;

#if HOST_DEPTH_STORE_SAMPLES_LOG2 == 0
layout(set = 1, binding = 0) uniform texture2D depth_source;
#else
layout(set = 1, binding = 0) uniform texture2DMS depth_source;
#endif

const uvec2 SAMPLES_LOG2 = uvec2(HOST_DEPTH_STORE_SAMPLES_LOG2 >> 1u, (HOST_DEPTH_STORE_SAMPLES_LOG2 + 1u) >> 1u);

int host_sample_index(uvec2 sample_position) {
#if HOST_DEPTH_STORE_SAMPLES_LOG2 == 1
    bool msaa_2x_supported = ((constants.render_target >> 10u) & 1u) != 0u;
    return msaa_2x_supported ? 1 - int(sample_position.y) : int(sample_position.y) * 3;
#else
    return int(sample_position.x | (sample_position.y << 1u));
#endif
}

uint load_depth(uvec2 position) {
    ivec2 pixel = ivec2(layout_to_host(position >> SAMPLES_LOG2));
#if HOST_DEPTH_STORE_SAMPLES_LOG2 == 0
    return floatBitsToUint(texelFetch(depth_source, pixel, 0).r);
#else
    return floatBitsToUint(texelFetch(depth_source, pixel, host_sample_index(position & ((uvec2(1u) << SAMPLES_LOG2) - 1u))).r);
#endif
}

uvec4 load_depth_4(uvec2 position) {
    return uvec4(load_depth(position), load_depth(position + uvec2(1u, 0u)),
        load_depth(position + uvec2(2u, 0u)), load_depth(position + uvec2(3u, 0u)));
}

void main() {
    uvec2 rectangle_origin = ((uvec2(constants.rectangle) >> uvec2(0u, 10u)) & 1023u) << 3u;
    uint rectangle_width_div_8 = (constants.rectangle >> 20u) + 1u;
    if ((gl_GlobalInvocationID.x >> SAMPLES_LOG2.x) >= rectangle_width_div_8 * LAYOUT_SCALE) {
        return;
    }

    uvec2 position = ((rectangle_origin * LAYOUT_SCALE) << SAMPLES_LOG2) + (gl_GlobalInvocationID.xy << uvec2(3u, 0u));
    uint index = scaled_edram_address(position, 0u, constants.render_target & 1023u, 0u, false, 0u, 0u, uvec2(LAYOUT_SCALE)) >> 4u;
    dest.data[index] = load_depth_4(position);
    dest.data[index + 1u] = load_depth_4(position + uvec2(4u, 0u));
}
