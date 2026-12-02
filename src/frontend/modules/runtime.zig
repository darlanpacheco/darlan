const std = @import("std");
const api = @import("platform");
const frontend = @import("frontend");

const background_color: [4]f32 = .{ 0, 0, 0, 1 };
const catch_up_maximum = 4;

var window: api.api = undefined;
var accumulator: f64 = 0;
var option_arguments: [64][]const u8 = undefined;
var option_arguments_count: usize = 0;

pub fn main(arguments: std.process.Args) void {
    var core_path: []const u8 = "";
    var content_path: []const u8 = "";
    var expect_core = false;
    var expect_set = false;
    var set_assignment: []const u8 = "";
    var list_options = false;

    var iterator = arguments.iterate();
    _ = iterator.skip();

    for (0..256) |_| {
        const argument = if (iterator.next()) |unwrapped| unwrapped else break;

        if (expect_core) {
            core_path = argument;
            expect_core = false;
        } else if (expect_set) {
            set_assignment = argument;
            expect_set = false;
        } else if (std.mem.eql(u8, argument, "--options")) {
            list_options = true;
        } else if (std.mem.eql(u8, argument, "--set")) {
            expect_set = true;
        } else if (std.mem.eql(u8, argument, "-c") or std.mem.eql(u8, argument, "--core")) {
            expect_core = true;
        } else if (argument.len > 1 and argument[0] == '-') {
            if (option_arguments_count < option_arguments.len) {
                option_arguments[option_arguments_count] = argument;
                option_arguments_count = option_arguments_count + 1;
            }
        } else {
            content_path = argument;
        }
    }

    if (list_options or set_assignment.len > 0 or expect_set) {
        frontend.options.start();
        if (set_assignment.len > 0) {
            frontend.options.save(set_assignment);
        } else if (expect_set) {
            api.global.print("usage: frontend --set KEY=VALUE");
        } else {
            for (option_arguments[0..option_arguments_count]) |argument| {
                frontend.options.apply_argument(argument);
            }
            frontend.options.print_list();
        }
        return;
    }

    if (core_path.len > 0 and content_path.len == 0) {
        api.global.print("usage: frontend --core <core.so> <content>");
        return;
    }

    start(core_path, content_path);

    for (0..std.math.maxInt(usize)) |_| {
        if (!api.global.get_window_open(window)) {
            break;
        }

        frame();
    }

    stop();
}

fn start(core_path: []const u8, content_path: []const u8) void {
    frontend.options.start();
    for (option_arguments[0..option_arguments_count]) |argument| {
        frontend.options.apply_argument(argument);
    }
    frontend.options.print_current();

    window = api.window.start("frontend", .{ 1280, 720 });
    if (frontend.options.current.fullscreen == .on) {
        api.window.set_fullscreen(window);
    }
    api.gpu.start(window);

    if (core_path.len > 0) {
        frontend.core.start(window, core_path, content_path);
    }
}
fn stop() void {
    frontend.core.stop();
    api.gpu.stop();
    api.window.stop(window);
}
fn frame() void {
    api.global.window_events();

    if (api.input.get_escape_pressed(window)) {
        api.global.window_close(window);
    }

    const delta_time: f64 = api.global.get_delta_time();
    const window_size = api.global.get_window_size(window);

    if (frontend.core.get_loaded()) {
        const frame_time = frontend.core.get_frame_time();
        accumulator = accumulator + delta_time;

        for (0..catch_up_maximum) |_| {
            if (accumulator < frame_time) {
                break;
            }

            frontend.core.run();
            accumulator = accumulator - frame_time;
        }

        if (accumulator > frame_time * catch_up_maximum) {
            accumulator = 0;
        }
    }

    const effects: api.gpu.Effects = .{
        .fsr = frontend.options.current.upscaling == .on,
        .fsr_sharpening = frontend.options.current.fsr_sharpening,
        .fxaa = frontend.options.current.antialiasing == .on,
        .stretch = frontend.options.current.stretch == .on,
    };

    const current_frame = frontend.core.get_frame();

    api.gpu.draw(window_size, background_color, current_frame, effects);
}
