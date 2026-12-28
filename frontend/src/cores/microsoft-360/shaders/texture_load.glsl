#include "scaled_address.glsl"
#include "endian.glsl"
#include "texture_formats.glsl"

layout(local_size_x = 4, local_size_y = 32, local_size_z = 1) in;

layout(push_constant) uniform TextureLoadConstants {
    uint is_tiled_3d_endian;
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

uint load_guest_dword(uint address) {
    return source.data[address >> 2u];
}

uint guest_block_address(uvec3 position) {
    return constants.guest_offset + scaled_texture_address(uvec3(host_to_layout(position.xy), position.z),
        (constants.is_tiled_3d_endian & 2u) != 0u, constants.guest_pitch_aligned >> 5u,
        constants.guest_z_stride_block_rows_aligned >> 4u, uvec2(LAYOUT_SCALE), TEXTURE_LOAD_BYTES_LOG2);
}

#define BLOCK_ADDRESS(i) guest_block_address(position + uvec3(i, 0u, 0u))
#if TEXTURE_LOAD_BYTES_LOG2 == 0
uint load_guest_byte(uint address) {
    return (load_guest_dword(address) >> ((address & 3u) << 3u)) & 0xFFu;
}

uint load_guest_blocks_in_dword(uvec3 position) {
    return load_guest_byte(BLOCK_ADDRESS(0u)) | (load_guest_byte(BLOCK_ADDRESS(1u)) << 8u) |
        (load_guest_byte(BLOCK_ADDRESS(2u)) << 16u) | (load_guest_byte(BLOCK_ADDRESS(3u)) << 24u);
}
#elif TEXTURE_LOAD_BYTES_LOG2 == 1
uint load_guest_half(uint address) {
    return (load_guest_dword(address) >> ((address & 2u) << 3u)) & 0xFFFFu;
}

uint load_guest_blocks_in_dword(uvec3 position) {
    return load_guest_half(BLOCK_ADDRESS(0u)) | (load_guest_half(BLOCK_ADDRESS(1u)) << 16u);
}
#endif

uvec4 load_guest_blocks(uvec3 position) {
    uint endian = (constants.is_tiled_3d_endian >> 2u) & 3u;
#if TEXTURE_LOAD_BYTES_LOG2 <= 1
    uint step = 4u >> TEXTURE_LOAD_BYTES_LOG2;
    uvec4 blocks = uvec4(load_guest_blocks_in_dword(position), load_guest_blocks_in_dword(position + uvec3(step, 0u, 0u)),
        load_guest_blocks_in_dword(position + uvec3(step * 2u, 0u, 0u)), load_guest_blocks_in_dword(position + uvec3(step * 3u, 0u, 0u)));
#if TEXTURE_LOAD_BYTES_LOG2 == 0
    return blocks;
#else
    return endian_swap_16(blocks, endian);
#endif
#else
    uvec4 blocks;
#if TEXTURE_LOAD_BYTES_LOG2 == 2
    blocks = uvec4(load_guest_dword(BLOCK_ADDRESS(0u)), load_guest_dword(BLOCK_ADDRESS(1u)),
        load_guest_dword(BLOCK_ADDRESS(2u)), load_guest_dword(BLOCK_ADDRESS(3u)));
#elif TEXTURE_LOAD_BYTES_LOG2 == 3
    uint address_0 = BLOCK_ADDRESS(0u);
    uint address_1 = BLOCK_ADDRESS(1u);
    blocks = uvec4(load_guest_dword(address_0), load_guest_dword(address_0 + 4u),
        load_guest_dword(address_1), load_guest_dword(address_1 + 4u));
#else
    uint address = BLOCK_ADDRESS(0u);
    blocks = uvec4(load_guest_dword(address), load_guest_dword(address + 4u),
        load_guest_dword(address + 8u), load_guest_dword(address + 12u));
#endif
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

#if TEXTURE_LOAD_BYTES_LOG2 == 0
    store_host_blocks(host_address, load_guest_blocks(position));
#else
    uvec4 blocks = load_guest_blocks(position);
    uvec4 next_blocks = load_guest_blocks(position + uvec3(16u >> TEXTURE_LOAD_BYTES_LOG2, 0u, 0u));
#ifdef TEXTURE_LOAD_EXPAND
    store_host_blocks(host_address, TEXTURE_LOAD_EXPAND(blocks.xy));
    store_host_blocks(host_address + 16u, TEXTURE_LOAD_EXPAND(blocks.zw));
    store_host_blocks(host_address + 32u, TEXTURE_LOAD_EXPAND(next_blocks.xy));
    store_host_blocks(host_address + 48u, TEXTURE_LOAD_EXPAND(next_blocks.zw));
#else
    store_host_blocks(host_address, TEXTURE_LOAD_CONVERT(blocks));
    store_host_blocks(host_address + 16u, TEXTURE_LOAD_CONVERT(next_blocks));
#endif
#endif
}
