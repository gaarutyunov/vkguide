const std = @import("std");
const vk = @import("vulkan");
const c = @import("c");
const DescriptorAllocator = @import("DescriptorAllocator.zig");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");
const Frame = @import("Frame.zig");

const Self = @This();

pub const Options = struct {
    gpa: std.mem.Allocator,
    device: Device,
    format: vk.Format,
    window: *c.struct_GLFWwindow,
    instance: Instance,
};

descriptor_allocator: DescriptorAllocator,

pub fn init(options: Options) !Self {
    const self: Self = .{
        .descriptor_allocator = try .init(.{
            .max_sets = 1000,
            .pool_sizes = &.{
                .{
                    .type = .sampler,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .combined_image_sampler,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .sampled_image,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .storage_image,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .uniform_texel_buffer,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .storage_texel_buffer,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .uniform_buffer,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .storage_buffer,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .uniform_buffer_dynamic,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .storage_buffer_dynamic,
                    .descriptor_count = 1000,
                },
                .{
                    .type = .input_attachment,
                    .descriptor_count = 1000,
                },
            },
            .device = options.device,
            .flags = .{
                .free_descriptor_set = true,
            },
        }),
    };

    _ = c.igCreateContext(@ptrCast(@alignCast(@as(?*anyopaque, null)))) orelse
        return error.ImGuiCreateContextFailed;

    if (!c.ImGui_ImplVulkan_LoadFunctions(
        c.VK_API_VERSION_1_3,
        &imguiLoadFunction,
        @ptrCast(options.instance.proxy.handle),
    )) return error.ImGuiVulkanLoadFailed;

    if (!c.ImGui_ImplGlfw_InitForVulkan(options.window, true))
        return error.ImGuiGlfwInitFailed;

    if (!c.ImGui_ImplVulkan_Init(@ptrCast(@constCast(&c.struct_ImGui_ImplVulkan_InitInfo{
        .Instance = @ptrCast(options.instance.proxy.handle),
        .PhysicalDevice = @ptrCast(options.device.physical_device),
        .Device = @ptrCast(options.device.proxy.handle),
        .Queue = @ptrCast(options.device.graphics_queue.proxy.handle),
        .DescriptorPool = @ptrFromInt(@backingInt(self.descriptor_allocator.pool)),
        .MinImageCount = 3,
        .ImageCount = 3,
        .UseDynamicRendering = true,
        .PipelineInfoMain = c.struct_ImGui_ImplVulkan_PipelineInfo{
            .PipelineRenderingCreateInfo = .{
                .sType = c.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
                .colorAttachmentCount = 1,
                .pColorAttachmentFormats = @ptrCast(&.{options.format}),
            },
            .MSAASamples = c.VK_SAMPLE_COUNT_1_BIT,
        },
    })))) return error.ImGuiVulkanInitFailed;

    return self;
}

pub fn deinit(self: *Self, device: Device) void {
    c.ImGui_ImplVulkan_Shutdown();
    self.descriptor_allocator.deinit(device);
}

pub const Widget = union(enum) {
    txt: struct {
        fmt: []const u8,
        args: []const u8,
    },
    input: union(enum) {
        slider_float: struct {
            label: []const u8,
            binding: *f32,
            min: f32,
            max: f32,
        },
        slider_int: struct {
            label: []const u8,
            binding: *i32,
            min: i32,
            max: i32,
        },
        input_float4: struct {
            label: []const u8,
            binding: *const [4]f32,
        },
    },

    pub fn text(fmt: []const u8, args: []const u8) Widget {
        return .{ .txt = .{ .fmt = fmt, .args = args } };
    }

    pub fn sliderFloat(label: []const u8, binding: *f32, min: f32, max: f32) Widget {
        return .{
            .input = .{
                .slider_float = .{
                    .binding = binding,
                    .label = label,
                    .min = min,
                    .max = max,
                },
            },
        };
    }

    pub fn sliderInt(label: []const u8, binding: *i32, min: i32, max: i32) Widget {
        return .{
            .input = .{
                .slider_int = .{
                    .binding = binding,
                    .label = label,
                    .min = min,
                    .max = max,
                },
            },
        };
    }

    pub fn inputFloat4(label: []const u8, binding: *const [4]f32) Widget {
        return .{
            .input = .{
                .input_float4 = .{
                    .label = label,
                    .binding = binding,
                },
            },
        };
    }
};

pub fn render(widgets: []const Widget) void {
    if (c.igBegin("background", @ptrCast(@as(?*anyopaque, null)), 0)) {
        for (widgets) |widget| {
            switch (widget) {
                .txt => |txt| _ = c.igTextV(
                    @ptrCast(txt.fmt.ptr),
                    @ptrCast(@alignCast(@constCast(txt.args.ptr))),
                ),
                .input => |inp| switch (inp) {
                    .slider_float => |wgt| {
                        _ = c.igSliderFloat(
                            @ptrCast(wgt.label.ptr),
                            @ptrCast(@constCast(wgt.binding)),
                            wgt.min,
                            wgt.max,
                            @ptrCast(@as(?*anyopaque, null)),
                            0,
                        );
                    },
                    .slider_int => |wgt| {
                        _ = c.igSliderInt(
                            @ptrCast(wgt.label.ptr),
                            @ptrCast(@constCast(wgt.binding)),
                            wgt.min,
                            wgt.max,
                            @ptrCast(@as(?*anyopaque, null)),
                            0,
                        );
                    },
                    .input_float4 => |wgt| {
                        _ = c.igInputFloat4(
                            @ptrCast(wgt.label.ptr),
                            @ptrCast(@constCast(wgt.binding)),
                            @ptrCast(@as(?*anyopaque, null)),
                            0,
                        );
                    },
                },
            }
        }
    }

    c.igEnd();
    c.igRender();
}

pub fn draw(frame: Frame, image_view: vk.ImageView, extent: vk.Extent2D) void {
    frame.proxy.beginRendering(&.{
        .color_attachment_count = 1,
        .layer_count = 1,
        .render_area = .{ .extent = extent, .offset = .{ .x = 0, .y = 0 } },
        .view_mask = 0,
        .p_color_attachments = &.{
            .{
                .image_view = image_view,
                .clear_value = .{ .color = .{ .float_32 = .{ 0, 0, 0, 0 } } },
                .image_layout = .color_attachment_optimal,
                .load_op = .load,
                .store_op = .store,
                .resolve_image_layout = .color_attachment_optimal,
                .resolve_mode = .{},
                .resolve_image_view = .null,
            },
        },
    });
    defer frame.proxy.endRendering();

    c.ImGui_ImplVulkan_RenderDrawData(
        c.igGetDrawData(),
        @ptrCast(frame.proxy.handle),
        null,
    );
}

fn imguiLoadFunction(
    name: [*c]const u8,
    user_data: ?*anyopaque,
) callconv(.c) c.PFN_vkVoidFunction {
    return c.glfwGetInstanceProcAddress(@ptrCast(user_data), name);
}
