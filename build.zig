const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const vulkan_headers = b.dependency("vulkan_headers", .{});

    const vulkan = b.dependency("vulkan", .{
        .registry = vulkan_headers.path("registry/vk.xml"),
    });

    const translate = b.addTranslateC(.{
        .optimize = optimize,
        .target = target,
        .root_source_file = b.addWriteFiles().add(
            "c.h",
            \\#define GLFW_INCLUDE_NONE
            \\#define GLFW_INCLUDE_VULKAN
            \\#include <GLFW/glfw3.h>
            ,
        ),
    });

    translate.linkSystemLibrary("glfw3", .{});
    translate.addSystemIncludePath(vulkan_headers.path("include"));

    const translate_mod = translate.createModule();

    const spirv_target = b.resolveTargetQuery(.{
        .cpu_arch = .spirv32,
        .os_tag = .vulkan,
        .cpu_model = .{ .explicit = &std.Target.spirv.cpu.vulkan_v1_3 },
        .ofmt = .spirv,
        .cpu_features_add = std.Target.spirv.featureSet(&.{
            .image_query,
        }),
    });

    const compute_shader = b.addObject(.{
        .name = "compute_shader",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shaders/gradient.zig"),
            .target = spirv_target,
        }),
        .use_llvm = false,
    });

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
                .name = "compute_shader",
                .module = b.createModule(.{
                    .root_source_file = compute_shader.getEmittedBin(),
                }),
            },
        },
    });
    main_mod.linkSystemLibrary("glfw3", .{});

    const main_exe = b.addExecutable(.{
        .name = "vkguide",
        .root_module = main_mod,
    });
    b.installArtifact(main_exe);

    const run_exe = b.addRunArtifact(main_exe);

    const run_step = b.step("run", "Run vkguide");
    run_step.dependOn(&run_exe.step);
}
