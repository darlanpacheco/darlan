pub fn decompress(source: []const u8, out: []u8) bool {
    var input: usize = 0;
    var output: usize = 0;
    for (0..out.len + source.len + 1) |_| {
        if (input >= source.len) {
            break;
        }
        const token = source[input];
        input = input + 1;
        var literal: usize = token >> 4;
        if (literal == 15) {
            for (0..source.len) |_| {
                if (input >= source.len) {
                    return false;
                }
                const extra = source[input];
                input = input + 1;
                literal = literal + extra;
                if (extra != 255) {
                    break;
                }
            }
        }
        if (input + literal > source.len or output + literal > out.len) {
            return false;
        }
        @memcpy(out[output .. output + literal], source[input .. input + literal]);
        input = input + literal;
        output = output + literal;
        if (input >= source.len) {
            break;
        }
        if (input + 2 > source.len) {
            return false;
        }
        const distance: usize = @as(usize, source[input]) | (@as(usize, source[input + 1]) << 8);
        input = input + 2;
        var length: usize = token & 15;
        if (length == 15) {
            for (0..source.len) |_| {
                if (input >= source.len) {
                    return false;
                }
                const extra = source[input];
                input = input + 1;
                length = length + extra;
                if (extra != 255) {
                    break;
                }
            }
        }
        length = length + 4;
        if (distance == 0 or distance > output or output + length > out.len) {
            return false;
        }
        for (0..length) |i| {
            out[output + i] = out[output - distance + i];
        }
        output = output + length;
    }
    return output == out.len;
}
