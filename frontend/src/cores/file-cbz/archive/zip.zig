const std = @import("std");
const memory = @import("viewer").memory;

pub const Entry = struct {
    name_start: usize,
    name_length: usize,
    header_offset: usize,
    compressed_size: usize,
    size: usize,
    method: u16,
};

const entries_maximum = 16384;

var content: []const u8 = &.{};
var entries: [entries_maximum]Entry = undefined;
var entries_count: usize = 0;

pub fn get_count() usize {
    return entries_count;
}

pub fn open(data: []const u8) bool {
    content = data;
    entries_count = 0;

    if (data.len < 22) {
        return false;
    }

    const tail_size = @min(data.len, 65557);
    const tail_start = data.len - tail_size;
    var record: usize = 0;
    var found = false;

    for (0..tail_size - 21) |k| {
        const position = data.len - 22 - k;
        if (std.mem.readInt(u32, data[position..][0..4], .little) == 0x06054b50) {
            record = position;
            found = true;
            break;
        }
    }

    if (!found or record < tail_start) {
        return false;
    }

    const total: usize = std.mem.readInt(u16, data[record + 10 ..][0..2], .little);
    const directory_offset: usize = std.mem.readInt(u32, data[record + 16 ..][0..4], .little);

    if (directory_offset == 0xFFFFFFFF or directory_offset >= data.len) {
        return false;
    }

    var position = directory_offset;
    for (0..total) |_| {
        if (position + 46 > data.len or entries_count >= entries_maximum) {
            break;
        }
        if (std.mem.readInt(u32, data[position..][0..4], .little) != 0x02014b50) {
            break;
        }

        const flags = std.mem.readInt(u16, data[position + 8 ..][0..2], .little);
        const method = std.mem.readInt(u16, data[position + 10 ..][0..2], .little);
        const compressed_size: usize = std.mem.readInt(u32, data[position + 20 ..][0..4], .little);
        const size: usize = std.mem.readInt(u32, data[position + 24 ..][0..4], .little);
        const name_length: usize = std.mem.readInt(u16, data[position + 28 ..][0..2], .little);
        const extra_length: usize = std.mem.readInt(u16, data[position + 30 ..][0..2], .little);
        const comment_length: usize = std.mem.readInt(u16, data[position + 32 ..][0..2], .little);
        const header_offset: usize = std.mem.readInt(u32, data[position + 42 ..][0..4], .little);

        if (position + 46 + name_length > data.len) {
            break;
        }

        const name = data[position + 46 .. position + 46 + name_length];

        if (flags & 1 == 0 and is_picture(name)) {
            entries[entries_count] = .{
                .name_start = position + 46,
                .name_length = name_length,
                .header_offset = header_offset,
                .compressed_size = compressed_size,
                .size = size,
                .method = method,
            };
            entries_count = entries_count + 1;
        }

        position = position + 46 + name_length + extra_length + comment_length;
    }

    std.mem.sort(Entry, entries[0..entries_count], {}, entries_less);

    return entries_count > 0;
}

pub fn extract(index: usize) ?[]u8 {
    if (index >= entries_count) {
        return null;
    }

    const entry = entries[index];

    if (entry.header_offset + 30 > content.len) {
        return null;
    }
    if (std.mem.readInt(u32, content[entry.header_offset..][0..4], .little) != 0x04034b50) {
        return null;
    }

    const name_length: usize = std.mem.readInt(u16, content[entry.header_offset + 26 ..][0..2], .little);
    const extra_length: usize = std.mem.readInt(u16, content[entry.header_offset + 28 ..][0..2], .little);
    const data_start = entry.header_offset + 30 + name_length + extra_length;

    if (data_start + entry.compressed_size > content.len or entry.size == 0xFFFFFFFF) {
        return null;
    }

    const compressed = content[data_start .. data_start + entry.compressed_size];

    if (entry.method == 0) {
        if (compressed.len < entry.size) {
            return null;
        }
        const output = memory.allocate_bytes(entry.size);
        @memcpy(output, compressed[0..entry.size]);
        return output;
    }

    if (entry.method == 8) {
        const output = memory.allocate_bytes(entry.size);

        var input = std.Io.Reader.fixed(compressed);
        var window: [std.compress.flate.max_window_len]u8 = undefined;
        var decompress = std.compress.flate.Decompress.init(&input, .raw, &window);

        if (decompress.reader.readSliceAll(output)) |_| {
            return output;
        } else |_| {
            memory.free_bytes(output);
            return null;
        }
    }

    return null;
}

fn is_picture(path: []const u8) bool {
    const name = if (std.mem.findScalarLast(u8, path, '/')) |slash| path[slash + 1 ..] else path;

    if (name.len == 0 or name[0] == '.') {
        return false;
    }

    const dot = if (std.mem.findScalarLast(u8, name, '.')) |position| position else return false;
    const extension = name[dot + 1 ..];

    return std.ascii.eqlIgnoreCase(extension, "png") or std.ascii.eqlIgnoreCase(extension, "jpg") or std.ascii.eqlIgnoreCase(extension, "jpeg");
}

fn is_digit(character: u8) bool {
    return character >= '0' and character <= '9';
}

fn get_digits_end(text: []const u8, start_index: usize) usize {
    var end = start_index;

    for (0..text.len) |_| {
        if (end < text.len and is_digit(text[end])) {
            end = end + 1;
        } else {
            break;
        }
    }

    return end;
}

fn get_digits_start(text: []const u8, start_index: usize, end_index: usize) usize {
    var first = start_index;

    for (0..text.len) |_| {
        if (first + 1 < end_index and text[first] == '0') {
            first = first + 1;
        } else {
            break;
        }
    }

    return first;
}

fn name_less(left: []const u8, right: []const u8) bool {
    var i: usize = 0;
    var j: usize = 0;

    for (0..left.len + right.len + 1) |_| {
        if (i >= left.len or j >= right.len) {
            break;
        }

        if (is_digit(left[i]) and is_digit(right[j])) {
            const i_end = get_digits_end(left, i);
            const j_end = get_digits_end(right, j);
            const left_digits = left[get_digits_start(left, i, i_end)..i_end];
            const right_digits = right[get_digits_start(right, j, j_end)..j_end];

            if (left_digits.len != right_digits.len) {
                return left_digits.len < right_digits.len;
            }

            const order = std.mem.order(u8, left_digits, right_digits);
            if (order != .eq) {
                return order == .lt;
            }

            i = i_end;
            j = j_end;
        } else {
            const left_character = std.ascii.toLower(left[i]);
            const right_character = std.ascii.toLower(right[j]);

            if (left_character != right_character) {
                return left_character < right_character;
            }

            i = i + 1;
            j = j + 1;
        }
    }

    return (left.len - i) < (right.len - j);
}

fn entries_less(_: void, left: Entry, right: Entry) bool {
    return name_less(content[left.name_start .. left.name_start + left.name_length], content[right.name_start .. right.name_start + right.name_length]);
}
