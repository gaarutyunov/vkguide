const vk = @import("vulkan");
const Device = @import("Device.zig");
const Queue = @import("Queue.zig");

const Self = @This();

pub const Options = struct {
    device: Device,
};

proxy: vk.CommandBufferProxy,
pool: vk.CommandPool,
fence: vk.Fence,

pub fn init(options: Options) !Self {
    const pool = try options.device.proxy.createCommandPool(&.{
        .queue_family_index = options.device.graphics_queue.family,
        .flags = .{ .reset_command_buffer = true },
    }, null);
    errdefer options.device.proxy.destroyCommandPool(pool, null);

    var buffer: vk.CommandBuffer = undefined;

    try options.device.proxy.allocateCommandBuffers(&.{
        .command_buffer_count = 1,
        .command_pool = pool,
        .level = .primary,
    }, @ptrCast(&buffer));

    const proxy = vk.CommandBufferProxy.init(buffer, options.device.proxy.wrapper);

    const fence = try options.device.proxy.createFence(&.{}, null);

    return .{
        .fence = fence,
        .proxy = proxy,
        .pool = pool,
    };
}

pub fn submit(
    self: Self,
    device: Device,
    comptime T: type,
    callback: *const fn (T, vk.CommandBufferProxy) void,
    ctx: T,
) !void {
    try device.proxy.resetFences(&.{self.fence});
    try self.proxy.resetCommandBuffer(.{});

    try self.proxy.beginCommandBuffer(&.{ .flags = .{ .one_time_submit = true } });
    callback(ctx, self.proxy);
    try self.proxy.endCommandBuffer();

    try device.graphics_queue.submit(.{
        .fence = self.fence,
        .cmd = self.proxy.handle,
    });

    _ = try device.proxy.waitForFences(&.{self.fence}, .true, 9_999_999_999);
}

pub fn deinit(self: *Self, device: Device) void {
    device.proxy.destroyCommandPool(self.pool, null);
    device.proxy.destroyFence(self.fence, null);
    self.* = undefined;
}
