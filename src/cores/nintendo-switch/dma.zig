const kernel = @import("kernel.zig");
const nvdrv = @import("nvdrv.zig");
const blocklinear = @import("blocklinear.zig");

pub var launches: u64 = 0;
pub var unsupported: u64 = 0;
pub var bytes_copied: u64 = 0;

fn address_at(r: *const [0x1000]u32, index: usize) u64 {
    return (@as(u64, r[index] & 0xFF) << 32) | r[index + 1];
}

fn read_gpu(address: u64, out: []u8) bool {
    const cpu = if (nvdrv.gpu_to_cpu(address)) |found| found else return false;
    return kernel.memory.read_bytes(cpu, out);
}

fn write_gpu(address: u64, data: []const u8) bool {
    const cpu = if (nvdrv.gpu_to_cpu(address)) |found| found else return false;
    return kernel.memory.write_bytes(cpu, data);
}

fn write_word(address: u64, value: u32) void {
    const bytes = [4]u8{ @truncate(value), @truncate(value >> 8), @truncate(value >> 16), @truncate(value >> 24) };
    _ = write_gpu(address, &bytes);
}

fn copy_run(destination: u64, source: u64, length: u64) void {
    var buffer: [4096]u8 = undefined;
    var done: u64 = 0;
    for (0..(length / 4096 + 2)) |_| {
        if (done >= length) {
            break;
        }
        const piece: usize = @intCast(@min(length - done, 4096));
        if (read_gpu(source + done, buffer[0..piece])) {
            _ = write_gpu(destination + done, buffer[0..piece]);
        }
        done = done + piece;
    }
    bytes_copied = bytes_copied + length;
}

const Surface = struct {
    block_height: u32,
    width: u32,
    origin_x: u32,
    origin_y: u32,
};

fn surface_at(r: *const [0x1000]u32, index: usize) Surface {
    return .{
        .block_height = (r[index] >> 4) & 0xF,
        .width = r[index + 1],
        .origin_x = r[index + 5] & 0xFFFF,
        .origin_y = r[index + 5] >> 16,
    };
}

fn tiled_copy(r: *const [0x1000]u32, to_tiled: bool) void {
    const flags = r[0xC0];
    const remap = ((flags >> 10) & 1) != 0;
    const surface = if (to_tiled) surface_at(r, 0x1C3) else surface_at(r, 0x1CA);
    const tiled_offset = if (to_tiled) address_at(r, 0x102) else address_at(r, 0x100);
    const linear_offset = if (to_tiled) address_at(r, 0x100) else address_at(r, 0x102);
    const pitch: i64 = @as(i32, @bitCast(if (to_tiled) r[0x104] else r[0x105]));
    const line_length = r[0x106];
    const line_count = r[0x107];
    var width = surface.width;
    var elements = line_length;
    var origin_x = surface.origin_x;
    var shift: u32 = 0;
    var element: u32 = 1;
    if (remap) {
        element = (((r[0x1C2] >> 24) & 3) + 1) * (((r[0x1C2] >> 16) & 3) + 1);
    } else {
        const low: u32 = @truncate(tiled_offset);
        shift = @min(@as(u32, 4), @min(@min(@ctz(width), @ctz(elements)), @min(@ctz(origin_x), @ctz(low))));
        width = width >> @intCast(shift);
        elements = elements >> @intCast(shift);
        origin_x = origin_x >> @intCast(shift);
        element = @as(u32, 1) << @intCast(shift);
    }
    if (element > 16 or width == 0) {
        unsupported = unsupported + 1;
        return;
    }
    const width_bytes = width * element;
    var buffer: [16]u8 = undefined;
    for (0..line_count) |line| {
        for (0..elements) |column| {
            const tiled = tiled_offset + blocklinear.address(@intCast(origin_x + column), @intCast(surface.origin_y + line), element, width_bytes, surface.block_height);
            const linear: u64 = @intCast(@as(i64, @intCast(linear_offset)) + pitch * @as(i64, @intCast(line)) + @as(i64, @intCast(column * element)));
            if (to_tiled) {
                if (read_gpu(linear, buffer[0..element])) {
                    _ = write_gpu(tiled, buffer[0..element]);
                }
            } else {
                if (read_gpu(tiled, buffer[0..element])) {
                    _ = write_gpu(linear, buffer[0..element]);
                }
            }
        }
    }
    bytes_copied = bytes_copied + @as(u64, elements) * element * line_count;
}

fn release_semaphore(r: *const [0x1000]u32) void {
    const kind = (r[0xC0] >> 3) & 3;
    const address = address_at(r, 0x90);
    if (kind == 1) {
        write_word(address, r[0x92]);
    } else if (kind == 2) {
        write_word(address, r[0x92]);
        write_word(address + 4, 0);
        write_word(address + 8, @truncate(kernel.now_ns()));
        write_word(address + 12, 0);
    }
}

pub fn launch(r: *const [0x1000]u32) void {
    launches = launches + 1;
    const flags = r[0xC0];
    const multi = ((flags >> 9) & 1) != 0;
    const source_pitch = ((flags >> 7) & 1) != 0;
    const destination_pitch = ((flags >> 8) & 1) != 0;
    const offset_in = address_at(r, 0x100);
    const offset_out = address_at(r, 0x102);
    const line_length = r[0x106];
    const line_count = r[0x107];
    if (multi) {
        if (source_pitch and destination_pitch) {
            const pitch_in: i64 = @as(i32, @bitCast(r[0x104]));
            const pitch_out: i64 = @as(i32, @bitCast(r[0x105]));
            for (0..line_count) |line| {
                const from: u64 = @intCast(@as(i64, @intCast(offset_in)) + pitch_in * @as(i64, @intCast(line)));
                const to: u64 = @intCast(@as(i64, @intCast(offset_out)) + pitch_out * @as(i64, @intCast(line)));
                copy_run(to, from, line_length);
            }
        } else if (source_pitch and !destination_pitch) {
            tiled_copy(r, true);
        } else if (!source_pitch and destination_pitch) {
            tiled_copy(r, false);
        } else {
            unsupported = unsupported + 1;
        }
    } else {
        const remap = ((flags >> 10) & 1) != 0;
        if (remap and (r[0x1C2] & 7) == 4) {
            const component = ((r[0x1C2] >> 16) & 3) + 1;
            var chunk: [256]u8 = undefined;
            for (0..chunk.len) |i| {
                chunk[i] = @truncate(r[0x1C0] >> @intCast((i % component) * 8));
            }
            const total: u64 = @as(u64, line_length) * component;
            var done: u64 = 0;
            for (0..(total / chunk.len + 2)) |_| {
                if (done >= total) {
                    break;
                }
                const piece: usize = @intCast(@min(total - done, chunk.len));
                _ = write_gpu(offset_out + done, chunk[0..piece]);
                done = done + piece;
            }
        } else {
            copy_run(offset_out, offset_in, line_length);
        }
    }
    release_semaphore(r);
}
