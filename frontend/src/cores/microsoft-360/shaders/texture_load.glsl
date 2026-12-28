#include "scaled_address.glsl"
#include "endian.glsl"
#include "texture_formats.glsl"

layout(local_size_x = 4, local_size_y = 32, local_size_z = 1) in;

layout(push_constant) uniform TextureLoadConstants {
    uint is_tiled_3d_endian_scale;
    uint guest_offset;
    uint guest_pitch_aligned;
    uint guest_z_stride_block_rows_aligned;
    uvec3 size_blocks;
    uint host_offset;
    uint host_pitch;
    uint height_texels;
} constants;

layout(std430, set = 0, binding = 0) writeonly buffer TextureLoadDest {
    uint data[];
} dest;

layout(std430, set = 1, binding = 0) readonly buffer TextureLoadSource {
    uint data[];
} source;

#ifdef TEXTURE_LOAD_EXPAND
#define HOST_BYTES_PER_BLOCK (2u << TEXTURE_LOAD_BYTES_LOG2)
#else
#define HOST_BYTES_PER_BLOCK (1u << TEXTURE_LOAD_BYTES_LOG2)
#endif

uvec4 load_guest_blocks(uint address) {
    uint index = address >> 2u;
    uvec4 blocks = uvec4(source.data[index], source.data[index + 1u], source.data[index + 2u], source.data[index + 3u]);
    uint endian = (constants.is_tiled_3d_endian_scale >> 2u) & 3u;
#if TEXTURE_LOAD_BYTES_LOG2 == 0
    return blocks;
#elif TEXTURE_LOAD_BYTES_LOG2 == 1
    return endian_swap_16(blocks, endian);
#else
    return endian_swap_32(blocks, endian);
#endif
}

void store_host_blocks(uint address, uvec4 blocks) {
    uint index = address >> 2u;
    dest.data[index] = blocks.x;
    dest.data[index + 1u] = blocks.y;
    dest.data[index + 2u] = blocks.z;
    dest.data[index + 3u] = blocks.w;
}

void main() {
    uvec3 position = gl_GlobalInvocationID << uvec3(min(4u, 5u - TEXTURE_LOAD_BYTES_LOG2), 0u, 0u);
    if (any(greaterThanEqual(position.xy, constants.size_blocks.xy))) {
        return;
    }

    uint host_address = constants.host_offset + uint(int(position.x) * int(HOST_BYTES_PER_BLOCK) +
        (int(position.z) * int(constants.size_blocks.y) + int(position.y)) * int(constants.host_pitch));

    uvec2 scale = (uvec2(constants.is_tiled_3d_endian_scale) >> uvec2(4u, 7u)) & 7u;
    bool is_3d = (constants.is_tiled_3d_endian_scale & 2u) != 0u;
    uint guest_address = constants.guest_offset + scaled_texture_address(position, is_3d, constants.guest_pitch_aligned >> 5u,
        constants.guest_z_stride_block_rows_aligned >> 4u, scale, TEXTURE_LOAD_BYTES_LOG2);

#if TEXTURE_LOAD_BYTES_LOG2 == 0
    store_host_blocks(host_address, load_guest_blocks(guest_address));
#elif defined(TEXTURE_LOAD_EXPAND)
    uvec4 blocks = load_guest_blocks(guest_address);
    store_host_blocks(host_address, TEXTURE_LOAD_EXPAND(blocks.xy));
    store_host_blocks(host_address + 16u, TEXTURE_LOAD_EXPAND(blocks.zw));
    blocks = load_guest_blocks(guest_address + 16u);
    store_host_blocks(host_address + 32u, TEXTURE_LOAD_EXPAND(blocks.xy));
    store_host_blocks(host_address + 48u, TEXTURE_LOAD_EXPAND(blocks.zw));
#else
    store_host_blocks(host_address, TEXTURE_LOAD_CONVERT(load_guest_blocks(guest_address)));
    store_host_blocks(host_address + 16u, TEXTURE_LOAD_CONVERT(load_guest_blocks(guest_address + 16u)));
#endif
}
