const std = @import("std");

const c = @import("c");

pub const stdio = c;
pub const glfw = c;
pub const vulkan = c;
pub const audio = c;
pub const retro = c;
pub const system = c;
pub const api = *glfw.GLFWwindow;

var last_time: f64 = 0;
var close_requested = std.atomic.Value(bool).init(false);

pub fn c_string(buffer: []u8, text: []const u8) [:0]const u8 {
    if (text.len >= buffer.len) {
        @panic("buffer error");
    }

    @memcpy(buffer[0..text.len], text);
    buffer[text.len] = 0;

    return buffer[0..text.len :0];
}

pub fn get_time() f64 {
    return glfw.glfwGetTime();
}

pub fn wait_events(seconds: f64) void {
    glfw.glfwWaitEventsTimeout(seconds);
}

pub fn get_delta_time() f32 {
    const current_time = glfw.glfwGetTime();

    if (last_time == 0) {
        last_time = current_time;
        return 0;
    }

    const delta_time = current_time - last_time;
    last_time = current_time;

    return @floatCast(delta_time);
}

pub fn get_window_size(window: api) [2]i32 {
    var window_size: [2]c_int = .{ 0, 0 };

    glfw.glfwGetFramebufferSize(window, &window_size[0], &window_size[1]);

    return .{ @intCast(window_size[0]), @intCast(window_size[1]) };
}

pub fn window_events() void {
    glfw.glfwPollEvents();
}

fn request_close(_: c_int) callconv(.c) void {
    close_requested.store(true, .release);
}

pub fn catch_close_signals() void {
    _ = c.signal(c.SIGTERM, request_close);
    _ = c.signal(c.SIGINT, request_close);
}

pub fn get_window_open(window: api) bool {
    return !close_requested.load(.acquire) and glfw.glfwWindowShouldClose(window) == 0;
}

pub fn window_close(window: api) void {
    glfw.glfwSetWindowShouldClose(window, glfw.GLFW_TRUE);
}

pub fn window_title(window: api, title: []const u8) void {
    var title_buffer: [512]u8 = undefined;
    const c_title = c_string(&title_buffer, title);

    glfw.glfwSetWindowTitle(window, c_title.ptr);
}

pub fn get_local_clock() i64 {
    const now = c.time(null);
    var local: c.struct_tm = undefined;

    if (c.localtime_r(&now, &local) == null) {
        return now;
    }

    return now + local.tm_gmtoff;
}

pub fn print(text: []const u8) void {
    std.debug.print("{s}\n", .{text});
}
