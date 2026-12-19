const vk = @import("vulkan");
const Device = @import("Device.zig");
const Buffer = @import("Buffer.zig");
const Instance = @import("Instance.zig");

const Self = @This();

pub const Options = struct {
    instance: Instance,
    device: Device,
    mesh_descriptor: vk.DescriptorSet,
    effect_descriptor: vk.DescriptorSet,
    buffer_size: usize,
};

proxy: vk.CommandBufferProxy,
pool: vk.CommandPool,
buffer: Buffer,
swapchain_semaphor: vk.Semaphore,
render_semaphor: vk.Semaphore,
render_fence: vk.Fence,
mesh_descriptor: vk.DescriptorSet,
effect_descriptor: vk.DescriptorSet,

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

    var cmd_buffer: vk.CommandBuffer = undefined;
    try device.proxy.allocateCommandBuffers(
        &.{
            .command_buffer_count = 1,
            .command_pool = pool,
            .level = .primary,
        },
        @ptrCast(&cmd_buffer),
    );

    const proxy = vk.CommandBufferProxy.init(cmd_buffer, device.proxy.wrapper);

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
    errdefer device.proxy.destroySemaphore(render_semaphore, null);

    var buffer: Buffer = try .init(.{
        .instance = options.instance,
        .device = options.device,
        .memory = .{ .host_visible = true, .host_coherent = true },
        .usage = .{
            .storage_buffer = true,
            .shader_device_address = true,
        },
        .size = options.buffer_size,
    });
    errdefer buffer.deinit(device);

    _ = try buffer.memory.map(device);

    return .{
        .proxy = proxy,
        .render_fence = render_fence,
        .pool = pool,
        .swapchain_semaphor = swapchain_semaphore,
        .render_semaphor = render_semaphore,
        .buffer = buffer,
        .mesh_descriptor = options.mesh_descriptor,
        .effect_descriptor = options.effect_descriptor,
    };
}

pub fn deinit(self: *Self, device: Device) void {
    device.proxy.destroyCommandPool(self.pool, null);
    device.proxy.destroyFence(self.render_fence, null);
    device.proxy.destroySemaphore(self.swapchain_semaphor, null);
    device.proxy.destroySemaphore(self.render_semaphor, null);
    self.buffer.deinit(device);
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
