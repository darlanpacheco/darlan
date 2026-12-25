const memory = @import("memory.zig");
const image = @import("image.zig");

pub fn resize(source: image.Image, target_width: usize, target_height: usize) []u32 {
    const output = memory.allocate_pixels(target_width * target_height);

    for (0..target_height) |y| {
        const source_y = (y * 2 + 1) * source.height / (target_height * 2);
        const row = source.pixels[source_y * source.width ..][0..source.width];
        const target = output[y * target_width ..][0..target_width];

        for (0..target_width) |x| {
            target[x] = row[(x * 2 + 1) * source.width / (target_width * 2)];
        }
    }

    return output;
}
