// The auto save state: one file per core and game, written when the game is closed.
const std = @import("std");
const api = @import("platform");

pub const Blob = extern struct {
    data: [*]const u8,
    size: usize,
};

const Header = extern struct {
    magic: [8]u8,
    version: u32,
    content: u32,
    save: u32,
    data: u32,
};

const MAGIC = "FRNTSTAT".*;
const VERSION: u32 = 1;

var path_buffer: [1024]u8 = undefined;
var path: []const u8 = "";
var content_crc: u32 = 0;

pub fn start(core: []const u8, game: []const u8, content: []const u8) void {
    const home = api.file.get_home();
    var directory_buffer: [1024]u8 = undefined;
    for ([_][]const u8{ "/.config", "/.config/frontend", "/.config/frontend/autosaves" }) |directory| {
        api.file.make_directory(std.fmt.bufPrint(&directory_buffer, "{s}{s}", .{ home, directory }) catch @panic("autosave directory error"));
    }
    api.file.make_directory(std.fmt.bufPrint(&directory_buffer, "{s}/.config/frontend/autosaves/{s}", .{ home, core }) catch @panic("autosave directory error"));
    path = std.fmt.bufPrint(&path_buffer, "{s}/.config/frontend/autosaves/{s}/{s}.autosave", .{ home, core, game }) catch @panic("state path error");
    content_crc = identity(content);
}

// The size and pieces spread over the file: a disc is gigabytes, too much to read whole at every start.
fn identity(content: []const u8) u32 {
    var crc = std.hash.Crc32.init();
    crc.update(std.mem.asBytes(&@as(u64, content.len)));
    const piece = 64 * 1024;
    const pieces = 32;
    if (content.len <= piece * pieces) {
        crc.update(content);
    } else {
        for (0..pieces) |number| {
            const offset = (content.len - piece) / (pieces - 1) * number;
            crc.update(content[offset..][0..piece]);
        }
    }
    return crc.final();
}

// `save` is the battery save the state goes with: a state older than the save is left alone,
// so loading it never takes back what was saved in the game.
pub fn load(save: []const u8, set_state: *const fn ([*]const u8, usize) callconv(.c) bool) void {
    if (!api.file.exists(path)) {
        return;
    }
    const file = api.file.read(path);
    defer api.file.free(file);
    if (file.len < @sizeOf(Header)) {
        api.global.print("state file is broken, not loaded");
        return;
    }
    var header: Header = undefined;
    @memcpy(std.mem.asBytes(&header), file[0..@sizeOf(Header)]);
    const data = file[@sizeOf(Header)..];
    if (!std.mem.eql(u8, &header.magic, &MAGIC) or header.version != VERSION or header.data != std.hash.Crc32.hash(data)) {
        api.global.print("state file is broken, not loaded");
        return;
    }
    if (header.content != content_crc) {
        api.global.print("the state is of another game file, not loaded");
        return;
    }
    if (header.save != std.hash.Crc32.hash(save)) {
        api.global.print("the save is not the one of the state, state not loaded");
        return;
    }
    if (!set_state(data.ptr, data.len)) {
        api.global.print("the state does not fit this core or its resolution, not loaded");
    }
}

pub fn write(save: []const u8, data: []const u8) void {
    const file = std.heap.page_allocator.alloc(u8, @sizeOf(Header) + data.len) catch @panic("state memory error");
    defer std.heap.page_allocator.free(file);
    const header: Header = .{
        .magic = MAGIC,
        .version = VERSION,
        .content = content_crc,
        .save = std.hash.Crc32.hash(save),
        .data = std.hash.Crc32.hash(data),
    };
    @memcpy(file[0..@sizeOf(Header)], std.mem.asBytes(&header));
    @memcpy(file[@sizeOf(Header)..], data);

    var temporary_buffer: [1028]u8 = undefined;
    const temporary = std.fmt.bufPrint(&temporary_buffer, "{s}.tmp", .{path}) catch @panic("state path error");
    api.file.write(temporary, file);
    api.file.rename(temporary, path);
}
