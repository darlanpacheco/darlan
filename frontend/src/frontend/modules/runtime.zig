const std = @import("std");
const api = @import("platform");
const frontend = @import("frontend");

const background_color: [4]f32 = .{ 0, 0, 0, 1 };
const catch_up_maximum = 2;

const Run = struct {
    core: []const u8,
    paths: []const []const u8,
};

var content_runs: []Run = &.{};
var run_index: usize = 0;
var device_core: []const u8 = "";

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
    var expect_list = false;
    var expect_runs = false;
    var list_path: []const u8 = "";
    var runs_path: []const u8 = "";
    var set_assignment: []const u8 = "";
    var list_options = false;

    var iterator = arguments.iterate();
    _ = iterator.skip();

    for (0..256) |_| {
        const argument = if (iterator.next()) |unwrapped| unwrapped else break;

        if (expect_core) {
            core_path = argument;
            expect_core = false;
        } else if (expect_list) {
            list_path = argument;
            expect_list = false;
        } else if (expect_runs) {
            runs_path = argument;
            expect_runs = false;
        } else if (expect_set) {
            set_assignment = argument;
            expect_set = false;
        } else if (std.mem.eql(u8, argument, "--options")) {
            list_options = true;
        } else if (std.mem.eql(u8, argument, "--runs")) {
            expect_runs = true;
        } else if (std.mem.eql(u8, argument, "--list")) {
            expect_list = true;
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

    if (runs_path.len > 0) {
        if (read_runs(runs_path)) {
            core_path = content_runs[0].core;
            content_path = content_runs[0].paths[0];
            frontend.core.set_list(content_runs[0].paths);
        }
    } else if (list_path.len > 0) {
        content_path = read_list(list_path);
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

fn read_runs(runs_path: []const u8) bool {
    if (!api.file.exists(runs_path)) {
        api.global.print("runs file not found");
        return false;
    }

    const text = api.file.read(runs_path);
    const total = std.mem.count(u8, text, "\n") + 1;
    const paths = if (std.heap.page_allocator.alloc([]const u8, total)) |unwrapped| unwrapped else |_| @panic("runs memory error");
    const found = if (std.heap.page_allocator.alloc(Run, total)) |unwrapped| unwrapped else |_| @panic("runs memory error");
    var run_count: usize = 0;
    var path_count: usize = 0;
    var run_start: usize = 0;
    var core: []const u8 = "";
    var inside = false;

    var lines = std.mem.splitScalar(u8, text, '\n');
    for (0..total + 1) |_| {
        const next_line = lines.next();
        const ended = next_line == null;
        const line = if (next_line) |unwrapped| std.mem.trimEnd(u8, unwrapped, "\r") else "";

        if (line.len > 0) {
            if (!inside) {
                core = line;
                run_start = path_count;
                inside = true;
            } else {
                paths[path_count] = line;
                path_count = path_count + 1;
            }
        }

        if ((line.len == 0 or ended) and inside) {
            if (path_count > run_start) {
                found[run_count] = .{ .core = core, .paths = paths[run_start..path_count] };
                run_count = run_count + 1;
            }
            inside = false;
        }

        if (ended) {
            break;
        }
    }

    content_runs = found[0..run_count];
    return run_count > 0;
}

fn next_run() void {
    if (frontend.core.next(false)) {
        return;
    }

    switch_run(1, true);
}

fn previous_run() void {
    if (frontend.core.previous()) {
        return;
    }

    switch_run(1, false);
}

fn switch_run(step: usize, forward: bool) void {
    if (content_runs.len < 2) {
        return;
    }

    for (0..content_runs.len) |_| {
        var candidate: usize = 0;
        if (forward) {
            candidate = run_index + step;
            if (candidate >= content_runs.len) {
                return;
            }
        } else {
            if (run_index < step) {
                return;
            }
            candidate = run_index - step;
        }

        const run = content_runs[candidate];
        if (!std.mem.eql(u8, run.core, device_core) and frontend.core.get_vulkan_needs(run.core) != null) {
            api.global.print("this core needs its own Vulkan device: open it alone");
            return;
        }

        frontend.core.stop();
        run_index = candidate;
        accumulator = 0;
        frontend.core.set_list(run.paths);
        frontend.core.start(window, run.core, run.paths[0]);
        return;
    }
}

fn read_list(list_path: []const u8) []const u8 {
    if (!api.file.exists(list_path)) {
        api.global.print("list file not found");
        return "";
    }

    const text = api.file.read(list_path);
    const paths = if (std.heap.page_allocator.alloc([]const u8, std.mem.count(u8, text, "\n") + 1)) |unwrapped| unwrapped else |_| @panic("list memory error");
    var count: usize = 0;

    var lines = std.mem.splitScalar(u8, text, '\n');
    for (0..paths.len) |_| {
        const line = if (lines.next()) |unwrapped| unwrapped else break;
        const path = std.mem.trimEnd(u8, line, "\r");
        if (path.len > 0) {
            paths[count] = path;
            count = count + 1;
        }
    }

    frontend.core.set_list(paths[0..count]);
    return if (count > 0) paths[0] else "";
}

fn start(core_path: []const u8, content_path: []const u8) void {
    frontend.options.start();
    for (option_arguments[0..option_arguments_count]) |argument| {
        frontend.options.apply_argument(argument);
    }
    frontend.options.print_current();
    profile_enabled = api.global.system.getenv("FRONTEND_PROFILE") != null;

    api.global.catch_close_signals();
    window = api.window.start("frontend", .{ 1280, 720 });
    if (frontend.options.current.fullscreen == .on) {
        api.window.set_fullscreen(window);
    }
    api.gpu.set_vsync(frontend.options.current.vsync == .on);
    var needs: ?api.gpu.NeedsFunction = null;
    device_core = core_path;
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

    if (api.input.get_next_pressed(window)) {
        next_run();
    }

    if (api.input.get_previous_pressed(window)) {
        previous_run();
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

        const edge = frontend.core.take_edge();
        if (edge > 0) {
            switch_run(1, true);
        } else if (edge < 0) {
            switch_run(1, false);
        }
    }

    const effects: api.gpu.Effects = .{
        .fsr = frontend.options.current.upscaling == .on,
        .fsr_sharpening = frontend.options.current.fsr_sharpening,
        .fxaa = frontend.options.current.antialiasing == .on,
        .stretch = frontend.options.current.stretch == .on,
        .render_height = if (frontend.options.current.resolution_scaled == .on) frontend.options.current.resolution else 0,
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
