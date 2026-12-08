const vk = @import("vulkan");

const Self = @This();

pub const Options = struct {
    family: u32,
    device: vk.DeviceProxy,
};

family: u32,
proxy: vk.QueueProxy = undefined,

pub fn init(options: Options) Self {
    var self: Self = .{ .family = options.family };

    const queue = options.device.getDeviceQueue(self.family, 0);

    self.proxy = vk.QueueProxy.init(queue, options.device.wrapper);

    return self;
}

pub const SubmitOptions = struct {
    wait_semaphore: vk.Semaphore,
    signal_semaphore: vk.Semaphore,
    cmd: vk.CommandBuffer,
    fence: vk.Fence,
};

pub fn submit(self: Self, options: SubmitOptions) !void {
    try self.proxy.submit2(&.{
        .{
            .p_wait_semaphore_infos = &.{
                .{
                    .device_index = 0,
                    .semaphore = options.wait_semaphore,
                    .value = 1,
                    .stage_mask = .{ .color_attachment_output = true },
                },
            },
            .p_signal_semaphore_infos = &.{
                .{
                    .device_index = 0,
                    .semaphore = options.signal_semaphore,
                    .value = 1,
                    .stage_mask = .{ .all_graphics = true },
                },
            },
            .wait_semaphore_info_count = 1,
            .signal_semaphore_info_count = 1,
            .command_buffer_info_count = 1,
            .p_command_buffer_infos = &.{
                .{
                    .command_buffer = options.cmd,
                    .device_mask = 0,
                },
            },
        },
    }, options.fence);
}

pub const PresentOptions = struct {
    wait_semaphore: vk.Semaphore,
    swapchain: vk.SwapchainKHR,
    image_index: u32,
};

pub fn present(self: Self, options: PresentOptions) !void {
    _ = try self.proxy.presentKHR(
        &.{
            .p_swapchains = &.{options.swapchain},
            .swapchain_count = 1,
            .p_wait_semaphores = &.{options.wait_semaphore},
            .wait_semaphore_count = 1,
            .p_image_indices = &.{options.image_index},
        },
    );
}
