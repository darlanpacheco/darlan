const std = @import("std");

const wlroots = "../tmp/wlroots-install";

pub fn build(builder: *std.Build) void {
    const target = builder.standardTargetOptions(.{});
    const optimize = builder.standardOptimizeOption(.{});

    const module = builder.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .strip = optimize == .fast,
    });

    const scanner = builder.addSystemCommand(&.{ "wayland-scanner", "server-header", "/usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml" });
    const header = scanner.addOutputFileArg("xdg-shell-protocol.h");
    module.addIncludePath(header.dirname());
    module.addIncludePath(.{ .cwd_relative = wlroots ++ "/include/wlroots-0.20" });
    module.addCSourceFile(.{ .file = .{ .cwd_relative = "src/main.c" }, .flags = &.{ "-DWLR_USE_UNSTABLE", "-Wall", "-Wextra", "-Wno-unused-parameter" } });
    module.addObjectFile(.{ .cwd_relative = wlroots ++ "/lib/libwlroots-0.20.a" });
    for ([_][]const u8{
        "wayland-server", "wayland-client",  "xkbcommon",    "pixman-1",   "EGL",      "gbm",             "GLESv2",   "vulkan",
        "lcms2",          "seat",            "systemd",      "display-info", "liftoff", "drm",            "input",    "libudev",
        "xcb",            "xcb-present",     "xcb-randr",    "xcb-sync",   "xcb-dri3", "xcb-render-util", "xcb-shm",  "xcb-xinput",
        "xcb-xfixes",     "xcb-render",      "xcb-shape",    "rt",         "m",
    }) |library| {
        module.linkSystemLibrary(library, .{});
    }

    builder.installArtifact(builder.addExecutable(.{ .name = "dcompositor", .root_module = module }));
}
