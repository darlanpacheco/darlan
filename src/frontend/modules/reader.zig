const std = @import("std");
const api = @import("platform");
const image = api.global.image;

const files_maximum = 8192;
const entries_maximum = 16384;
const path_maximum = 1024;
const scroll_speed: f32 = 900;

const Kind = enum { none, picture, archive };

const Name = struct {
    start: usize,
    length: usize,
};

const Entry = struct {
    name_start: usize,
    name_length: usize,
    header_offset: usize,
    compressed_size: usize,
    size: usize,
    method: u16,
};

var folder_path: [path_maximum]u8 = undefined;
var folder_length: usize = 0;

var names_data: []u8 = &.{};
var files: [files_maximum]Name = undefined;
var files_count: usize = 0;
var file_index: usize = 0;
var file_path: [path_maximum]u8 = undefined;
var file_length: usize = 0;

var archive_directory: []u8 = &.{};
var entries: [entries_maximum]Entry = undefined;
var entries_count: usize = 0;

var page_index: i32 = 0;
var page_count: i32 = 0;

var page_pixels: ?[*]u32 = null;
var page_width: u32 = 0;
var page_height: u32 = 0;
var crop_pixels: []u32 = &.{};

var scroll: f32 = 0;
var buttons_last: u16 = 0;
var loaded = false;

pub fn start(path: []const u8) void {
    if (path.len >= path_maximum) {
        @panic("reader path error");
    }

    @memcpy(folder_path[0..path.len], path);
    folder_length = path.len;

    names_data = api.file.list_directory(path);

    var position: usize = 0;
    files_count = 0;
    for (0..names_data.len) |_| {
        if (position >= names_data.len or files_count >= files_maximum) {
            break;
        }

        const name = std.mem.sliceTo(names_data[position..], 0);

        if (get_kind(name) == .archive) {
            files[files_count] = .{ .start = position, .length = name.len };
            files_count = files_count + 1;
        }

        position = position + name.len + 1;
    }

    std.mem.sort(Name, files[0..files_count], {}, files_less);

    if (files_count == 0) {
        api.global.print("no pages");
        return;
    }

    loaded = true;
    file_index = 0;
    open_file(0);
    page_index = 0;

    if (page_count == 0) {
        _ = move(1);
    }

    load_page();
}

pub fn stop() void {
    free_page();

    if (archive_directory.len > 0) {
        api.file.free(archive_directory);
        archive_directory = &.{};
    }
    if (names_data.len > 0) {
        api.file.free(names_data);
        names_data = &.{};
    }
    if (crop_pixels.len > 0) {
        std.heap.page_allocator.free(crop_pixels);
        crop_pixels = &.{};
    }

    loaded = false;
}

pub fn get_loaded() bool {
    return loaded;
}

pub fn run(window: api.api, delta_time: f32, window_size: [2]i32) void {
    step(api.input.get_joypad(window), delta_time, window_size);
}

pub fn step(buttons: u16, delta_time: f32, window_size: [2]i32) void {
    if (!loaded) {
        return;
    }

    const pressed = buttons & ~buttons_last;
    buttons_last = buttons;

    var changed = false;

    if (pressed & (@as(u16, 1) << 7) != 0) {
        changed = move(1);
    } else if (pressed & (@as(u16, 1) << 6) != 0) {
        changed = move(-1);
    }

    if (changed) {
        load_page();
        scroll = 0;
    }

    if (buttons & (@as(u16, 1) << 5) != 0) {
        scroll = scroll + scroll_speed * delta_time;
    }
    if (buttons & (@as(u16, 1) << 4) != 0) {
        scroll = scroll - scroll_speed * delta_time;
    }

    scroll = std.math.clamp(scroll, 0, get_scroll_maximum(window_size));
}

pub fn get_frame(window_size: [2]i32) ?api.gpu.Frame {
    const pixels = if (page_pixels) |unwrapped| unwrapped else return null;

    if (window_size[0] <= 0 or window_size[1] <= 0) {
        return null;
    }

    const count = @as(usize, page_width) * @as(usize, page_height);
    const width: f32 = @floatFromInt(page_width);
    const height: f32 = @floatFromInt(page_height);

    if (get_scroll_maximum(window_size) <= 0) {
        return .{
            .pixels = pixels[0..count],
            .width = page_width,
            .height = page_height,
            .aspect = width / height,
        };
    }

    const window_width: f32 = @floatFromInt(window_size[0]);
    const window_height: f32 = @floatFromInt(window_size[1]);
    const scale = window_width / width;

    const rows_wanted: u32 = @intFromFloat(@round(window_height / scale));
    const rows = std.math.clamp(rows_wanted, 1, page_height);
    const start_wanted: u32 = @intFromFloat(@round(scroll / scale));
    const first = @min(start_wanted, page_height - rows);

    const crop_count = @as(usize, page_width) * @as(usize, rows);

    if (crop_pixels.len < crop_count) {
        if (crop_pixels.len > 0) {
            std.heap.page_allocator.free(crop_pixels);
        }
        crop_pixels = if (std.heap.page_allocator.alloc(u32, crop_count)) |unwrapped| unwrapped else |_| @panic("reader memory error");
    }

    const offset = @as(usize, first) * @as(usize, page_width);
    @memcpy(crop_pixels[0..crop_count], pixels[offset .. offset + crop_count]);

    return .{
        .pixels = crop_pixels[0..crop_count],
        .width = page_width,
        .height = rows,
        .aspect = window_width / window_height,
    };
}

fn get_scroll_maximum(window_size: [2]i32) f32 {
    if (page_pixels == null or page_width == 0 or page_height == 0) {
        return 0;
    }
    if (page_height <= page_width) {
        return 0;
    }

    const width: f32 = @floatFromInt(page_width);
    const height: f32 = @floatFromInt(page_height);
    const window_width: f32 = @floatFromInt(window_size[0]);
    const window_height: f32 = @floatFromInt(window_size[1]);

    const scaled_height = height * window_width / width;

    return @max(scaled_height - window_height, 0);
}

fn get_kind(name: []const u8) Kind {
    if (name.len == 0 or name[0] == '.') {
        return .none;
    }

    const dot = if (std.mem.findScalarLast(u8, name, '.')) |unwrapped| unwrapped else return .none;
    const extension = name[dot + 1 ..];

    if (std.ascii.eqlIgnoreCase(extension, "png") or std.ascii.eqlIgnoreCase(extension, "jpg") or std.ascii.eqlIgnoreCase(extension, "jpeg")) {
        return .picture;
    }
    if (std.ascii.eqlIgnoreCase(extension, "cbz")) {
        return .archive;
    }

    return .none;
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

fn files_less(_: void, left: Name, right: Name) bool {
    return name_less(names_data[left.start .. left.start + left.length], names_data[right.start .. right.start + right.length]);
}

fn entries_less(_: void, left: Entry, right: Entry) bool {
    return name_less(archive_directory[left.name_start .. left.name_start + left.name_length], archive_directory[right.name_start .. right.name_start + right.name_length]);
}

fn allocate(size: usize) []u8 {
    return if (std.heap.page_allocator.alloc(u8, size)) |unwrapped| unwrapped else |_| @panic("reader memory error");
}

fn open_file(index: usize) void {
    file_index = index;

    const name = names_data[files[index].start .. files[index].start + files[index].length];
    const joined = if (std.fmt.bufPrint(&file_path, "{s}/{s}", .{ folder_path[0..folder_length], name })) |unwrapped| unwrapped else |_| @panic("reader path error");
    file_length = joined.len;

    if (archive_directory.len > 0) {
        api.file.free(archive_directory);
        archive_directory = &.{};
    }
    entries_count = 0;

    read_archive();
    page_count = @intCast(entries_count);
}

fn read_archive() void {
    const path = file_path[0..file_length];
    const size = api.file.get_size(path);

    if (size < 22) {
        return;
    }

    var tail: [65557]u8 = undefined;
    const tail_size = @min(size, tail.len);

    if (!api.file.read_range(path, size - tail_size, tail[0..tail_size])) {
        return;
    }

    var record: usize = 0;
    var found = false;
    for (0..tail_size - 21) |k| {
        const position = tail_size - 22 - k;
        if (std.mem.readInt(u32, tail[position..][0..4], .little) == 0x06054b50) {
            record = position;
            found = true;
            break;
        }
    }

    if (!found) {
        return;
    }

    const total: usize = std.mem.readInt(u16, tail[record + 10 ..][0..2], .little);
    const directory_size: usize = std.mem.readInt(u32, tail[record + 12 ..][0..4], .little);
    const directory_offset: usize = std.mem.readInt(u32, tail[record + 16 ..][0..4], .little);

    if (directory_size == 0 or directory_size == 0xFFFFFFFF or directory_offset == 0xFFFFFFFF) {
        return;
    }

    const directory = allocate(directory_size);
    if (!api.file.read_range(path, directory_offset, directory)) {
        std.heap.page_allocator.free(directory);
        return;
    }
    archive_directory = directory;

    var position: usize = 0;
    for (0..total) |_| {
        if (position + 46 > directory.len or entries_count >= entries_maximum) {
            break;
        }
        if (std.mem.readInt(u32, directory[position..][0..4], .little) != 0x02014b50) {
            break;
        }

        const flags = std.mem.readInt(u16, directory[position + 8 ..][0..2], .little);
        const method = std.mem.readInt(u16, directory[position + 10 ..][0..2], .little);
        const compressed_size: usize = std.mem.readInt(u32, directory[position + 20 ..][0..4], .little);
        const uncompressed_size: usize = std.mem.readInt(u32, directory[position + 24 ..][0..4], .little);
        const name_length: usize = std.mem.readInt(u16, directory[position + 28 ..][0..2], .little);
        const extra_length: usize = std.mem.readInt(u16, directory[position + 30 ..][0..2], .little);
        const comment_length: usize = std.mem.readInt(u16, directory[position + 32 ..][0..2], .little);
        const header_offset: usize = std.mem.readInt(u32, directory[position + 42 ..][0..4], .little);

        if (position + 46 + name_length > directory.len) {
            break;
        }

        const name = directory[position + 46 .. position + 46 + name_length];
        const base = if (std.mem.findScalarLast(u8, name, '/')) |slash| name[slash + 1 ..] else name;

        if (flags & 1 == 0 and get_kind(base) == .picture) {
            entries[entries_count] = .{
                .name_start = position + 46,
                .name_length = name_length,
                .header_offset = header_offset,
                .compressed_size = compressed_size,
                .size = uncompressed_size,
                .method = method,
            };
            entries_count = entries_count + 1;
        }

        position = position + 46 + name_length + extra_length + comment_length;
    }

    std.mem.sort(Entry, entries[0..entries_count], {}, entries_less);
}

fn move(delta: i32) bool {
    const start_file = file_index;
    const start_page = page_index;

    for (0..files_count + 1) |_| {
        if (delta > 0) {
            if (page_index + 1 < page_count) {
                page_index = page_index + 1;
                return true;
            }
            if (file_index + 1 >= files_count) {
                break;
            }

            open_file(file_index + 1);
            page_index = 0;

            if (page_count > 0) {
                return true;
            }
        } else {
            if (page_index > 0) {
                page_index = page_index - 1;
                return true;
            }
            if (file_index == 0) {
                break;
            }

            open_file(file_index - 1);
            page_index = page_count - 1;

            if (page_count > 0) {
                return true;
            }
        }
    }

    if (file_index != start_file) {
        open_file(start_file);
    }
    page_index = start_page;

    return false;
}

fn free_page() void {
    if (page_pixels) |pixels| {
        image.stbi_image_free(pixels);
        page_pixels = null;
    }

    page_width = 0;
    page_height = 0;
}

fn load_page() void {
    free_page();

    if (page_index < 0 or page_index >= page_count) {
        return;
    }

    load_entry(entries[@intCast(page_index)]);
}

fn load_entry(entry: Entry) void {
    var header: [30]u8 = undefined;
    const path = file_path[0..file_length];

    if (!api.file.read_range(path, entry.header_offset, &header)) {
        return;
    }
    if (std.mem.readInt(u32, header[0..4], .little) != 0x04034b50) {
        return;
    }

    const name_length: usize = std.mem.readInt(u16, header[26..28], .little);
    const extra_length: usize = std.mem.readInt(u16, header[28..30], .little);
    const data_offset = entry.header_offset + 30 + name_length + extra_length;

    const compressed = allocate(entry.compressed_size);
    defer std.heap.page_allocator.free(compressed);

    if (!api.file.read_range(path, data_offset, compressed)) {
        return;
    }

    if (entry.method == 0) {
        decode(compressed);
    } else if (entry.method == 8) {
        const output = allocate(entry.size);
        defer std.heap.page_allocator.free(output);

        var input = std.Io.Reader.fixed(compressed);
        var window: [std.compress.flate.max_window_len]u8 = undefined;
        var decompress = std.compress.flate.Decompress.init(&input, .raw, &window);

        if (decompress.reader.readSliceAll(output)) |_| {
            decode(output);
        } else |_| {
            return;
        }
    }
}

fn decode(data: []const u8) void {
    var width: c_int = 0;
    var height: c_int = 0;
    var channels: c_int = 0;

    const result = image.stbi_load_from_memory(data.ptr, @intCast(data.len), &width, &height, &channels, 4);
    if (result == null) {
        return;
    }

    const count = @as(usize, @intCast(width)) * @as(usize, @intCast(height));
    const pixels: [*]u32 = @ptrCast(@alignCast(result));

    for (0..count) |index| {
        const pixel = pixels[index];
        const red = pixel & 0xFF;
        const green = (pixel >> 8) & 0xFF;
        const blue = (pixel >> 16) & 0xFF;

        pixels[index] = 0xFF000000 | (red << 16) | (green << 8) | blue;
    }

    page_pixels = pixels;
    page_width = @intCast(width);
    page_height = @intCast(height);
}
