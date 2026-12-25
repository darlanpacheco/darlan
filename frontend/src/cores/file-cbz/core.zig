const viewer = @import("viewer");
const zip = @import("archive/zip.zig");

export const core_viewer_version: u32 = viewer.version;

pub const name = "Comic Book Archive";
pub const extension = "cbz";

const books_maximum: usize = 4096;

var books: []const viewer.Item = &.{};
var starts: [books_maximum + 1]usize = undefined;

pub fn open(list: []const viewer.Item) usize {
    books = list[0..@min(list.len, books_maximum)];
    starts[0] = 0;

    for (books, 0..) |book, index| {
        var pages: usize = 0;
        if (zip.open(book.data[0..book.size])) {
            pages = zip.get_count();
        }
        starts[index + 1] = starts[index] + pages;
    }

    return starts[books.len];
}

pub fn page(index: usize) ?[]const u8 {
    for (books, 0..) |book, number| {
        if (index >= starts[number + 1]) {
            continue;
        }
        if (!zip.open(book.data[0..book.size])) {
            return null;
        }
        return zip.extract(index - starts[number]);
    }
    return null;
}

pub fn release(bytes: []const u8) void {
    viewer.memory.free_bytes(@constCast(bytes));
}

pub fn close() void {
    books = &.{};
}
