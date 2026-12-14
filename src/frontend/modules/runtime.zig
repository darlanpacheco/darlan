const std = @import("std");
const api = @import("platform");
const frontend = @import("frontend");

const background_color: [4]f32 = .{ 0, 0, 0, 1 };
const catch_up_maximum = 2;

var window: api.api = undefined;
var profile_enabled = false;
var profile_time: f64 = 0;
var profile_frames: u32 = 0;
var profile_runs: u32 = 0;
var profile_run_seconds: f64 = 0;
var profile_run_maximum: f64 = 0;
var profile_frame_seconds: f64 = 0;
var profile_draw_seconds: f64 = 0;
var accumulator: f64 = 0;
var limit_time: f64 = 0;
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
    profile_enabled = api.global.system.getenv("FRONTEND_PROFILE") != null;

    window = api.window.start("frontend", .{ 1280, 720 });
    if (frontend.options.current.fullscreen == .on) {
        api.window.set_fullscreen(window);
    }
    api.gpu.set_vsync(frontend.options.current.vsync == .on);
    var needs: ?api.gpu.NeedsFunction = null;
    if (core_path.len > 0) {
        needs = frontend.core.get_vulkan_needs(core_path);
    }
    api.gpu.start(window, needs);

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

            const run_start = api.global.get_time();
            frontend.core.run();
            const run_seconds = api.global.get_time() - run_start;
            profile_runs = profile_runs + 1;
            profile_run_seconds = profile_run_seconds + run_seconds;
            profile_run_maximum = @max(profile_run_maximum, run_seconds);
            accumulator = accumulator - frame_time;

            if (run_seconds > frame_time) {
                accumulator = 0;
                break;
            }
        }

        if (accumulator > frame_time) {
            accumulator = 0;
        }
    }

    const effects: api.gpu.Effects = .{
        .fsr = frontend.options.current.upscaling == .on,
        .fsr_sharpening = frontend.options.current.fsr_sharpening,
        .fxaa = frontend.options.current.antialiasing == .on,
        .stretch = frontend.options.current.stretch == .on,
    };

    const frame_start = api.global.get_time();
    const current_frame = frontend.core.get_frame();
    const draw_start = api.global.get_time();

    api.gpu.draw(window_size, background_color, current_frame, effects);

    const draw_end = api.global.get_time();
    profile_frames = profile_frames + 1;
    profile_frame_seconds = profile_frame_seconds + (draw_start - frame_start);
    profile_draw_seconds = profile_draw_seconds + (draw_end - draw_start);
    print_profile(draw_end);
    limit_frames();
}

fn limit_frames() void {
    const options = frontend.options.current;
    if (options.vsync == .on or options.fps == 0) {
        return;
    }

    const interval = 1.0 / @as(f64, @floatFromInt(options.fps));
    const now = api.global.get_time();
    if (limit_time == 0 or now - limit_time > interval * 4) {
        limit_time = now;
    }
    limit_time = limit_time + interval;

    for (0..1 << 20) |_| {
        const remaining = limit_time - api.global.get_time();
        if (remaining <= 0) {
            break;
        }
        api.global.wait_events(remaining);
    }
}

fn print_profile(now: f64) void {
    if (!profile_enabled) {
        return;
    }
    if (profile_time == 0) {
        profile_time = now;
        return;
    }
    const elapsed = now - profile_time;
    if (elapsed < 1.0) {
        return;
    }

    var buffer: [256]u8 = undefined;
    const runs: f64 = @floatFromInt(@max(profile_runs, 1));
    const frames: f64 = @floatFromInt(@max(profile_frames, 1));
    if (std.fmt.bufPrint(&buffer, "profile: draws {d:.1}/s, core runs {d:.1}/s, run {d:.2} ms (max {d:.2}), get_frame {d:.2} ms, draw {d:.2} ms", .{
        frames / elapsed,
        runs / elapsed,
        profile_run_seconds / runs * 1000,
        profile_run_maximum * 1000,
        profile_frame_seconds / frames * 1000,
        profile_draw_seconds / frames * 1000,
    })) |text| {
        api.global.print(text);
    } else |_| {}

    profile_time = now;
    profile_frames = 0;
    profile_runs = 0;
    profile_run_seconds = 0;
    profile_run_maximum = 0;
    profile_frame_seconds = 0;
    profile_draw_seconds = 0;
}
