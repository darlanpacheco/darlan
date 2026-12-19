const viewer = @import("viewer");

export const core_viewer_version: u32 = viewer.version;

pub const name = "Image Viewer";
pub const extension = "png jpg jpeg webp";

var items: []const viewer.Item = &.{};

pub fn open(list: []const viewer.Item) usize {
    items = list;
    return list.len;
}

pub fn page(index: usize) ?[]const u8 {
    return items[index].data[0..items[index].size];
}

pub fn release(_: []const u8) void {}

pub fn close() void {
    items = &.{};
}
