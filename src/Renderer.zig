const std = @import("std");
const c = @import("c");
const vk = @import("vulkan");
const Instance = @import("Instance.zig");
const Device = @import("Device.zig");
const Swapchain = @import("Swapchain.zig");

const Self = @This();

pub const Options = struct {
    gpa: std.mem.Allocator,
    name: [*c]const u8,
    window: *c.struct_GLFWwindow,
    actual_extent: vk.Extent2D,
    required_layer_names: [][*c]const u8,
    required_device_extensions: [][*c]const u8,
    required_instance_extensions: [][*c]const u8,
    base: *const vk.BaseWrapper,
};

const Frame = struct {
    pool: vk.CommandPool,
    buffer: vk.CommandBuffer,
    swapchain_semaphor: vk.Semaphore,
    render_semaphor: vk.Semaphore,
    render_fence: vk.Fence,
};

const AllocatedImage = struct {
    image: vk.Image,
    view: vk.ImageView,
    extent: vk.Extent3D,
    format: vk.Format,
};

instance: Instance = undefined,
device: Device = undefined,
swapchain: Swapchain = undefined,
frames: []Frame = undefined,
current_frame: u32 = 0,

pub fn init(options: Options) !Self {
    const gpa = options.gpa;
    var self: Self = .{};

    self.instance = try .init(.{
        .name = options.name,
        .gpa = gpa,
        .required_layer_names = options.required_layer_names,
        .required_extension_names = options.required_instance_extensions,
        .base = options.base,
        .window = options.window,
    });

    self.device = try .init(.{
        .instance = self.instance,
        .gpa = gpa,
        .required_device_extensions = options.required_device_extensions,
    });

    self.swapchain = try .init(.{
        .gpa = gpa,
        .instance = self.instance,
        .device = self.device,
        .actual_extent = options.actual_extent,
    });

    const total_frames = self.swapchain.images.len;
    self.frames = try gpa.alloc(Frame, total_frames);

    for (0..total_frames) |i| {
        self.frames[i].pool = try self.device.proxy.createCommandPool(
            &.{
                .queue_family_index = self.device.graphics_queue.family,
                .flags = .{ .reset_command_buffer = true },
            },
            null,
        );
        try self.device.proxy.allocateCommandBuffers(
            &.{
                .command_buffer_count = 1,
                .command_pool = self.frames[i].pool,
                .level = .primary,
            },
            @ptrCast(&self.frames[i].buffer),
        );
        self.frames[i].render_fence = try self.device.proxy.createFence(
            &.{ .flags = .{ .signaled = true } },
            null,
        );
        self.frames[i].swapchain_semaphor = try self.device.proxy.createSemaphore(
            &.{ .flags = .{} },
            null,
        );
        self.frames[i].render_semaphor = try self.device.proxy.createSemaphore(
            &.{ .flags = .{} },
            null,
        );
    }

    return self;
}

pub fn deinit(self: Self, gpa: std.mem.Allocator) !void {
    try self.device.proxy.deviceWaitIdle();

    for (self.frames) |data| {
        self.device.proxy.destroyCommandPool(data.pool, null);
        self.device.proxy.destroyFence(data.render_fence, null);
        self.device.proxy.destroySemaphore(data.swapchain_semaphor, null);
        self.device.proxy.destroySemaphore(data.render_semaphor, null);
    }

    gpa.free(self.frames);

    self.swapchain.deinit(gpa, self.device);
    self.device.deinit(gpa);
    self.instance.deinit(gpa);
}

pub fn draw(self: *Self) !void {
    const curr_frame = self.frames[self.current_frame % self.frames.len];
    _ = try self.device.proxy.waitForFences(
        &.{curr_frame.render_fence},
        .true,
        1_000_000_000,
    );
    try self.device.proxy.resetFences(&.{curr_frame.render_fence});
    const res = try self.device.proxy.acquireNextImageKHR(
        self.swapchain.swapchain,
        1_000_000_000,
        curr_frame.swapchain_semaphor,
        .null,
    );

    if (res.result != .success) {
        return error.AquiringCurrentImageFailed;
    }

    const image_index = res.image_index;
    const cmd = curr_frame.buffer;

    try self.device.proxy.resetCommandBuffer(cmd, .{
        .release_resources = false,
    });
    try self.device.proxy.beginCommandBuffer(cmd, &.{
        .flags = .{ .one_time_submit = true },
    });

    self.device.proxy.cmdPipelineBarrier2(cmd, &.{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = &.{vk.ImageMemoryBarrier2{
            .image = self.swapchain.images[image_index],
            .src_stage_mask = .{ .all_commands = true },
            .src_access_mask = .{ .memory_write = true },
            .dst_access_mask = .{ .memory_write = true, .memory_read = true },
            .dst_stage_mask = .{ .all_commands = true },
            .old_layout = .undefined,
            .new_layout = .general,
            .subresource_range = .{
                .aspect_mask = .{
                    .color = true,
                },
                .level_count = vk.REMAINING_MIP_LEVELS,
                .base_mip_level = 0,
                .base_array_layer = 0,
                .layer_count = vk.REMAINING_ARRAY_LAYERS,
            },
            .dst_queue_family_index = self.device.graphics_queue.family,
            .src_queue_family_index = self.device.graphics_queue.family,
        }},
    });

    const clear_color: vk.ClearColorValue = .{
        .float_32 = .{
            0,
            0,
            @abs(@sin(@as(f32, @floatFromInt(self.current_frame)) / 120.0)),
            1,
        },
    };

    self.device.proxy.cmdClearColorImage(
        cmd,
        self.swapchain.images[image_index],
        .general,
        &clear_color,
        &.{
            .{
                .aspect_mask = .{
                    .color = true,
                },
                .level_count = vk.REMAINING_MIP_LEVELS,
                .base_mip_level = 0,
                .base_array_layer = 0,
                .layer_count = vk.REMAINING_ARRAY_LAYERS,
            },
        },
    );

    self.device.proxy.cmdPipelineBarrier2(cmd, &.{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = &.{
            vk.ImageMemoryBarrier2{
                .image = self.swapchain.images[image_index],
                .src_stage_mask = .{ .all_commands = true },
                .src_access_mask = .{ .memory_write = true },
                .dst_access_mask = .{ .memory_write = true, .memory_read = true },
                .dst_stage_mask = .{ .all_commands = true },
                .old_layout = .general,
                .new_layout = .present_src_khr,
                .subresource_range = .{
                    .aspect_mask = .{
                        .color = true,
                    },
                    .level_count = vk.REMAINING_MIP_LEVELS,
                    .base_mip_level = 0,
                    .base_array_layer = 0,
                    .layer_count = vk.REMAINING_ARRAY_LAYERS,
                },
                .dst_queue_family_index = self.device.graphics_queue.family,
                .src_queue_family_index = self.device.graphics_queue.family,
            },
        },
    });

    try self.device.proxy.endCommandBuffer(cmd);

    try self.device.proxy.queueSubmit2(self.device.graphics_queue.handle, &.{
        vk.SubmitInfo2{
            .p_wait_semaphore_infos = &.{
                .{
                    .device_index = 0,
                    .semaphore = curr_frame.swapchain_semaphor,
                    .value = 1,
                    .stage_mask = .{ .color_attachment_output = true },
                },
            },
            .p_signal_semaphore_infos = &.{
                .{
                    .device_index = 0,
                    .semaphore = curr_frame.render_semaphor,
                    .value = 1,
                    .stage_mask = .{ .all_graphics = true },
                },
            },
            .wait_semaphore_info_count = 1,
            .signal_semaphore_info_count = 1,
            .command_buffer_info_count = 1,
            .p_command_buffer_infos = &.{.{
                .command_buffer = cmd,
                .device_mask = 0,
            }},
        },
    }, curr_frame.render_fence);

    const res1 = try self.device.proxy.queuePresentKHR(
        self.device.graphics_queue.handle,
        &.{
            .p_swapchains = &.{self.swapchain.swapchain},
            .swapchain_count = 1,
            .p_wait_semaphores = &.{curr_frame.render_semaphor},
            .wait_semaphore_count = 1,
            .p_image_indices = &.{image_index},
        },
    );

    if (res1 != .success) {
        return error.PresentingFailed;
    }

    self.current_frame += 1;
}
