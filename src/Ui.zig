const std = @import("std");
const vk = @import("vulkan");
const c = @import("c");
const DescriptorAllocator = @import("DescriptorAllocator.zig");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");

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
            .gpa = options.gpa,
            .max_sets = 1000,
            .ratios = &.{
                .{
                    .descriptor_type = .sampler,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .combined_image_sampler,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .sampled_image,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .storage_image,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .uniform_texel_buffer,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .storage_texel_buffer,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .uniform_buffer,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .storage_buffer,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .uniform_buffer_dynamic,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .storage_buffer_dynamic,
                    .ratio = 1.0,
                },
                .{
                    .descriptor_type = .input_attachment,
                    .ratio = 1.0,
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

    if (!c.ImGui_ImplGlfw_InitForVulkan(options.window, false))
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
                .colorAttachmentCount = 1,
                .pColorAttachmentFormats = @ptrCast(&.{options.format}),
            },
            .MSAASamples = c.VK_SAMPLE_COUNT_1_BIT,
        },
    })))) return error.ImGuiVulkanInitFailed;

    return self;
}

pub fn deinit(self: Self, device: Device) void {
    c.ImGui_ImplVulkan_Shutdown();
    self.descriptor_allocator.deinit(device);
}

fn imguiLoadFunction(
    name: [*c]const u8,
    user_data: ?*anyopaque,
) callconv(.c) c.PFN_vkVoidFunction {
    return c.glfwGetInstanceProcAddress(@ptrCast(user_data), name);
}
