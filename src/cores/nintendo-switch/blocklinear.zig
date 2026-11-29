pub fn address(x: u32, y: u32, bytes_per_pixel: u32, width_bytes: u32, block_height_log2: u32) u64 {
    const block_height: u64 = @as(u64, 1) << @intCast(block_height_log2);
    const x_bytes: u64 = @as(u64, x) * bytes_per_pixel;
    const gobs_per_row: u64 = (@as(u64, width_bytes) + 63) / 64;
    const gob_x: u64 = x_bytes / 64;
    const in_x: u64 = x_bytes % 64;
    const gob_row: u64 = @as(u64, y) / 8;
    const in_y: u64 = @as(u64, y) % 8;
    const block_row: u64 = gob_row / block_height;
    const gob_in_block: u64 = gob_row % block_height;
    const inside: u64 = ((in_x / 32) * 256) + ((in_y / 2) * 64) + (((in_x % 32) / 16) * 32) + ((in_y % 2) * 16) + (in_x % 16);
    const block_index: u64 = block_row * gobs_per_row + gob_x;
    return block_index * 512 * block_height + gob_in_block * 512 + inside;
}
