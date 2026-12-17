const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const vulkan_headers = b.dependency("vulkan_headers", .{});

    const vulkan = b.dependency("vulkan", .{
        .registry = vulkan_headers.path("registry/vk.xml"),
    });

    const imgui = addImgui(b, target, optimize, vulkan_headers.path("include"));
    const cgltf = addCgltf(b, target, optimize);

    const translate = b.addTranslateC(.{
        .optimize = optimize,
        .target = target,
        .root_source_file = b.addWriteFiles().add(
            "c.h",
            \\#define GLFW_INCLUDE_NONE
            \\#define GLFW_INCLUDE_VULKAN
            \\#include <GLFW/glfw3.h>
            \\
            \\#define CIMGUI_DEFINE_ENUMS_AND_STRUCTS
            \\#define CIMGUI_USE_GLFW
            \\#define CIMGUI_USE_VULKAN
            \\#include <cimgui.h>
            \\#include <cimgui_impl.h>
            \\#include <cgltf.h>
            ,
        ),
    });

    translate.linkSystemLibrary("glfw3", .{});
    translate.addSystemIncludePath(vulkan_headers.path("include"));
    translate.addIncludePath(imgui.include);
    translate.addIncludePath(cgltf.include);

    const translate_mod = translate.createModule();

    const spirv_target = b.resolveTargetQuery(.{
        .cpu_arch = .spirv64,
        .os_tag = .vulkan,
        .cpu_model = .{ .explicit = &std.Target.spirv.cpu.vulkan_v1_3 },
        .ofmt = .spirv,
        .cpu_features_add = std.Target.spirv.featureSet(&.{
            .image_query,
            .int64,
            .runtime_descriptor_array,
        }),
    });

    const root_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const vert_config = b.addOptions();
    const frag_config = b.addOptions();
    const Stage = enum { frag, vert };
    vert_config.addOption(Stage, "stage", .vert);
    frag_config.addOption(Stage, "stage", .frag);

    const main_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{
                .name = "c",
                .module = translate_mod,
            },
            .{
                .name = "vulkan",
                .module = vulkan.module("vulkan-zig"),
            },
            .{
                .name = "gradient_color",
                .module = compileShader(
                    b,
                    "gradient_color",
                    spirv_target,
                    &.{.{ .name = "types", .module = root_module }},
                    null,
                ),
            },
            .{
                .name = "gradient_grid",
                .module = compileShader(
                    b,
                    "gradient_grid",
                    spirv_target,
                    &.{.{ .name = "types", .module = root_module }},
                    null,
                ),
            },
            .{
                .name = "sky",
                .module = compileShader(
                    b,
                    "sky",
                    spirv_target,
                    &.{.{ .name = "types", .module = root_module }},
                    null,
                ),
            },
            .{
                .name = "colored_triangle_vert",
                .module = compileShader(
                    b,
                    "colored_triangle",
                    spirv_target,
                    &.{},
                    vert_config,
                ),
            },
            .{
                .name = "colored_triangle_frag",
                .module = compileShader(
                    b,
                    "colored_triangle",
                    spirv_target,
                    &.{},
                    frag_config,
                ),
            },
            .{
                .name = "colored_triangle_mesh",
                .module = compileShader(
                    b,
                    "colored_triangle_mesh",
                    spirv_target,
                    &.{.{ .name = "types", .module = root_module }},
                    null,
                ),
            },
            .{
                .name = "texture_mesh_vert",
                .module = compileShader(
                    b,
                    "texture_mesh",
                    spirv_target,
                    &.{.{ .name = "types", .module = root_module }},
                    vert_config,
                ),
            },
            .{
                .name = "texture_mesh_frag",
                .module = compileShader(
                    b,
                    "texture_mesh",
                    spirv_target,
                    &.{.{ .name = "types", .module = root_module }},
                    frag_config,
                ),
            },
        },
    });
    main_mod.linkSystemLibrary("glfw3", .{});
    main_mod.linkLibrary(imgui.lib);
    main_mod.linkLibrary(cgltf.lib);

    const main_exe = b.addExecutable(.{
        .name = "vkguide",
        .root_module = main_mod,
    });
    b.installArtifact(main_exe);

    const run_exe = b.addRunArtifact(main_exe);

    const run_step = b.step("run", "Run vkguide");
    run_step.dependOn(&run_exe.step);

    const test_exe = b.addTest(.{
        .name = "test",
        .root_module = main_mod,
    });

    const run_tests = b.addRunArtifact(test_exe);
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_tests.step);
}

const Library = struct {
    lib: *std.Build.Step.Compile,
    include: std.Build.LazyPath,
};

fn addCgltf(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) Library {
    const dep = b.dependency("cgltf", .{});

    const source = b.addWriteFiles();
    const impl = source.add(
        "cgltf_impl.c",
        "#define CGLTF_IMPLEMENTATION\n#include <cgltf.h>",
    );
    _ = source.addCopyFile(dep.path("cgltf.h"), "cgltf.h");
    const root = source.getDirectory();

    const mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
    });
    mod.addIncludePath(root);
    mod.addCSourceFile(.{
        .file = impl,
    });

    return .{
        .lib = b.addLibrary(.{
            .name = "cgltf",
            .root_module = mod,
            .linkage = .static,
        }),
        .include = root,
    };
}

fn addImgui(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    vulkan_include: std.Build.LazyPath,
) Library {
    const cimgui_dep = b.dependency("cimgui", .{});
    const imgui_dep = b.dependency("imgui", .{});

    const imgui_src = b.addWriteFiles();
    for ([_][]const u8{
        "cimgui.h",
        "cimgui.cpp",
        "cimgui_impl.h",
        "cimgui_impl.cpp",
    }) |file| {
        _ = imgui_src.addCopyFile(cimgui_dep.path(file), file);
    }
    _ = imgui_src.addCopyDirectory(imgui_dep.path(""), "imgui", .{
        .include_extensions = &.{ ".h", ".cpp" },
    });
    const imgui_root = imgui_src.getDirectory();

    const imgui_mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libcpp = true,
    });
    imgui_mod.addIncludePath(imgui_root);
    imgui_mod.addIncludePath(imgui_root.path(b, "imgui"));
    imgui_mod.addIncludePath(imgui_root.path(b, "imgui/backends"));
    imgui_mod.addSystemIncludePath(vulkan_include);
    imgui_mod.linkSystemLibrary("glfw3", .{});
    imgui_mod.addCMacro("IMGUI_IMPL_API", "extern \"C\"");
    imgui_mod.addCMacro("IMGUI_DISABLE_OBSOLETE_FUNCTIONS", "1");
    imgui_mod.addCMacro("IMGUI_IMPL_VULKAN_NO_PROTOTYPES", "1");
    imgui_mod.addCMacro("CIMGUI_USE_GLFW", "1");
    imgui_mod.addCMacro("CIMGUI_USE_VULKAN", "1");
    imgui_mod.addCSourceFiles(.{
        .root = imgui_root,
        .files = &.{
            "cimgui.cpp",
            "cimgui_impl.cpp",
            "imgui/imgui.cpp",
            "imgui/imgui_demo.cpp",
            "imgui/imgui_draw.cpp",
            "imgui/imgui_tables.cpp",
            "imgui/imgui_widgets.cpp",
            "imgui/backends/imgui_impl_glfw.cpp",
            "imgui/backends/imgui_impl_vulkan.cpp",
        },
        .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" },
    });

    return .{
        .lib = b.addLibrary(.{
            .name = "imgui",
            .linkage = .static,
            .root_module = imgui_mod,
        }),
        .include = imgui_root,
    };
}

fn compileShader(
    b: *std.Build,
    name: []const u8,
    spirv_target: std.Build.ResolvedTarget,
    imports: []const std.Build.Module.Import,
    options: ?*std.Build.Step.Options,
) *std.Build.Module {
    const mod = b.createModule(.{
        .root_source_file = b.path(b.fmt(
            "src/shaders/{s}.zig",
            .{name},
        )),
        .target = spirv_target,
        .imports = imports,
    });

    if (options) |opt| {
        mod.addOptions("config", opt);
    }

    return b.createModule(.{
        .root_source_file = b.addExecutable(.{
            .name = "compute_shader",
            .root_module = mod,
            .use_llvm = false,
        }).getEmittedBin(),
    });
}
