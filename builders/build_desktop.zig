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

    const shader_files = builder.addWriteFiles();
    const shader_names = [_][]const u8{ "fullscreen.vert", "present.frag", "fxaa.frag", "easu.frag", "rcas.frag" };

    for (shader_names) |shader_name| {
        const compile = builder.addSystemCommand(&.{ "glslc", "--target-env=vulkan1.3", "-O" });
        compile.addFileArg(.{ .cwd_relative = builder.fmt("src/frontend/shaders/{s}", .{shader_name}) });
        compile.addArg("-o");
        const output = compile.addOutputFileArg(builder.fmt("{s}.spv", .{shader_name}));

        _ = shader_files.addCopyFile(output, builder.fmt("{s}.spv", .{shader_name}));
    }

    const shaders_source = shader_files.add("shaders.zig",
        \\pub const fullscreen_vert align(4) = @embedFile("fullscreen.vert.spv").*;
        \\pub const present_frag align(4) = @embedFile("present.frag.spv").*;
        \\pub const fxaa_frag align(4) = @embedFile("fxaa.frag.spv").*;
        \\pub const easu_frag align(4) = @embedFile("easu.frag.spv").*;
        \\pub const rcas_frag align(4) = @embedFile("rcas.frag.spv").*;
        \\
    );

    const shaders_module = builder.createModule(.{
        .root_source_file = shaders_source,
        .target = target,
        .optimize = optimize,
    });

    platform_module.addImport("c", c_translate.createModule());
    platform_module.addImport("shaders", shaders_module);
    platform_module.addImport("platform", platform_module);
    platform_module.addImport("frontend", frontend_module);
    platform_module.addIncludePath(.{ .cwd_relative = "src/include" });
    platform_module.addCSourceFile(.{ .file = .{ .cwd_relative = "src/libs/miniaudio/miniaudio.c" }, .flags = &.{"-fno-sanitize=undefined"} });
    platform_module.addCSourceFile(.{ .file = .{ .cwd_relative = "src/libs/stb/stb_image.c" }, .flags = &.{"-fno-sanitize=undefined"} });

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

    const core_names = [_][]const u8{ "nintendo-gba", "nintendo-64", "capcom-cps2", "capcom-cps3", "snk-neogeo", "nintendo-super" };
    const vulkan_cores = [_][]const u8{"nintendo-64"};

    for (core_names) |core_name| {
        const core_module = builder.createModule(.{
            .root_source_file = .{ .cwd_relative = builder.fmt("src/cores/{s}/core.zig", .{core_name}) },
            .target = target,
            .optimize = optimize,
        });

        for (vulkan_cores) |vulkan_core| {
            if (std.mem.eql(u8, vulkan_core, core_name)) {
                const core_translate = builder.addTranslateC(.{
                    .root_source_file = .{ .cwd_relative = "src/include/vulkan/vulkan_core.h" },
                    .target = target,
                    .optimize = optimize,
                });
                core_translate.addIncludePath(.{ .cwd_relative = "src/include" });
                core_module.addImport("vulkan", core_translate.createModule());

                const core_shader_files = builder.addWriteFiles();
                const core_shader_names = [_][2][]const u8{
                    .{ "tmem_update.comp", "tmem_update_comp" },
                    .{ "span_setup.comp", "span_setup_comp" },
                    .{ "tile_binning_combined.comp", "tile_binning_combined_comp" },
                    .{ "ubershader.comp", "ubershader_comp" },
                    .{ "extract_vram.comp", "extract_vram_comp" },
                    .{ "fullscreen.vert", "fullscreen_vert" },
                    .{ "vi_fetch.frag", "vi_fetch_frag" },
                    .{ "vi_divot.frag", "vi_divot_frag" },
                    .{ "vi_scale.frag", "vi_scale_frag" },
                };
                var core_shader_source: []const u8 = "";

                for (core_shader_names) |shader_name| {
                    const compile = builder.addSystemCommand(&.{ "glslc", "--target-env=vulkan1.3", "-O", "-DUBERSHADER=1", "-DSMALL_TYPES=0", "-DSUBGROUP=0", "-DDEBUG_ENABLE=0" });
                    if (std.mem.eql(u8, shader_name[0], "vi_fetch.frag") or std.mem.eql(u8, shader_name[0], "vi_divot.frag")) {
                        compile.addArg("-DFETCH_BUG=0");
                    }
                    compile.addFileArg(.{ .cwd_relative = builder.fmt("src/cores/{s}/shaders/{s}", .{ core_name, shader_name[0] }) });
                    compile.addArg("-o");
                    const compiled = compile.addOutputFileArg(builder.fmt("{s}.spv", .{shader_name[0]}));
                    _ = core_shader_files.addCopyFile(compiled, builder.fmt("{s}.spv", .{shader_name[0]}));
                    core_shader_source = builder.fmt("{s}pub const {s} align(4) = @embedFile(\"{s}.spv\").*;\n", .{ core_shader_source, shader_name[1], shader_name[0] });
                }

                const core_shaders_zig = core_shader_files.add("shaders.zig", core_shader_source);
                core_module.addImport("shaders", builder.createModule(.{
                    .root_source_file = core_shaders_zig,
                    .target = target,
                    .optimize = optimize,
                }));
            }
        }

        const core_library = builder.addLibrary(.{
            .name = core_name,
            .linkage = .dynamic,
            .root_module = core_module,
        });

        const install_core = builder.addInstallArtifact(core_library, .{
            .dest_dir = .{ .override = .{ .custom = builder.fmt("{s}/cores", .{os_name}) } },
        });
        builder.getInstallStep().dependOn(&install_core.step);
    }

    const install_exe = builder.addInstallArtifact(exe, .{
        .dest_dir = .{ .override = .{ .custom = os_name } },
    });
    builder.getInstallStep().dependOn(&install_exe.step);
}
