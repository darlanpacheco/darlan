const api = @import("platform");
const glfw = api.global.glfw;

pub fn start(title: []const u8, window_size: [2]i32) api.api {
    if (glfw.glfwInit() == 0) {
        @panic("GLFW start error");
    }

    if (glfw.glfwVulkanSupported() == 0) {
        glfw.glfwTerminate();
        @panic("Vulkan support error");
    }

    glfw.glfwWindowHint(glfw.GLFW_CLIENT_API, glfw.GLFW_NO_API);

    var title_buffer: [256]u8 = undefined;
    const c_title = api.global.c_string(&title_buffer, title);

    const window = glfw.glfwCreateWindow(@intCast(window_size[0]), @intCast(window_size[1]), c_title.ptr, null, null);

    if (window) |created| {
        return created;
    }

    glfw.glfwTerminate();
    @panic("GLFW window error");
}
pub fn set_fullscreen(window: api.api) void {
    const monitor = glfw.glfwGetPrimaryMonitor();
    if (monitor == null) {
        return;
    }

    const mode = glfw.glfwGetVideoMode(monitor);
    if (mode == null) {
        return;
    }

    glfw.glfwSetWindowMonitor(window, monitor, 0, 0, mode.*.width, mode.*.height, mode.*.refreshRate);
}
pub fn stop(window: api.api) void {
    glfw.glfwDestroyWindow(window);
    glfw.glfwTerminate();
}
