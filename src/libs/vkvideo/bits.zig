const std = @import("std");

pub const Reader = struct {
    data: []const u8,
    position: usize,
    end: usize,

    pub fn init(data: []const u8) Reader {
        var end: usize = data.len * 8;
        var last: usize = data.len;
        for (0..data.len) |step| {
            const index = data.len - 1 - step;
            if (data[index] != 0) {
                last = index;
                break;
            }
        }
        if (last < data.len) {
            const byte = data[last];
            var lowest: usize = 0;
            for (0..8) |shift| {
                if ((byte >> @as(u3, @intCast(shift))) & 1 != 0) {
                    lowest = shift;
                    break;
                }
            }
            end = last * 8 + (7 - lowest);
        }
        return Reader{ .data = data, .position = 0, .end = end };
    }

    pub fn bit(self: *Reader) u32 {
        if (self.position >= self.data.len * 8) {
            return 0;
        }
        const value = (self.data[self.position >> 3] >> @as(u3, @intCast(7 - (self.position & 7)))) & 1;
        self.position = self.position + 1;
        return value;
    }

    pub fn bits(self: *Reader, count: u32) u32 {
        var value: u32 = 0;
        for (0..count) |_| {
            value = (value << 1) | self.bit();
        }
        return value;
    }

    pub fn ue(self: *Reader) u32 {
        var zeros: u32 = 0;
        for (0..32) |_| {
            if (self.bit() == 1) {
                break;
            }
            zeros = zeros + 1;
        }
        if (zeros == 0) {
            return 0;
        }
        if (zeros >= 32) {
            return 0xFFFFFFFF;
        }
        return ((@as(u32, 1) << @as(u5, @intCast(zeros))) - 1) + self.bits(zeros);
    }

    pub fn se(self: *Reader) i32 {
        const value = self.ue();
        if (value & 1 == 1) {
            return @intCast((value >> 1) + 1);
        }
        return -@as(i32, @intCast(value >> 1));
    }

    pub fn more(self: *Reader) bool {
        return self.position < self.end;
    }
};

pub fn unescape(nal: []const u8, out: []u8) []u8 {
    var count: usize = 0;
    var zeros: usize = 0;
    for (nal) |byte| {
        if (count >= out.len) {
            break;
        }
        if (zeros >= 2 and byte == 3) {
            zeros = 0;
            continue;
        }
        out[count] = byte;
        count = count + 1;
        if (byte == 0) {
            zeros = zeros + 1;
        } else {
            zeros = 0;
        }
    }
    return out[0..count];
}

pub fn ceil_log2(value: u32) u32 {
    var bits_needed: u32 = 0;
    for (0..32) |step| {
        if ((@as(u64, 1) << @as(u6, @intCast(step))) >= value) {
            bits_needed = @intCast(step);
            break;
        }
    }
    return bits_needed;
}
