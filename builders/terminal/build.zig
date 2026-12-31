const std = @import("std");

const shared = "../frontend/src";

pub fn build(builder: *std.Build) void {
    const target = builder.standardTargetOptions(.{});
    const optimize = builder.standardOptimizeOption(.{});

    const translate = builder.addTranslateC(.{
        .root_source_file = .{ .cwd_relative = "src/c.h" },
        .target = target,
        .optimize = optimize,
    });
    translate.addIncludePath(.{ .cwd_relative = shared ++ "/include" });

    const module = builder.createModule(.{
        .root_source_file = .{ .cwd_relative = "src/main.zig" },
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .strip = optimize == .fast,
    });
    module.addImport("c", translate.createModule());
    module.addImport("shaders", shaders(builder, target, optimize));
    module.addAnonymousImport("palette.json", .{ .root_source_file = .{ .cwd_relative = "../system-install/bin/palette.json" } });
    module.addImport("webp", builder.createModule(.{
        .root_source_file = .{ .cwd_relative = shared ++ "/libs/viewer/decode/webp.zig" },
        .target = target,
        .optimize = optimize,
    }));
    module.addIncludePath(.{ .cwd_relative = shared ++ "/include" });
    for ([_][]const u8{ "blend", "canvas", "font", "ft-math", "ft-raster", "ft-stroker", "matrix", "paint", "path", "rasterize", "surface" }) |name| {
        module.addCSourceFile(.{
            .file = .{ .cwd_relative = builder.fmt("{s}/libs/plutovg/plutovg-{s}.c", .{ shared, name }) },
            .flags = &.{ "-DPLUTOVG_BUILD_STATIC", "-I" ++ shared ++ "/include/plutovg", "-O3" },
        });
    }
    module.addCSourceFile(.{ .file = .{ .cwd_relative = "src/gif.c" }, .flags = &.{ "-I" ++ shared ++ "/include/plutovg", "-O3", "-fno-sanitize=undefined" } });
    module.addLibraryPath(.{ .cwd_relative = shared ++ "/libs/glfw" });
    module.linkSystemLibrary("glfw3", .{ .preferred_link_mode = .static, .needed = true });
    for ([_][]const u8{ "vulkan", "X11", "pthread", "dl", "m", "util" }) |library| {
        module.linkSystemLibrary(library, .{});
    }

    const executable = builder.addExecutable(.{ .name = "dterm", .root_module = module });
    builder.installArtifact(executable);

    const tests = builder.addTest(.{ .root_module = module });
    builder.step("test", "Run the parser tests").dependOn(&builder.addRunArtifact(tests).step);
}

fn shaders(builder: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const files = builder.addWriteFiles();
    var source: []const u8 = "";
    for ([_][]const u8{ "vert", "frag" }) |stage| {
        const compile = builder.addSystemCommand(&.{ "glslc", "--target-env=vulkan1.3", "-O" });
        compile.addFileArg(.{ .cwd_relative = builder.fmt("src/shaders/quad.{s}", .{stage}) });
        compile.addArg("-o");
        const compiled = compile.addOutputFileArg(builder.fmt("quad.{s}.spv", .{stage}));
        _ = files.addCopyFile(compiled, builder.fmt("quad.{s}.spv", .{stage}));
        source = builder.fmt("{s}pub const {s} align(4) = @embedFile(\"quad.{s}.spv\").*;\n", .{ source, stage, stage });
    }
    return builder.createModule(.{
        .root_source_file = files.add("shaders.zig", source),
        .target = target,
        .optimize = optimize,
    });
}
