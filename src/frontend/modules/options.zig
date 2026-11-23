const std = @import("std");
const api = @import("platform");

pub const Upscaling = enum { off, fsr };
pub const Antialiasing = enum { off, fxaa };
pub const Stretch = enum { off, on };

pub const Options = struct {
    upscaling: Upscaling = .off,
    fsr_sharpening: f32 = 0.5,
    antialiasing: Antialiasing = .off,
    resolution_scale: u32 = 1,
    anisotropic: u32 = 1,
    stretch: Stretch = .off,
};

const default_contents =
    \\UPSCALING = FSR
    \\FSR-SHARPENING = 100%
    \\ANTIALIASING = OFF
    \\RESOLUTION-SCALE = 1x
    \\ANISOTROPIC = 16x
    \\STRETCH = OFF
    \\
;

const lines_maximum = 1024;

pub var current: Options = .{};

var path_buffer: [1024]u8 = undefined;

pub fn start() void {
    const home = api.file.get_home();

    var directory_buffer: [1024]u8 = undefined;
    const directories = [_][]const u8{ "/.config", "/.config/frontend" };

    for (directories) |directory| {
        if (std.fmt.bufPrint(&directory_buffer, "{s}{s}", .{ home, directory })) |path| {
            api.file.make_directory(path);
        } else |_| {
            @panic("options directory error");
        }
    }

    const path = if (std.fmt.bufPrint(&path_buffer, "{s}/.config/frontend/options.ini", .{home})) |unwrapped| unwrapped else |_| @panic("options path error");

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

    if (std.ascii.eqlIgnoreCase(key, "UPSCALING")) {
        if (std.ascii.eqlIgnoreCase(value, "OFF")) {
            options.upscaling = .off;
        } else if (std.ascii.eqlIgnoreCase(value, "FSR")) {
            options.upscaling = .fsr;
        } else {
            print_warning("UPSCALING must be OFF or FSR", value);
        }
    } else if (std.ascii.eqlIgnoreCase(key, "FSR-SHARPENING")) {
        const percent = parse_number(value, '%');
        if (percent == 25 or percent == 50 or percent == 75 or percent == 100) {
            options.fsr_sharpening = @as(f32, @floatFromInt(percent)) / 100;
        } else {
            print_warning("FSR-SHARPENING must be 25%, 50%, 75% or 100%", value);
        }
    } else if (std.ascii.eqlIgnoreCase(key, "ANTIALIASING")) {
        if (std.ascii.eqlIgnoreCase(value, "OFF")) {
            options.antialiasing = .off;
        } else if (std.ascii.eqlIgnoreCase(value, "FXAA")) {
            options.antialiasing = .fxaa;
        } else {
            print_warning("ANTIALIASING must be OFF or FXAA", value);
        }
    } else if (std.ascii.eqlIgnoreCase(key, "RESOLUTION-SCALE")) {
        const scale = parse_number(value, 'x');
        if (scale >= 1 and scale <= 4) {
            options.resolution_scale = scale;
        } else {
            print_warning("RESOLUTION-SCALE must be 1x, 2x, 3x or 4x", value);
        }
    } else if (std.ascii.eqlIgnoreCase(key, "STRETCH")) {
        if (std.ascii.eqlIgnoreCase(value, "OFF")) {
            options.stretch = .off;
        } else if (std.ascii.eqlIgnoreCase(value, "ON")) {
            options.stretch = .on;
        } else {
            print_warning("STRETCH must be OFF or ON", value);
        }
    } else if (std.ascii.eqlIgnoreCase(key, "ANISOTROPIC")) {
        if (std.ascii.eqlIgnoreCase(value, "OFF")) {
            options.anisotropic = 1;
            return;
        }

        const level = parse_number(value, 'x');
        if (level == 2 or level == 4 or level == 8 or level == 16) {
            options.anisotropic = level;
        } else {
            print_warning("ANISOTROPIC must be OFF, 2x, 4x, 8x or 16x", value);
        }
    } else {
        print_warning("unknown option", key);
    }
}

fn parse_number(value: []const u8, suffix: u8) u32 {
    if (value.len < 2) {
        return 0;
    }

    const last = std.ascii.toLower(value[value.len - 1]);
    if (last != std.ascii.toLower(suffix)) {
        return 0;
    }

    const number = std.mem.trim(u8, value[0 .. value.len - 1], " \t");

    if (std.fmt.parseInt(u32, number, 10)) |parsed| {
        return parsed;
    } else |_| {
        return 0;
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

    const text = std.fmt.bufPrint(
        &buffer,
        "options: upscaling={s} fsr-sharpening={d}% antialiasing={s} resolution-scale={d}x anisotropic={d}x stretch={s}",
        .{
            @tagName(current.upscaling),
            @as(u32, @intFromFloat(current.fsr_sharpening * 100)),
            @tagName(current.antialiasing),
            current.resolution_scale,
            current.anisotropic,
            @tagName(current.stretch),
        },
    );

    if (text) |unwrapped| {
        api.global.print(unwrapped);
    } else |_| {
        api.global.print("options print error");
    }
}
