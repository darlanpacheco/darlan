const std = @import("std");
const api = @import("platform");

pub const Upscaling = enum { off, on };
pub const Antialiasing = enum { off, on };
pub const Stretch = enum { off, on };
pub const Fullscreen = enum { off, on };
pub const Vsync = enum { off, on };
pub const AutoState = enum { off, on };

pub const Options = struct {
    upscaling: Upscaling = .off,
    fsr_sharpening: f32 = 0.5,
    antialiasing: Antialiasing = .off,
    resolution_scaled: Stretch = .off,
    resolution: u32 = 1080,
    anisotropic: u32 = 1,
    stretch: Stretch = .off,
    fullscreen: Fullscreen = .off,
    vsync: Vsync = .on,
    fps: u32 = 60,
    auto_save_state: AutoState = .off,
    auto_load_state: AutoState = .off,
};

const Definition = struct {
    key: []const u8,
    values: []const []const u8,
    default: usize,
};

const off_on = [_][]const u8{ "OFF", "ON" };
const sharpening_values = [_][]const u8{ "25%", "50%", "75%", "100%" };
const resolution_index = 4;
const resolution_minimum = 120;
const resolution_maximum = 4320;
const anisotropic_values = [_][]const u8{ "OFF", "2x", "4x", "8x", "16x" };
const fps_values = [_][]const u8{ "30", "60", "75", "90", "120", "144", "165", "240", "OFF" };
const fps_numbers = [_]u32{ 30, 60, 75, 90, 120, 144, 165, 240, 0 };

const definitions = [_]Definition{
    .{ .key = "UPSCALING", .values = &off_on, .default = 0 },
    .{ .key = "UPSCALING-SHARPENING", .values = &sharpening_values, .default = 1 },
    .{ .key = "ANTIALIASING", .values = &off_on, .default = 0 },
    .{ .key = "RESOLUTION-SCALED", .values = &off_on, .default = 0 },
    .{ .key = "RESOLUTION", .values = &.{}, .default = 0 },
    .{ .key = "ANISOTROPIC", .values = &anisotropic_values, .default = 0 },
    .{ .key = "STRETCH", .values = &off_on, .default = 0 },
    .{ .key = "FULLSCREEN", .values = &off_on, .default = 0 },
    .{ .key = "VSYNC", .values = &off_on, .default = 1 },
    .{ .key = "FPS", .values = &fps_values, .default = 1 },
    .{ .key = "AUTO-SAVE-STATE", .values = &off_on, .default = 0 },
    .{ .key = "AUTO-LOAD-STATE", .values = &off_on, .default = 0 },
};

const default_contents =
    \\UPSCALING = ON
    \\UPSCALING-SHARPENING = 100%
    \\ANTIALIASING = OFF
    \\RESOLUTION-SCALED = OFF
    \\RESOLUTION = 1080
    \\ANISOTROPIC = 16x
    \\STRETCH = OFF
    \\FULLSCREEN = OFF
    \\VSYNC = ON
    \\FPS = 60
    \\AUTO-SAVE-STATE = OFF
    \\AUTO-LOAD-STATE = OFF
    \\
;

const lines_maximum = 1024;

pub var current: Options = .{};

var path_buffer: [1024]u8 = undefined;
var path: []const u8 = "";

pub fn start() void {
    const home = api.file.get_home();

    var directory_buffer: [1024]u8 = undefined;
    const directories = [_][]const u8{ "/.config", "/.config/frontend" };

    for (directories) |directory| {
        if (std.fmt.bufPrint(&directory_buffer, "{s}{s}", .{ home, directory })) |directory_path| {
            api.file.make_directory(directory_path);
        } else |_| {
            @panic("options directory error");
        }
    }

    path = if (std.fmt.bufPrint(&path_buffer, "{s}/.config/frontend/options.ini", .{home})) |unwrapped| unwrapped else |_| @panic("options path error");

    if (!api.file.exists(path)) {
        api.file.write(path, default_contents);
    }

    const contents = api.file.read(path);
    defer api.file.free(contents);

    current = parse(contents);
}

pub fn parse(contents: []const u8) Options {
    var options: Options = .{};
    var remaining = contents;

    for (0..lines_maximum) |_| {
        if (remaining.len == 0) {
            break;
        }

        var line = remaining;
        remaining = "";

        if (std.mem.indexOfScalar(u8, line, '\n')) |end| {
            remaining = line[end + 1 ..];
            line = line[0..end];
        }

        apply_line(&options, std.mem.trim(u8, line, " \t\r"));
    }

    return options;
}

pub fn apply_argument(argument: []const u8) void {
    var buffer: [512]u8 = undefined;

    if (std.mem.startsWith(u8, argument, "-f=")) {
        if (std.fmt.bufPrint(&buffer, "FULLSCREEN={s}", .{argument[3..]})) |line| {
            apply_line(&current, line);
        } else |_| {
            print_warning("option too long", argument);
        }
    } else if (std.mem.startsWith(u8, argument, "--")) {
        apply_line(&current, argument[2..]);
    } else {
        print_warning("unknown argument", argument);
    }
}

pub fn print_list() void {
    var buffer: [512]u8 = undefined;

    var number_buffer: [16]u8 = undefined;

    for (definitions, 0..) |definition, index| {
        var text: []const u8 = "";
        text = if (std.fmt.bufPrint(&buffer, "{s}\t{s}\t{s}\t", .{ definition.key, value_text(&current, index, &number_buffer), default_text(index) })) |line| line else |_| continue;

        var length = text.len;
        for (definition.values, 0..) |value, value_index| {
            if (value_index > 0) {
                buffer[length] = '|';
                length = length + 1;
            }
            @memcpy(buffer[length .. length + value.len], value);
            length = length + value.len;
        }

        api.global.print(buffer[0..length]);
    }
}

pub fn save(assignment: []const u8) void {
    const separator = if (std.mem.indexOfScalar(u8, assignment, '=')) |unwrapped| unwrapped else {
        print_warning("error: --set needs KEY=VALUE", assignment);
        return;
    };

    const key = std.mem.trim(u8, assignment[0..separator], " \t");
    const value = std.mem.trim(u8, assignment[separator + 1 ..], " \t");

    const index = if (find_definition(key)) |found| found else {
        print_warning("error: unknown option", key);
        return;
    };
    var number_buffer: [16]u8 = undefined;
    var written: ?[]const u8 = null;

    if (index == resolution_index) {
        if (parse_resolution(value)) |number| {
            written = std.fmt.bufPrint(&number_buffer, "{d}", .{number}) catch unreachable;
        }
    } else if (find_value(definitions[index], value)) |found| {
        written = definitions[index].values[found];
    }

    const text_value = if (written) |found| found else {
        print_warning("error: invalid value", value);
        return;
    };

    const contents = api.file.read(path);
    defer api.file.free(contents);

    const output = if (std.heap.page_allocator.alloc(u8, contents.len + 256)) |unwrapped| unwrapped else |_| @panic("options memory error");
    defer std.heap.page_allocator.free(output);

    var length: usize = 0;
    var replaced = false;
    var remaining: []const u8 = contents;

    for (0..lines_maximum) |_| {
        if (remaining.len == 0) {
            break;
        }

        var line = remaining;
        remaining = "";
        if (std.mem.indexOfScalar(u8, line, '\n')) |end| {
            remaining = line[end + 1 ..];
            line = line[0..end];
        }

        const trimmed = std.mem.trim(u8, line, " \t\r");
        var matches = false;
        if (trimmed.len > 0 and trimmed[0] != '#' and trimmed[0] != ';') {
            if (std.mem.indexOfScalar(u8, trimmed, '=')) |equals| {
                matches = std.ascii.eqlIgnoreCase(std.mem.trim(u8, trimmed[0..equals], " \t"), definitions[index].key);
            }
        }

        if (matches) {
            length = append_assignment(output, length, index, text_value);
            replaced = true;
        } else {
            @memcpy(output[length .. length + line.len], line);
            output[length + line.len] = '\n';
            length = length + line.len + 1;
        }
    }

    if (!replaced) {
        length = append_assignment(output, length, index, text_value);
    }

    api.file.write(path, output[0..length]);

    var buffer: [256]u8 = undefined;
    if (std.fmt.bufPrint(&buffer, "{s}\t{s}", .{ definitions[index].key, text_value })) |text| {
        api.global.print(text);
    } else |_| {}
}

fn append_assignment(output: []u8, offset: usize, index: usize, value: []const u8) usize {
    const text = if (std.fmt.bufPrint(output[offset..], "{s} = {s}\n", .{ definitions[index].key, value })) |written| written else |_| @panic("options buffer error");
    return offset + text.len;
}

fn find_definition(key: []const u8) ?usize {
    for (definitions, 0..) |definition, index| {
        if (std.ascii.eqlIgnoreCase(key, definition.key)) {
            return index;
        }
    }
    return null;
}

fn find_value(definition: Definition, value: []const u8) ?usize {
    for (definition.values, 0..) |candidate, index| {
        if (std.ascii.eqlIgnoreCase(value, candidate)) {
            return index;
        }
    }
    return null;
}

fn find_fps_index(fps: u32) usize {
    for (fps_numbers, 0..) |number, index| {
        if (number == fps) {
            return index;
        }
    }
    return 1;
}

fn parse_resolution(value: []const u8) ?u32 {
    const number = std.fmt.parseInt(u32, value, 10) catch return null;

    if (number < resolution_minimum or number > resolution_maximum) {
        return null;
    }

    return number;
}

fn default_text(index: usize) []const u8 {
    if (index == resolution_index) {
        return std.fmt.comptimePrint("{d}", .{(Options{}).resolution});
    }

    return definitions[index].values[definitions[index].default];
}

fn value_text(options: *const Options, index: usize, buffer: *[16]u8) []const u8 {
    if (index == resolution_index) {
        return std.fmt.bufPrint(buffer, "{d}", .{options.resolution}) catch unreachable;
    }

    return definitions[index].values[get_value_index(options, index)];
}

fn set_value_index(options: *Options, index: usize, value_index: usize) void {
    switch (index) {
        0 => options.upscaling = @enumFromInt(value_index),
        1 => options.fsr_sharpening = @as(f32, @floatFromInt(value_index + 1)) / 4,
        2 => options.antialiasing = @enumFromInt(value_index),
        3 => options.resolution_scaled = @enumFromInt(value_index),
        5 => options.anisotropic = if (value_index == 0) 1 else @as(u32, 1) << @intCast(value_index),
        6 => options.stretch = @enumFromInt(value_index),
        7 => options.fullscreen = @enumFromInt(value_index),
        8 => options.vsync = @enumFromInt(value_index),
        9 => options.fps = fps_numbers[value_index],
        10 => options.auto_save_state = @enumFromInt(value_index),
        11 => options.auto_load_state = @enumFromInt(value_index),
        else => {},
    }
}

fn get_value_index(options: *const Options, index: usize) usize {
    return switch (index) {
        0 => @intFromEnum(options.upscaling),
        1 => @as(usize, @intFromFloat(@round(options.fsr_sharpening * 4))) - 1,
        2 => @intFromEnum(options.antialiasing),
        3 => @intFromEnum(options.resolution_scaled),
        5 => if (options.anisotropic == 1) 0 else @as(usize, @ctz(options.anisotropic)),
        6 => @intFromEnum(options.stretch),
        7 => @intFromEnum(options.fullscreen),
        8 => @intFromEnum(options.vsync),
        9 => find_fps_index(options.fps),
        10 => @intFromEnum(options.auto_save_state),
        11 => @intFromEnum(options.auto_load_state),
        else => 0,
    };
}

fn apply_line(options: *Options, line: []const u8) void {
    if (line.len == 0 or line[0] == '#' or line[0] == ';') {
        return;
    }

    const separator = if (std.mem.indexOfScalar(u8, line, '=')) |unwrapped| unwrapped else {
        print_warning("options line without '='", line);
        return;
    };

    const key = std.mem.trim(u8, line[0..separator], " \t");
    const value = std.mem.trim(u8, line[separator + 1 ..], " \t");

    const index = if (find_definition(key)) |found| found else {
        print_warning("unknown option", key);
        return;
    };

    if (index == resolution_index) {
        if (parse_resolution(value)) |number| {
            options.resolution = number;
            return;
        }
    }

    if (index != resolution_index and find_value(definitions[index], value) != null) {
        set_value_index(options, index, find_value(definitions[index], value).?);
    } else {
        var buffer: [512]u8 = undefined;
        if (std.fmt.bufPrint(&buffer, "{s} does not accept", .{definitions[index].key})) |message| {
            print_warning(message, value);
        } else |_| {
            print_warning("invalid value", value);
        }
    }
}

fn print_warning(message: []const u8, detail: []const u8) void {
    var buffer: [512]u8 = undefined;

    if (std.fmt.bufPrint(&buffer, "{s}: {s}", .{ message, detail })) |text| {
        api.global.print(text);
    } else |_| {
        api.global.print(message);
    }
}

pub fn print_current() void {
    var buffer: [512]u8 = undefined;
    var length: usize = 0;

    var number_buffer: [16]u8 = undefined;
    const prefix = "options:";
    @memcpy(buffer[0..prefix.len], prefix);
    length = prefix.len;

    for (definitions, 0..) |definition, index| {
        const text = if (std.fmt.bufPrint(buffer[length..], " {s}={s}", .{ definition.key, value_text(&current, index, &number_buffer) })) |written| written else |_| break;
        length = length + text.len;
    }

    api.global.print(buffer[0..length]);
}
