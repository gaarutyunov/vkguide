const std = @import("std");
const vk = @import("vulkan");
const Device = @import("Device.zig");

const Self = @This();

pub const Options = struct {
    device: Device,
    layouts: []const vk.DescriptorSetLayout = &.{},
    properties: union(enum) {
        compute: struct {
            shader: []const u32,
        },
        graphics: struct {
            fragment_shader: []const u32,
            vertex_shader: []const u32,
            input_topology: vk.PrimitiveTopology = .triangle_list,
            polygon_mode: vk.PolygonMode = .fill,
            cull_mode: vk.CullModeFlags = .{},
            front_face: vk.FrontFace = .clockwise,
            color_attachment_format: vk.Format,
            depth_attachment_format: vk.Format = .undefined,
            depth_testing_enabled: bool = false,
            blend_kind: enum {
                none,
                additive,
                alphablend,
            } = .none,
        },
    },
    push_constants: []const vk.PushConstantRange = &.{},
};

handle: vk.Pipeline,
layout: vk.PipelineLayout,

pub fn init(options: Options) !Self {
    const layout = try options.device.proxy.createPipelineLayout(&.{
        .p_set_layouts = @ptrCast(options.layouts.ptr),
        .set_layout_count = @intCast(options.layouts.len),
        .p_push_constant_ranges = @ptrCast(options.push_constants.ptr),
        .push_constant_range_count = @intCast(options.push_constants.len),
    }, null);
    errdefer options.device.proxy.destroyPipelineLayout(layout, null);

    const pipeline = switch (options.properties) {
        .compute => |properties| blk: {
            const module = try options.device.proxy.createShaderModule(&.{
                .code_size = properties.shader.len * @sizeOf(std.meta.Elem(@TypeOf(properties.shader))),
                .p_code = @ptrCast(properties.shader),
            }, null);
            defer options.device.proxy.destroyShaderModule(module, null);

            var pipelines: [1]vk.Pipeline = undefined;

            _ = try options.device.proxy.createComputePipelines(.null, &.{
                .{
                    .stage = .{
                        .module = module,
                        .stage = .{ .compute = true },
                        .p_name = "main",
                    },
                    .base_pipeline_index = 0,
                    .layout = layout,
                },
            }, null, &pipelines);

            break :blk pipelines[0];
        },
        .graphics => |properties| blk: {
            const fragment_module = try options.device.proxy.createShaderModule(&.{
                .code_size = properties.fragment_shader.len *
                    @sizeOf(std.meta.Elem(@TypeOf(properties.fragment_shader))),
                .p_code = @ptrCast(properties.fragment_shader),
            }, null);
            defer options.device.proxy.destroyShaderModule(fragment_module, null);

            const vertex_module = try options.device.proxy.createShaderModule(&.{
                .code_size = properties.vertex_shader.len *
                    @sizeOf(std.meta.Elem(@TypeOf(properties.vertex_shader))),
                .p_code = @ptrCast(properties.vertex_shader),
            }, null);
            defer options.device.proxy.destroyShaderModule(vertex_module, null);

            var pipelines: [1]vk.Pipeline = undefined;

            _ = try options.device.proxy.createGraphicsPipelines(.null, &.{
                vk.GraphicsPipelineCreateInfo{
                    .p_stages = &.{
                        .{
                            .stage = .{ .fragment = true },
                            .module = fragment_module,
                            .p_name = "main",
                        },
                        .{
                            .stage = .{ .vertex = true },
                            .module = vertex_module,
                            .p_name = "main",
                        },
                    },
                    .base_pipeline_index = 0,
                    .layout = layout,
                    .p_dynamic_state = &.{
                        .dynamic_state_count = 2,
                        .p_dynamic_states = &.{
                            .viewport,
                            .scissor,
                        },
                    },
                    .stage_count = 2,
                    .p_viewport_state = &.{
                        .viewport_count = 1,
                        .scissor_count = 1,
                    },
                    .p_color_blend_state = &.{
                        .logic_op_enable = .false,
                        .logic_op = .copy,
                        .attachment_count = 1,
                        .p_attachments = &.{
                            .{
                                .blend_enable = .fromBool(properties.blend_kind != .none),
                                .color_write_mask = .{
                                    .r = true,
                                    .g = true,
                                    .b = true,
                                    .a = true,
                                },
                                .alpha_blend_op = .add,
                                .color_blend_op = .add,
                                .src_color_blend_factor = .src_alpha,
                                .dst_color_blend_factor = switch (properties.blend_kind) {
                                    .alphablend => .one_minus_src_alpha,
                                    .additive => .one,
                                    .none => .zero,
                                },
                                .src_alpha_blend_factor = .one,
                                .dst_alpha_blend_factor = .zero,
                            },
                        },
                        .blend_constants = @splat(0),
                    },
                    .p_input_assembly_state = &.{
                        .primitive_restart_enable = .false,
                        .topology = properties.input_topology,
                    },
                    .p_rasterization_state = &.{
                        .front_face = properties.front_face,
                        .polygon_mode = properties.polygon_mode,
                        .cull_mode = properties.cull_mode,
                        .line_width = 1,
                        .depth_bias_clamp = 0,
                        .depth_bias_constant_factor = 0,
                        .depth_bias_enable = .false,
                        .depth_bias_slope_factor = 0,
                        .depth_clamp_enable = .false,
                        .rasterizer_discard_enable = .false,
                    },
                    .p_multisample_state = &.{
                        .sample_shading_enable = .false,
                        .rasterization_samples = .{
                            .@"1" = true,
                        },
                        .min_sample_shading = 1,
                        .alpha_to_coverage_enable = .false,
                        .alpha_to_one_enable = .false,
                    },
                    .p_next = &vk.PipelineRenderingCreateInfo{
                        .color_attachment_count = 1,
                        .p_color_attachment_formats = &.{properties.color_attachment_format},
                        .depth_attachment_format = properties.depth_attachment_format,
                        .stencil_attachment_format = .undefined,
                        .view_mask = 0,
                    },
                    .subpass = 0,
                    .p_vertex_input_state = &.{},
                    .p_depth_stencil_state = if (properties.depth_testing_enabled)
                        &.{
                            .depth_test_enable = .true,
                            .depth_write_enable = .true,
                            .depth_compare_op = .greater_or_equal,
                            .depth_bounds_test_enable = .false,
                            .stencil_test_enable = .false,
                            .front = std.mem.zeroes(vk.StencilOpState),
                            .back = std.mem.zeroes(vk.StencilOpState),
                            .min_depth_bounds = 0,
                            .max_depth_bounds = 1,
                        }
                    else
                        null,
                },
            }, null, &pipelines);

            break :blk pipelines[0];
        },
    };

    return .{ .layout = layout, .handle = pipeline };
}

pub fn deinit(self: *Self, device: Device) void {
    device.proxy.destroyPipelineLayout(self.layout, null);
    device.proxy.destroyPipeline(self.handle, null);
    self.* = undefined;
}
