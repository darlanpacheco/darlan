struct ScaledGroup {
    uvec2 guest_origin;
    uint host_offset_bytes;
};

uvec2 scaled_pixels(uvec2 guest_pixels, uvec2 scale) {
    return guest_pixels * scale;
}

uvec2 scaled_half_pixel(uvec2 scale) {
    return scale >> 1u;
}

ScaledGroup scaled_texture_group(uvec2 position, uvec2 scale, uint bytes_per_block_log2) {
    uvec2 group_blocks_log2 = uvec2(bytes_per_block_log2 >= 3u ? 5u - bytes_per_block_log2 : 4u, 3u - min(bytes_per_block_log2, 2u));
    uint group_width_bytes_log2 = group_blocks_log2.x + bytes_per_block_log2;

    uvec2 host_group = position >> group_blocks_log2;
    uvec2 guest_group = host_group / scale;
    uvec2 host_group_in_guest = host_group - scale * guest_group;
    uint host_group_index = host_group_in_guest.x * scale.y + host_group_in_guest.y;
    uvec2 position_in_group = position & ((uvec2(1u) << group_blocks_log2) - 1u);

    ScaledGroup group;
    group.guest_origin = guest_group << group_blocks_log2;
    group.host_offset_bytes = (host_group_index << (group_width_bytes_log2 + group_blocks_log2.y)) |
        (position_in_group.y << group_width_bytes_log2) |
        (position_in_group.x << bytes_per_block_log2);
    return group;
}

int tiled_address_combine(int outer_inner_bytes, int bank, int pipe, int y_low_bit) {
    return (y_low_bit << 4) | (pipe << 6) | (bank << 11) | (outer_inner_bytes & 0xF) |
        (((outer_inner_bytes >> 4) & 0x1) << 5) |
        (((outer_inner_bytes >> 5) & 0x7) << 8) |
        (outer_inner_bytes >> 8 << 12);
}

int tiled_address_2d(ivec2 p, uint pitch_macro_tiles, uint bytes_per_block_log2) {
    int outer_blocks = ((p.y >> 5) * int(pitch_macro_tiles) + (p.x >> 5)) << 6;
    int inner_blocks = (((p.y >> 1) & 0x7) << 3) | (p.x & 0x7);
    int bank = (p.y >> 4) & 0x1;
    int pipe = ((p.x >> 3) & 0x3) ^ (((p.y >> 3) & 0x1) << 1);
    return tiled_address_combine((outer_blocks | inner_blocks) << bytes_per_block_log2, bank, pipe, p.y & 1);
}

int tiled_address_3d(ivec3 p, uint pitch_macro_tiles, uint height_macro_tiles, uint bytes_per_block_log2) {
    int outer_blocks = (((p.z >> 2) * int(height_macro_tiles) + (p.y >> 4)) * int(pitch_macro_tiles) + (p.x >> 5)) << 7;
    int inner_blocks = ((p.z & 0x3) << 5) | (((p.y >> 1) & 0x3) << 3) | (p.x & 0x7);
    int bank = ((p.y >> 3) ^ (p.z >> 2)) & 0x1;
    int pipe = ((p.x >> 3) & 0x3) ^ (bank << 1);
    return tiled_address_combine((outer_blocks | inner_blocks) << bytes_per_block_log2, bank, pipe, p.y & 1);
}

uint scaled_texture_address(uvec3 position, bool is_3d, uint pitch_macro_tiles, uint height_macro_tiles_3d, uvec2 scale, uint bytes_per_block_log2) {
    ScaledGroup group = scaled_texture_group(position.xy, scale, bytes_per_block_log2);
    uint guest_address;
    if (is_3d) {
        guest_address = uint(tiled_address_3d(ivec3(uvec3(group.guest_origin, position.z)), pitch_macro_tiles, height_macro_tiles_3d, bytes_per_block_log2));
    } else {
        guest_address = uint(tiled_address_2d(ivec2(group.guest_origin), pitch_macro_tiles, bytes_per_block_log2));
    }
    return guest_address * (scale.x * scale.y) + group.host_offset_bytes;
}

uint scaled_edram_address(uvec2 pixel_index, uint base_tiles, uint pitch_tiles, uint msaa_samples, bool is_depth, uint format_ints_log2, uint sample_index, uvec2 scale) {
    uvec2 pixel = pixel_index / scale;
    uvec2 subpixel = pixel_index - pixel * scale;
    uvec2 guest_sample;
    if (msaa_samples >= 2u) {
        uvec2 sample_offset = (uvec2(sample_index) >> uvec2(0u, 1u)) & 1u;
        guest_sample = ((pixel & ~1u) << 1u) | (pixel & 1u) | (sample_offset << 1u);
    } else if (msaa_samples == 1u) {
        guest_sample.x = (pixel.x & ~2u) | ((sample_index & 1u) << 1u);
        guest_sample.y = ((pixel.y & ~1u) << 1u) | (pixel.y & 1u) | (pixel.x & 2u);
    } else {
        guest_sample = pixel;
    }

    uvec2 host_sample = guest_sample * scale + subpixel;
    uvec2 tile_size_32bpp = uvec2(80u, 16u) * scale;
    uint tile_ints = tile_size_32bpp.x * tile_size_32bpp.y;
    uvec2 tile_size = tile_size_32bpp >> uvec2(format_ints_log2, 0u);
    uvec2 tile = host_sample / tile_size;
    host_sample = host_sample - tile * tile_size;
    if (is_depth) {
        uint tile_width_half = tile_size.x >> 1u;
        host_sample.x = uint(int(host_sample.x) + (host_sample.x >= tile_width_half ? -int(tile_width_half) : int(tile_width_half)));
    }

    uint address = (base_tiles + tile.y * pitch_tiles + tile.x) * tile_ints + ((host_sample.y * tile_size.x + host_sample.x) << format_ints_log2);
    return (address % (tile_ints * 2048u)) << 2u;
}

uvec2 scaled_edram_sample_stride_bytes(uint format_ints_log2, uvec2 scale) {
    return uvec2((2u * 4u * scale.x) << format_ints_log2, 2u * (80u * 4u) * scale.x * scale.y);
}
