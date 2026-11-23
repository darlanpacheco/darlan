const std = @import("std");
const api = @import("platform");
const frontend = @import("frontend");

const background_color: [4]f32 = .{ 0, 0, 0, 1 };
const catch_up_maximum = 4;

var window: api.api = undefined;
var accumulator: f64 = 0;

pub fn main(arguments: std.process.Args) void {
    var core_path: []const u8 = "";
    var content_path: []const u8 = "";
    var reader_path: []const u8 = "";
    var expect_core = false;
    var expect_reader = false;

    var iterator = arguments.iterate();
    _ = iterator.skip();

    for (0..256) |_| {
        const argument = if (iterator.next()) |unwrapped| unwrapped else break;

        if (expect_core) {
            core_path = argument;
            expect_core = false;
        } else if (expect_reader) {
            reader_path = argument;
            expect_reader = false;
        } else if (std.mem.eql(u8, argument, "-r") or std.mem.eql(u8, argument, "--reader")) {
            expect_reader = true;
        } else if (std.mem.eql(u8, argument, "-c") or std.mem.eql(u8, argument, "--core")) {
            expect_core = true;
        } else {
            content_path = argument;
        }
    }

    if (expect_reader) {
        api.global.print("usage: frontend --reader <folder>");
        return;
    }

    if (core_path.len > 0 and content_path.len == 0) {
        api.global.print("usage: frontend --core <core.so> <content>");
        return;
    }

    start(core_path, content_path, reader_path);

    for (0..std.math.maxInt(usize)) |_| {
        if (!api.global.get_window_open(window)) {
            break;
        }

        frame();
    }

    stop();
}

fn start(core_path: []const u8, content_path: []const u8, reader_path: []const u8) void {
    frontend.options.start();
    frontend.options.print_current();

    window = api.window.start("frontend", .{ 1280, 720 });
    api.gpu.start(window);

    if (reader_path.len > 0) {
        frontend.reader.start(reader_path);
    } else if (core_path.len > 0) {
        frontend.core.start(window, core_path, content_path);
    }
}
fn stop() void {
    frontend.reader.stop();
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

    if (frontend.reader.get_loaded()) {
        frontend.reader.run(window, @floatCast(delta_time), window_size);
    } else if (frontend.core.get_loaded()) {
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
        .fsr = frontend.options.current.upscaling == .fsr,
        .fsr_sharpening = frontend.options.current.fsr_sharpening,
        .fxaa = frontend.options.current.antialiasing == .fxaa,
        .stretch = frontend.options.current.stretch == .on,
    };

    const current_frame = if (frontend.reader.get_loaded()) frontend.reader.get_frame(window_size) else frontend.core.get_frame();

    api.gpu.draw(window_size, background_color, current_frame, effects);
}
