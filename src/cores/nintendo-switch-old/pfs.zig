pub const Entry = struct {
    name_offset: u32,
    offset: u64,
    size: u64,
};

pub const Container = struct {
    data: []const u8,
    count: u32,
    table_offset: usize,
    string_offset: usize,
    body_offset: usize,
    entry_size: usize,
    hashed: bool,

    pub fn entry(self: *const Container, index: u32) Entry {
        const base = self.table_offset + @as(usize, index) * self.entry_size;
        return .{
            .offset = read_u64(self.data, base),
            .size = read_u64(self.data, base + 8),
            .name_offset = read_u32(self.data, base + 16),
        };
    }

    pub fn name(self: *const Container, index: u32) []const u8 {
        const start = self.string_offset + self.entry(index).name_offset;
        var end = start;
        for (0..4096) |_| {
            if (end >= self.data.len or self.data[end] == 0) {
                break;
            }
            end = end + 1;
        }
        return self.data[start..end];
    }

    pub fn bytes(self: *const Container, index: u32) []const u8 {
        const item = self.entry(index);
        const start = self.body_offset + @as(usize, @intCast(item.offset));
        return self.data[start .. start + @as(usize, @intCast(item.size))];
    }

    pub fn find(self: *const Container, wanted: []const u8) ?u32 {
        for (0..self.count) |index| {
            const current: u32 = @intCast(index);
            if (equal(self.name(current), wanted)) {
                return current;
            }
        }
        return null;
    }
};

pub fn read_u32(data: []const u8, offset: usize) u32 {
    return @as(u32, data[offset]) | (@as(u32, data[offset + 1]) << 8) | (@as(u32, data[offset + 2]) << 16) | (@as(u32, data[offset + 3]) << 24);
}

pub fn read_u64(data: []const u8, offset: usize) u64 {
    return @as(u64, read_u32(data, offset)) | (@as(u64, read_u32(data, offset + 4)) << 32);
}

pub fn equal(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) {
        return false;
    }
    for (0..a.len) |index| {
        if (a[index] != b[index]) {
            return false;
        }
    }
    return true;
}

pub fn ends_with(text: []const u8, suffix: []const u8) bool {
    if (text.len < suffix.len) {
        return false;
    }
    return equal(text[text.len - suffix.len ..], suffix);
}

pub fn open(data: []const u8) ?Container {
    if (data.len < 16) {
        return null;
    }
    const hashed = equal(data[0..4], "HFS0");
    if (!hashed and !equal(data[0..4], "PFS0")) {
        return null;
    }
    const count = read_u32(data, 4);
    const string_size = read_u32(data, 8);
    const entry_size: usize = if (hashed) 0x40 else 0x18;
    const table_end = 16 + @as(usize, count) * entry_size;
    if (table_end + string_size > data.len) {
        return null;
    }
    return .{
        .data = data,
        .count = count,
        .table_offset = 16,
        .string_offset = table_end,
        .body_offset = table_end + string_size,
        .entry_size = entry_size,
        .hashed = hashed,
    };
}
