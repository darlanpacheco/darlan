const pfs = @import("pfs.zig");

const MAX_KEYS: usize = 512;
const NAME_SIZE: usize = 48;

const Key = struct {
    name: [NAME_SIZE]u8 = @splat(0),
    name_length: usize = 0,
    bytes: [32]u8 = @splat(0),
    length: usize = 0,
};

pub const Keys = struct {
    list: [MAX_KEYS]Key = @splat(.{}),
    count: usize = 0,

    pub fn add(self: *Keys, name: []const u8, hex: []const u8) void {
        if (self.count >= MAX_KEYS or name.len > NAME_SIZE or hex.len > 64 or (hex.len & 1) != 0) {
            return;
        }
        var key: Key = .{};
        @memcpy(key.name[0..name.len], name);
        key.name_length = name.len;
        for (0..hex.len / 2) |i| {
            const high = nibble(hex[i * 2]);
            const low = nibble(hex[i * 2 + 1]);
            if (high > 15 or low > 15) {
                return;
            }
            key.bytes[i] = @intCast((high << 4) | low);
        }
        key.length = hex.len / 2;
        self.list[self.count] = key;
        self.count = self.count + 1;
    }

    pub fn load(self: *Keys, text: []const u8) void {
        var start: usize = 0;
        for (0..text.len + 1) |position| {
            if (position == text.len or text[position] == '\n') {
                self.parse_line(text[start..position]);
                start = position + 1;
            }
        }
    }

    fn parse_line(self: *Keys, raw: []const u8) void {
        var line = raw;
        if (line.len > 0 and line[line.len - 1] == '\r') {
            line = line[0 .. line.len - 1];
        }
        var split: usize = line.len;
        for (0..line.len) |i| {
            if (line[i] == '=') {
                split = i;
                break;
            }
        }
        if (split >= line.len) {
            return;
        }
        self.add(trim(line[0..split]), trim(line[split + 1 ..]));
    }

    pub fn get(self: *const Keys, name: []const u8) ?[]const u8 {
        for (0..self.count) |i| {
            const key = &self.list[i];
            if (pfs.equal(key.name[0..key.name_length], name)) {
                return key.bytes[0..key.length];
            }
        }
        return null;
    }

    pub fn get_indexed(self: *const Keys, prefix: []const u8, index: u8) ?[]const u8 {
        var name: [NAME_SIZE]u8 = undefined;
        if (prefix.len + 3 > NAME_SIZE) {
            return null;
        }
        @memcpy(name[0..prefix.len], prefix);
        const digits = "0123456789abcdef";
        name[prefix.len] = '_';
        name[prefix.len + 1] = digits[index >> 4];
        name[prefix.len + 2] = digits[index & 15];
        return self.get(name[0 .. prefix.len + 3]);
    }

    pub fn get16(self: *const Keys, prefix: []const u8, index: u8) ?[16]u8 {
        const bytes = if (self.get_indexed(prefix, index)) |value| value else return null;
        if (bytes.len != 16) {
            return null;
        }
        return bytes[0..16].*;
    }
};

fn nibble(c: u8) u8 {
    if (c >= '0' and c <= '9') {
        return c - '0';
    }
    if (c >= 'a' and c <= 'f') {
        return c - 'a' + 10;
    }
    if (c >= 'A' and c <= 'F') {
        return c - 'A' + 10;
    }
    return 0xFF;
}

fn trim(text: []const u8) []const u8 {
    var start: usize = 0;
    var end: usize = text.len;
    for (0..text.len) |_| {
        if (start < end and (text[start] == ' ' or text[start] == '\t')) {
            start = start + 1;
        }
    }
    for (0..text.len) |_| {
        if (end > start and (text[end - 1] == ' ' or text[end - 1] == '\t')) {
            end = end - 1;
        }
    }
    return text[start..end];
}
