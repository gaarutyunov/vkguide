const std = @import("std");
const vk = @import("vulkan");
const Device = @import("Device.zig");

const Self = @This();

pub const Options = struct {
    shader: []const u32, // embedded file not path, aligned to u32
    device: Device,
    layouts: []const vk.DescriptorSetLayout,
    kind: enum {
        compute,
        graphics,
    },
    push_constants: []const vk.PushConstantRange = &.{},
};

pipeline: vk.Pipeline = undefined,
layout: vk.PipelineLayout = undefined,

pub fn init(options: Options) !Self {
    var self: Self = .{};

    const module = try options.device.proxy.createShaderModule(&.{
        .code_size = options.shader.len * @sizeOf(std.meta.Elem(@TypeOf(options.shader))),
        .p_code = @ptrCast(options.shader),
    }, null);
    defer options.device.proxy.destroyShaderModule(module, null);

    self.layout = try options.device.proxy.createPipelineLayout(&.{
        .p_set_layouts = @ptrCast(options.layouts.ptr),
        .set_layout_count = @intCast(options.layouts.len),
        .p_push_constant_ranges = @ptrCast(options.push_constants.ptr),
        .push_constant_range_count = @intCast(options.push_constants.len),
    }, null);

    self.pipeline = switch (options.kind) {
        .compute => blk: {
            var pipelines: [1]vk.Pipeline = undefined;

            _ = try options.device.proxy.createComputePipelines(.null, &.{
                .{
                    .stage = .{
                        .module = module,
                        .stage = .{ .compute = true },
                        .p_name = "main",
                    },
                    .base_pipeline_index = 0,
                    .layout = self.layout,
                },
            }, null, &pipelines);

            break :blk pipelines[0];
        },
        .graphics => unreachable,
    };

    return self;
}

pub fn deinit(self: Self, device: Device) void {
    device.proxy.destroyPipelineLayout(self.layout, null);
    device.proxy.destroyPipeline(self.pipeline, null);
}
