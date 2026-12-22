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
        .root_source_file = .{ .cwd_relative = "src/include/frontend/c.h" },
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
    const repeat_module = builder.createModule(.{
        .root_source_file = .{ .cwd_relative = "src/libs/viewer/repeat.zig" },
        .target = target,
        .optimize = optimize,
    });
    platform_module.addImport("repeat", repeat_module);
    const main_module = builder.createModule(.{
        .root_source_file = .{ .cwd_relative = "src/main.zig" },
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });

    const shaders_module = shaderModule(builder, target, optimize, "src/frontend/shaders");

    platform_module.addImport("c", c_translate.createModule());
    platform_module.addImport("shaders", shaders_module);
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

    exe.pie = true;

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
        main_module.addLibraryPath(.{ .cwd_relative = "src/libs/glfw" });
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

    const io = builder.graph.io;
    const only_core = builder.option([]const u8, "core", "Build only this core");
    var cores_directory = if (std.Io.Dir.cwd().openDir(io, "src/cores", .{ .iterate = true })) |opened| opened else |_| @panic("cores error");
    var cores_iterator = cores_directory.iterate();

    for (0..1024) |_| {
        const entry = if (cores_iterator.next(io)) |found| found else |_| @panic("cores error");
        const found = if (entry) |value| value else break;
        const core_name = builder.dupe(found.name);
        if (only_core) |wanted| {
            if (!std.mem.eql(u8, wanted, core_name)) {
                continue;
            }
        }
        if (found.kind != .directory or !fileExists(builder, builder.fmt("src/cores/{s}/core.zig", .{core_name}))) {
            continue;
        }

        const core_module = builder.createModule(.{
            .root_source_file = .{ .cwd_relative = builder.fmt("src/cores/{s}/core.zig", .{core_name}) },
            .target = target,
            .optimize = optimize,
            .strip = optimize == .fast,
        });

        if (std.mem.startsWith(u8, core_name, "file-")) {
            const viewer_module = builder.createModule(.{
                .root_source_file = .{ .cwd_relative = "src/libs/viewer/viewer.zig" },
                .target = target,
                .optimize = optimize,
                .strip = optimize == .fast,
            });
            viewer_module.addImport("repeat", repeat_module);
            viewer_module.addImport("controls", builder.createModule(.{
                .root_source_file = .{ .cwd_relative = "src/libs/controls/controls.zig" },
                .target = target,
                .optimize = optimize,
            }));
            core_module.addImport("viewer", viewer_module);
        }

        if (fileExists(builder, builder.fmt("src/cores/{s}/vk.zig", .{core_name}))) {
            const core_translate = builder.addTranslateC(.{
                .root_source_file = .{ .cwd_relative = "src/include/vulkan/vulkan_core.h" },
                .target = target,
                .optimize = optimize,
            });
            core_translate.addIncludePath(.{ .cwd_relative = "src/include" });
            core_module.addImport("vulkan", core_translate.createModule());
        }

        const core_shaders = builder.fmt("src/cores/{s}/shaders", .{core_name});
        if (directoryExists(builder, core_shaders) and !fileExists(builder, builder.fmt("src/cores/{s}/sources.zon", .{core_name}))) {
            core_module.addImport("shaders", shaderModule(builder, target, optimize, core_shaders));
        }

        const sources_path = builder.fmt("src/cores/{s}/sources.zon", .{core_name});
        const link_path = builder.fmt("src/cores/{s}/link.txt", .{core_name});
        if (fileExists(builder, sources_path)) {
            addSources(builder, core_module, sources_path, target, optimize);
        } else if (std.Io.Dir.cwd().readFileAlloc(io, link_path, builder.allocator, .limited(1 << 20))) |link_text| {
            core_module.link_libcpp = true;
            var link_lines = std.mem.tokenizeScalar(u8, link_text, '\n');
            while (link_lines.next()) |line| {
                if (std.mem.startsWith(u8, line, "-l")) {
                    core_module.linkSystemLibrary(line[2..], .{});
                } else {
                    core_module.addObjectFile(.{ .cwd_relative = builder.dupe(line) });
                }
            }
        } else |_| {}

        const core_library = builder.addLibrary(.{
            .name = core_name,
            .linkage = .dynamic,
            .root_module = core_module,
        });

        const core_extension = if (target.result.os.tag == .windows) "dll" else "so";
        const install_core = builder.addInstallArtifact(core_library, .{
            .dest_dir = .{ .override = .{ .custom = builder.fmt("{s}/cores", .{os_name}) } },
            .dest_sub_path = builder.fmt("{s}.{s}", .{ core_name, core_extension }),
        });
        builder.getInstallStep().dependOn(&install_core.step);
    }

    const install_exe = builder.addInstallArtifact(exe, .{
        .dest_dir = .{ .override = .{ .custom = os_name } },
    });
    builder.getInstallStep().dependOn(&install_exe.step);
}

fn addLibs(builder: *std.Build, core_module: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, lines_list: []const []const u8) void {
    var names: [16][]const u8 = undefined;
    var modules: [16]*std.Build.Module = undefined;
    var count: usize = 0;
    for (lines_list) |line| {
        var words = std.mem.tokenizeScalar(u8, line, ' ');
        const name = builder.dupe(if (words.next()) |word| word else continue);
        var module: *std.Build.Module = undefined;
        if (std.mem.eql(u8, name, "vulkan")) {
            const translate = builder.addTranslateC(.{
                .root_source_file = .{ .cwd_relative = "src/include/vulkan/vulkan_core.h" },
                .target = target,
                .optimize = optimize,
            });
            translate.addIncludePath(.{ .cwd_relative = "src/include" });
            module = translate.createModule();
            core_module.link_libc = true;
            core_module.linkSystemLibrary("vulkan", .{});
        } else if (std.mem.eql(u8, name, "shaders")) {
            const directory = builder.dupe(if (words.next()) |word| word else @panic("libs error"));
            module = shaderModule(builder, target, optimize, directory);
        } else {
            const root = builder.dupe(if (words.next()) |word| word else @panic("libs error"));
            module = builder.createModule(.{
                .root_source_file = .{ .cwd_relative = root },
                .target = target,
                .optimize = optimize,
                .strip = optimize == .fast,
            });
            for (0..16) |_| {
                const dependency = builder.dupe(if (words.next()) |word| word else break);
                var found = false;
                for (0..count) |index| {
                    if (std.mem.eql(u8, names[index], dependency)) {
                        module.addImport(dependency, modules[index]);
                        found = true;
                    }
                }
                if (!found) {
                    @panic("libs error");
                }
            }
        }
        names[count] = name;
        modules[count] = module;
        count = count + 1;
        core_module.addImport(name, module);
    }
}

const SourceGroup = struct {
    flags: []const []const u8,
    files: []const []const u8,
};

const SourceList = struct {
    groups: []const SourceGroup,
    libs: []const []const u8,
    modules: []const []const u8 = &.{},
};

fn addSources(builder: *std.Build, module: *std.Build.Module, path: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) void {
    builder.dependOnFileContents(.{ .cwd_relative = path });
    const text = if (std.Io.Dir.cwd().readFileAllocOptions(builder.graph.io, path, builder.allocator, .limited(1 << 24), .of(u8), 0)) |loaded| loaded else |_| @panic("sources error");
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const list = if (std.zon.parse.fromSlice(SourceList, .{
        .gpa = builder.allocator,
        .arena = builder.allocator,
        .source = text,
        .diagnostics = &diagnostics,
    })) |parsed| parsed else |_| @panic("sources error");
    module.link_libc = true;
    module.link_libcpp = true;
    addLibs(builder, module, target, optimize, list.modules);
    for (list.groups) |group| {
        module.addCSourceFiles(.{
            .root = .{ .cwd_relative = "." },
            .files = group.files,
            .flags = group.flags,
        });
    }
    for (list.libs) |library| {
        if (std.mem.startsWith(u8, library, "/")) {
            module.addObjectFile(.{ .cwd_relative = library });
            continue;
        }
        module.linkSystemLibrary(library, .{ .needed = true });
    }
}

fn fileExists(builder: *std.Build, path: []const u8) bool {
    if (std.Io.Dir.cwd().access(builder.graph.io, path, .{})) |_| {
        return true;
    } else |_| {
        return false;
    }
}

fn directoryExists(builder: *std.Build, path: []const u8) bool {
    if (std.Io.Dir.cwd().openDir(builder.graph.io, path, .{})) |opened| {
        opened.close(builder.graph.io);
        return true;
    } else |_| {
        return false;
    }
}

fn endsWithShaderExtension(name: []const u8) bool {
    return std.mem.endsWith(u8, name, ".vert") or std.mem.endsWith(u8, name, ".frag") or std.mem.endsWith(u8, name, ".comp");
}

fn shaderModule(builder: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, directory: []const u8) *std.Build.Module {
    const io = builder.graph.io;
    const flags_path = builder.fmt("{s}/flags.txt", .{directory});
    const flags_text = if (std.Io.Dir.cwd().readFileAlloc(io, flags_path, builder.allocator, .limited(1 << 16))) |text| text else |_| "";
    const files = builder.addWriteFiles();
    var source: []const u8 = "";

    var shaders_directory = if (std.Io.Dir.cwd().openDir(io, directory, .{ .iterate = true })) |opened| opened else |_| @panic("shaders error");
    var iterator = shaders_directory.iterate();

    for (0..1024) |_| {
        const entry = if (iterator.next(io)) |found| found else |_| @panic("shaders error");
        const found = if (entry) |value| value else break;
        if (found.kind != .file or !endsWithShaderExtension(found.name)) {
            continue;
        }
        const name = builder.dupe(found.name);

        const compile = builder.addSystemCommand(&.{ "glslc", "--target-env=vulkan1.3", "-O" });
        var lines = std.mem.tokenizeScalar(u8, flags_text, '\n');
        for (0..1024) |_| {
            const line = if (lines.next()) |text| text else break;
            var words = std.mem.tokenizeScalar(u8, line, ' ');
            const target_name = if (words.next()) |word| word else continue;
            if (std.mem.eql(u8, target_name, "*") or std.mem.eql(u8, target_name, name)) {
                for (0..64) |_| {
                    compile.addArg(if (words.next()) |flag| flag else break);
                }
            }
        }
        compile.addFileArg(.{ .cwd_relative = builder.fmt("{s}/{s}", .{ directory, name }) });
        compile.addArg("-o");
        const compiled = compile.addOutputFileArg(builder.fmt("{s}.spv", .{name}));
        _ = files.addCopyFile(compiled, builder.fmt("{s}.spv", .{name}));

        const dot = if (std.mem.lastIndexOfScalar(u8, name, '.')) |position| position else continue;
        const symbol = builder.fmt("{s}_{s}", .{ name[0..dot], name[dot + 1 ..] });
        source = builder.fmt("{s}pub const {s} align(4) = @embedFile(\"{s}.spv\").*;\n", .{ source, symbol, name });
    }

    return builder.createModule(.{
        .root_source_file = files.add("shaders.zig", source),
        .target = target,
        .optimize = optimize,
    });
}












