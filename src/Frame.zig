const vk = @import("vulkan");
const Device = @import("Device.zig");

const Self = @This();

pub const Options = struct {
    device: Device,
};

proxy: vk.CommandBufferProxy = undefined,
pool: vk.CommandPool = undefined,
buffer: vk.CommandBuffer = undefined,
swapchain_semaphor: vk.Semaphore = undefined,
render_semaphor: vk.Semaphore = undefined,
render_fence: vk.Fence = undefined,

pub fn init(options: Options) !Self {
    const device = options.device;

    var self: Self = .{};

    self.pool = try device.proxy.createCommandPool(
        &.{
            .queue_family_index = device.graphics_queue.family,
            .flags = .{ .reset_command_buffer = true },
        },
        null,
    );
    try device.proxy.allocateCommandBuffers(
        &.{
            .command_buffer_count = 1,
            .command_pool = self.pool,
            .level = .primary,
        },
        @ptrCast(&self.buffer),
    );
    self.render_fence = try device.proxy.createFence(
        &.{ .flags = .{ .signaled = true } },
        null,
    );
    self.swapchain_semaphor = try device.proxy.createSemaphore(
        &.{ .flags = .{} },
        null,
    );
    self.render_semaphor = try device.proxy.createSemaphore(
        &.{ .flags = .{} },
        null,
    );

    self.proxy = vk.CommandBufferProxy.init(self.buffer, device.proxy.wrapper);

    return self;
}

pub fn deinit(self: Self, device: Device) void {
    device.proxy.destroyCommandPool(self.pool, null);
    device.proxy.destroyFence(self.render_fence, null);
    device.proxy.destroySemaphore(self.swapchain_semaphor, null);
    device.proxy.destroySemaphore(self.render_semaphor, null);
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
                        .color = true,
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
