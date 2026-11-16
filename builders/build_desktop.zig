const std = @import("std");

pub fn build(builder: *std.Build) void {
    const target = builder.standardTargetOptions(.{});
    const optimize = builder.standardOptimizeOption(.{});

    var os_name: []const u8 = "other";
    if (target.result.os.tag == .windows) {
        os_name = "windows";
    } else if (target.result.os.tag == .linux) {
        os_name = "linux";
    }

    const c_translate = builder.addTranslateC(.{
        .root_source_file = .{ .cwd_relative = "src/frontend/platform/desktop/c.h" },
        .target = target,
        .optimize = optimize,
    });
    c_translate.addIncludePath(.{ .cwd_relative = "src/include" });

    const frontend_module = builder.createModule(.{
        .root_source_file = .{ .cwd_relative = "src/frontend/paths.zig" },
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const platform_module = builder.createModule(.{
        .root_source_file = .{ .cwd_relative = "src/frontend/platform.zig" },
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const main_module = builder.createModule(.{
        .root_source_file = .{ .cwd_relative = "src/main.zig" },
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });

    platform_module.addImport("c", c_translate.createModule());
    platform_module.addImport("platform", platform_module);
    platform_module.addImport("frontend", frontend_module);
    platform_module.addIncludePath(.{ .cwd_relative = "src/include" });
    platform_module.addCSourceFile(.{ .file = .{ .cwd_relative = "src/libs/miniaudio/miniaudio.c" }, .flags = &.{"-fno-sanitize=undefined"} });

    frontend_module.addImport("platform", platform_module);
    frontend_module.addImport("frontend", frontend_module);

    main_module.addImport("platform", platform_module);
    main_module.addImport("frontend", frontend_module);

    const exe = builder.addExecutable(.{
        .name = "frontend",
        .root_module = main_module,
    });

    if (target.result.os.tag == .windows) {
        main_module.addLibraryPath(.{ .cwd_relative = "src/libs/glfw/windows" });
        main_module.linkSystemLibrary("glfw3dll", .{});
        main_module.linkSystemLibrary("vulkan-1", .{});
        main_module.linkSystemLibrary("gdi32", .{});

        const glfw3_dll = builder.addInstallFile(
            .{ .cwd_relative = "src/libs/glfw/windows/glfw3.dll" },
            builder.fmt("{s}/glfw3.dll", .{os_name}),
        );
        builder.getInstallStep().dependOn(&glfw3_dll.step);
    } else if (target.result.os.tag == .linux) {
        main_module.addLibraryPath(.{ .cwd_relative = "src/libs/glfw/linux" });
        main_module.linkSystemLibrary("glfw3", .{
            .preferred_link_mode = .static,
            .needed = true,
        });
        main_module.linkSystemLibrary("vulkan", .{});
        main_module.linkSystemLibrary("X11", .{});
        main_module.linkSystemLibrary("pthread", .{});
        main_module.linkSystemLibrary("dl", .{});
        main_module.linkSystemLibrary("m", .{});
    }

    const install_exe = builder.addInstallArtifact(exe, .{
        .dest_dir = .{ .override = .{ .custom = os_name } },
    });
    builder.getInstallStep().dependOn(&install_exe.step);
}
