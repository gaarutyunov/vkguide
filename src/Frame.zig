const vk = @import("vulkan");
const Device = @import("Device.zig");

const Self = @This();

pub const Options = struct {
    device: Device,
};

proxy: vk.CommandBufferProxy,
pool: vk.CommandPool,
buffer: vk.CommandBuffer,
swapchain_semaphor: vk.Semaphore,
render_semaphor: vk.Semaphore,
render_fence: vk.Fence,

pub fn init(options: Options) !Self {
    const device = options.device;

    const pool = try device.proxy.createCommandPool(
        &.{
            .queue_family_index = device.graphics_queue.family,
            .flags = .{ .reset_command_buffer = true },
        },
        null,
    );
    errdefer device.proxy.destroyCommandPool(pool, null);

    var buffer: vk.CommandBuffer = undefined;
    try device.proxy.allocateCommandBuffers(
        &.{
            .command_buffer_count = 1,
            .command_pool = pool,
            .level = .primary,
        },
        @ptrCast(&buffer),
    );

    const render_fence = try device.proxy.createFence(
        &.{ .flags = .{ .signaled = true } },
        null,
    );
    errdefer device.proxy.destroyFence(render_fence, null);

    const swapchain_semaphore = try device.proxy.createSemaphore(
        &.{ .flags = .{} },
        null,
    );
    errdefer device.proxy.destroySemaphore(swapchain_semaphore, null);

    const render_semaphore = try device.proxy.createSemaphore(
        &.{ .flags = .{} },
        null,
    );

    const proxy = vk.CommandBufferProxy.init(buffer, device.proxy.wrapper);

    return .{
        .proxy = proxy,
        .render_fence = render_fence,
        .pool = pool,
        .buffer = buffer,
        .swapchain_semaphor = swapchain_semaphore,
        .render_semaphor = render_semaphore,
    };
}

pub fn deinit(self: *Self, device: Device) void {
    device.proxy.destroyCommandPool(self.pool, null);
    device.proxy.destroyFence(self.render_fence, null);
    device.proxy.destroySemaphore(self.swapchain_semaphor, null);
    device.proxy.destroySemaphore(self.render_semaphor, null);
    self.* = undefined;
}

pub fn wait(self: Self, device: Device) !void {
    _ = try device.proxy.waitForFences(
        &.{self.render_fence},
        .true,
        1_000_000_000,
    );
    try device.proxy.resetFences(&.{self.render_fence});
}

pub fn begin(self: Self) !void {
    try self.proxy.resetCommandBuffer(.{
        .release_resources = false,
    });
    try self.proxy.beginCommandBuffer(&.{
        .flags = .{ .one_time_submit = true },
    });
}

pub fn clear(self: Self, image: vk.Image, color: vk.ClearColorValue) void {
    self.proxy.clearColorImage(
        image,
        .general,
        &color,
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
}

pub fn end(self: Self) !void {
    try self.proxy.endCommandBuffer();
}

pub fn transitionImage(
    self: Self,
    image: vk.Image,
    old_layout: vk.ImageLayout,
    new_layout: vk.ImageLayout,
    queue_family: u32,
) void {
    self.proxy.pipelineBarrier2(&.{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = &.{
            .{
                .image = image,
                .src_stage_mask = .{ .all_commands = true },
                .src_access_mask = .{ .memory_write = true },
                .dst_access_mask = .{ .memory_write = true, .memory_read = true },
                .dst_stage_mask = .{ .all_commands = true },
                .old_layout = old_layout,
                .new_layout = new_layout,
                .subresource_range = .{
                    .aspect_mask = .{
                        .color = new_layout != .depth_attachment_optimal,
                        .depth = new_layout == .depth_attachment_optimal,
                    },
                    .level_count = vk.REMAINING_MIP_LEVELS,
                    .base_mip_level = 0,
                    .base_array_layer = 0,
                    .layer_count = vk.REMAINING_ARRAY_LAYERS,
                },
                .dst_queue_family_index = queue_family,
                .src_queue_family_index = queue_family,
            },
        },
    });
}

pub fn copyImageToImage(
    self: Self,
    src_image: vk.Image,
    dst_image: vk.Image,
    src_size: vk.Extent2D,
    dst_size: vk.Extent2D,
) void {
    self.proxy.blitImage2(&vk.BlitImageInfo2{
        .src_image = src_image,
        .dst_image = dst_image,
        .src_image_layout = .transfer_src_optimal,
        .dst_image_layout = .transfer_dst_optimal,
        .filter = .linear,
        .region_count = 1,
        .p_regions = &.{
            .{
                .src_subresource = .{
                    .aspect_mask = .{ .color = true },
                    .layer_count = 1,
                    .base_array_layer = 0,
                    .mip_level = 0,
                },
                .dst_subresource = .{
                    .aspect_mask = .{ .color = true },
                    .layer_count = 1,
                    .base_array_layer = 0,
                    .mip_level = 0,
                },
                .src_offsets = .{
                    .{ .x = 0, .y = 0, .z = 0 },
                    .{ .x = @intCast(src_size.width), .y = @intCast(src_size.height), .z = 1 },
                },
                .dst_offsets = .{
                    .{ .x = 0, .y = 0, .z = 0 },
                    .{ .x = @intCast(dst_size.width), .y = @intCast(dst_size.height), .z = 1 },
                },
            },
        },
    });
}
