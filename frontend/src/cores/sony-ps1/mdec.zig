const EVENT_CYCLES = 128;

const Fifo = struct {
    data: [32]u32 = @splat(0),
    head: u32 = 0,
    tail: u32 = 0,
    count: u32 = 0,

    fn flush(f: *Fifo) void {
        f.head = 0;
        f.tail = 0;
        f.count = 0;
    }

    fn room(f: *const Fifo) u32 {
        return 32 - f.count;
    }

    fn pop(f: *Fifo) u32 {
        const value = f.data[f.head];
        f.head = (f.head + 1) & 31;
        f.count = f.count - 1;
        return value;
    }

    fn push(f: *Fifo, value: u32) void {
        f.data[f.tail] = value;
        f.tail = (f.tail + 1) & 31;
        f.count = f.count + 1;
    }
};

const Phase = enum {
    command,
    start,
    image_input,
    image_cycles,
    image_output,
    quant_input,
    matrix_input,
};

const zigzag = [64]u8{
    0x00, 0x08, 0x01, 0x02, 0x09, 0x10, 0x18, 0x11, 0x0a, 0x03, 0x04, 0x0b, 0x12, 0x19, 0x20, 0x28,
    0x21, 0x1a, 0x13, 0x0c, 0x05, 0x06, 0x0d, 0x14, 0x1b, 0x22, 0x29, 0x30, 0x38, 0x31, 0x2a, 0x23,
    0x1c, 0x15, 0x0e, 0x07, 0x0f, 0x16, 0x1d, 0x24, 0x2b, 0x32, 0x39, 0x3a, 0x33, 0x2c, 0x25, 0x1e,
    0x17, 0x1f, 0x26, 0x2d, 0x34, 0x3b, 0x3c, 0x35, 0x2e, 0x27, 0x2f, 0x36, 0x3d, 0x3e, 0x37, 0x3f,
};

var clock: i32 = 0;
var phase: Phase = .command;
var input: Fifo = .{};
var output: Fifo = .{};
var block_y: [64]i8 = @splat(0);
var block_cb: [64]i8 = @splat(0);
var block_cr: [64]i8 = @splat(0);
var control: u32 = 0;
var command: u32 = 0;
var in_command = false;
var quant: [128]u8 = @splat(0);
var quant_index: u32 = 0;
var matrix: [64]i16 = @splat(0);
var matrix_index: u32 = 0;
var scale: i32 = 0;
var coefficients: [64]i16 = @splat(0);
var coefficient: u32 = 0;
var block: u32 = 0;
var pixels: [192]u8 = @splat(0);
var pixel_read: u32 = 0;
var pixel_count: u32 = 0;
var remaining: u16 = 0;
var row: u32 = 0;
var row_counter: u32 = 0;
var row_width: u32 = 0;

fn reset_decoder() void {
    phase = .command;
    remaining = 0;
    command = 0;
    in_command = false;
    pixel_count = 0;
    clock = 0;
    quant_index = 0;
    matrix_index = 0;
    scale = 0;
    coefficients = @splat(0);
    coefficient = 0;
    block = 0;
    input.flush();
    output.flush();
}

pub fn power() void {
    reset_decoder();
    block_y = @splat(0);
    block_cb = @splat(0);
    block_cr = @splat(0);
    control = 0;
    quant = @splat(0);
    matrix = @splat(0);
    pixels = @splat(0);
    pixel_read = 0;
    row = 0;
    row_counter = 0;
    row_width = 0;
}

fn transform_row(values: *const [8]i16, x: usize) i32 {
    const a: @Vector(8, i32) = values.*;
    const b: @Vector(8, i32) = matrix[x * 8 ..][0..8].*;
    return @reduce(.Add, a * b);
}

fn inverse_cosine(out: *[64]i8) void {
    var partial: [64]i16 = undefined;
    for (0..8) |col| {
        for (0..8) |x| {
            const sum = transform_row(coefficients[col * 8 ..][0..8], x);
            partial[x * 8 + col] = @truncate((sum + 0x4000) >> 15);
        }
    }
    for (0..8) |col| {
        for (0..8) |x| {
            const sum = transform_row(partial[col * 8 ..][0..8], x);
            const wide: i32 = (sum + 0x4000) >> 15;
            const nine = (wide << 23) >> 23;
            out[col * 8 + x] = @intCast(@max(-128, @min(127, nine)));
        }
    }
}

fn nine_bits(value: i32) u32 {
    const signed = (value << 23) >> 23;
    const clamped = @max(-128, @min(127, signed));
    return @intCast(clamped + 128);
}

fn five_bits(value: u32) u32 {
    return @min(31, (value + 4) >> 3);
}

fn convert(luma: i32, cb: i32, cr: i32) [3]u32 {
    const red = nine_bits(luma + ((359 * cr + 0x80) >> 8));
    const green = nine_bits(luma + ((((-88 * cb) & ~@as(i32, 0x1f)) + ((-183 * cr) & ~@as(i32, 0x07)) + 0x80) >> 8));
    const blue = nine_bits(luma + ((454 * cb + 0x80) >> 8));
    return .{ red, green, blue };
}

fn encode_image(which: u32) void {
    const depth = (command >> 27) & 0x3;
    const signed_output = command & (1 << 26) != 0;
    if (depth == 0) {
        const flip: u8 = if (signed_output) 0x00 else 0x88;
        for (0..32) |i| {
            const first: u8 = @bitCast(@as(i8, @truncate(@min(127, @as(i32, block_y[i * 2]) + 8))));
            const second: u8 = @bitCast(@as(i8, @truncate(@min(127, @as(i32, block_y[i * 2 + 1]) + 8))));
            pixels[i] = ((first >> 4) | (second & 0xf0)) ^ flip;
        }
        pixel_count = 8;
        return;
    }
    if (depth == 1) {
        const flip: u8 = if (signed_output) 0x00 else 0x80;
        for (0..64) |i| {
            pixels[i] = @as(u8, @bitCast(block_y[i])) ^ flip;
        }
        pixel_count = 16;
        return;
    }
    const rgb_flip: u32 = if (signed_output) 0x80 else 0x00;
    const high_bit: u32 = if (command & 0x02000000 != 0) 0x8000 else 0x0000;
    const word_flip: u32 = high_bit | (if (signed_output) @as(u32, 0x4210) else 0);
    for (0..8) |y| {
        for (0..8) |x| {
            const chroma = (((y >> 1) | ((which & 2) << 1)) << 3) | (((which & 1) << 2) + (x >> 1));
            const rgb = convert(block_y[y * 8 + x], block_cb[chroma], block_cr[chroma]);
            const at = y * 8 + x;
            if (depth == 2) {
                for (0..3) |c| {
                    pixels[at * 3 + c] = @truncate(rgb[c] ^ rgb_flip);
                }
            } else {
                const value = five_bits(rgb[0]) | (five_bits(rgb[1]) << 5) | (five_bits(rgb[2]) << 10);
                const flipped = value ^ word_flip;
                pixels[at * 2] = @truncate(flipped);
                pixels[at * 2 + 1] = @truncate(flipped >> 8);
            }
        }
    }
    pixel_count = if (depth == 2) 48 else 32;
}

fn ten_bits(value: u32) i32 {
    const wide: i32 = @intCast(value & 0x3ff);
    return (wide << 22) >> 22;
}

fn saturate(value: i32) i16 {
    return @intCast(@max(-0x4000, @min(0x3fff, value)));
}

fn round(value: i32) i32 {
    if (value == 0) {
        return 0;
    }
    return if (value < 0) 8 else -8;
}

fn feed(value: u32, cycles: *i32) void {
    const table: usize = if (block < 2) 64 else 0;
    if (coefficient == 0) {
        if (value == 0xfe00) {
            return;
        }
        scale = @intCast(value >> 10);
        const q: i32 = quant[table];
        const level = ten_bits(value);
        const result = if (q != 0) ((level * q) << 4) + round(level) else (level * 2) << 4;
        coefficients[zigzag[0]] = saturate(result);
        coefficient = 1;
    } else if (value == 0xfe00) {
        for (coefficient..64) |i| {
            coefficients[zigzag[i]] = 0;
        }
        coefficient = 64;
    } else {
        const run_length = value >> 10;
        for (0..run_length) |_| {
            if (coefficient >= 64) {
                break;
            }
            coefficients[zigzag[coefficient]] = 0;
            coefficient = coefficient + 1;
        }
        if (coefficient < 64) {
            const q: i32 = scale * quant[table + coefficient];
            const level = ten_bits(value);
            const result = if (q != 0) (((level * q) >> 3) << 4) + round(level) else (level * 2) << 4;
            coefficients[zigzag[coefficient]] = saturate(result);
            coefficient = coefficient + 1;
        }
    }
    if (coefficient == 64) {
        coefficient = 0;
        switch (block) {
            0 => inverse_cosine(&block_cr),
            1 => inverse_cosine(&block_cb),
            else => inverse_cosine(&block_y),
        }
        cycles.* = cycles.* + 512;
        if (block >= 2) {
            encode_image((block + 4) % 6);
        }
        block = block + 1;
        const colored = (command >> 27) & 2 != 0;
        if (block == @as(u32, if (colored) 6 else 3)) {
            block = if (colored) 0 else 2;
        }
    }
}

fn start_command() void {
    switch ((command >> 29) & 0x7) {
        1 => {
            remaining = @truncate(command);
            output.flush();
            pixel_count = 0;
            coefficient = 0;
            block = if ((command >> 27) & 2 != 0) 0 else 2;
            row_width = switch ((command >> 27) & 0x3) {
                2 => 6,
                3 => 4,
                else => 0,
            };
            row = 0;
            row_counter = row_width;
            remaining = remaining -% 1;
            phase = .image_input;
        },
        2 => {
            quant_index = 0;
            remaining = if (command & 1 != 0) 0x1f else 0x0f;
            phase = .quant_input;
        },
        3 => {
            matrix_index = 0;
            remaining = 0x1f;
            phase = .matrix_input;
        },
        else => {
            remaining = @truncate(command);
            phase = .command;
        },
    }
}

fn step() bool {
    switch (phase) {
        .command => {
            in_command = false;
            if (input.count == 0) {
                return false;
            }
            command = input.pop();
            in_command = true;
            clock = clock - 1;
            phase = .start;
        },
        .start => {
            if (clock <= 0) {
                return false;
            }
            start_command();
        },
        .image_input => {
            if (input.count == 0) {
                return false;
            }
            const value = input.pop();
            remaining = remaining -% 1;
            var cycles: i32 = 0;
            pixel_count = 0;
            feed(value & 0xffff, &cycles);
            feed(value >> 16, &cycles);
            clock = clock - cycles;
            phase = .image_cycles;
        },
        .image_cycles => {
            if (clock <= 0) {
                return false;
            }
            pixel_read = 0;
            phase = .image_output;
        },
        .image_output => {
            if (pixel_read < pixel_count) {
                if (output.room() == 0) {
                    return false;
                }
                const at = pixel_read * 4;
                output.push(@as(u32, pixels[at]) | (@as(u32, pixels[at + 1]) << 8) | (@as(u32, pixels[at + 2]) << 16) | (@as(u32, pixels[at + 3]) << 24));
                pixel_read = pixel_read + 1;
            } else {
                phase = if (remaining != 0xffff) .image_input else .command;
            }
        },
        .quant_input => {
            if (input.count == 0) {
                return false;
            }
            var value = input.pop();
            remaining = remaining -% 1;
            for (0..4) |_| {
                quant[quant_index] = @truncate(value);
                quant_index = (quant_index + 1) & 0x7f;
                value = value >> 8;
            }
            if (remaining == 0xffff) {
                phase = .command;
            }
        },
        .matrix_input => {
            if (input.count == 0) {
                return false;
            }
            var value = input.pop();
            remaining = remaining -% 1;
            for (0..2) |_| {
                const half: i16 = @bitCast(@as(u16, @truncate(value)));
                matrix[((matrix_index & 7) << 3) | ((matrix_index >> 3) & 7)] = half >> 3;
                matrix_index = (matrix_index + 1) & 0x3f;
                value = value >> 16;
            }
            if (remaining == 0xffff) {
                phase = .command;
            }
        },
    }
    return true;
}

pub fn run(clocks: i32) void {
    clock = @min(EVENT_CYCLES, clock +| clocks);
    for (0..1 << 20) |_| {
        if (!step()) {
            break;
        }
    }
}

pub fn dma_write(value: u32) void {
    if (input.room() == 0) {
        return;
    }
    input.push(value);
    run(0);
}

pub fn dma_read(offset: *u32) u32 {
    var value: u32 = 0;
    offset.* = 0;
    if (output.count != 0) {
        value = output.pop();
        offset.* = (row & 0x7) *% row_width;
        if (row & 0x08 != 0) {
            offset.* = offset.* -% row_width * 7;
        }
        row_counter = row_counter -% 1;
        if (row_counter == 0) {
            row_counter = row_width;
            row = row + 1;
        }
        run(0);
    }
    return value;
}

pub fn can_write() bool {
    return input.room() >= 0x20 and control & (1 << 30) != 0 and in_command and remaining != 0xffff;
}

pub fn can_read() bool {
    return output.count >= 0x20 and control & (1 << 29) != 0;
}

pub fn write(address: u32, value: u32) void {
    if (address & 4 != 0) {
        if (value & 0x80000000 != 0) {
            reset_decoder();
        }
        control = value & 0x7fffffff;
    } else if (input.room() != 0) {
        input.push(value);
        if (!in_command and clock < 1) {
            clock = 1;
        }
        run(0);
    }
}

pub fn read(address: u32) u32 {
    if (address & 4 == 0) {
        return if (output.count != 0) output.pop() else 0;
    }
    var value: u32 = @as(u32, @intFromBool(output.count == 0)) << 31;
    value = value | (@as(u32, @intFromBool(input.room() == 0)) << 30);
    value = value | (@as(u32, @intFromBool(in_command)) << 29);
    value = value | (@as(u32, @intFromBool(can_write())) << 28);
    value = value | (@as(u32, @intFromBool(can_read())) << 27);
    value = value | (((command >> 25) & 0xf) << 23);
    return value | remaining;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &clock,
        &phase,
        &input,
        &output,
        &block_y,
        &block_cb,
        &block_cr,
        &control,
        &command,
        &in_command,
        &quant,
        &quant_index,
        &matrix,
        &matrix_index,
        &scale,
        &coefficients,
        &coefficient,
        &block,
        &pixels,
        &pixel_read,
        &pixel_count,
        &remaining,
        &row,
        &row_counter,
        &row_width,
    });
}
