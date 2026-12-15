const vk = @import("vulkan");

const Self = @This();

pub const Options = struct {
    family: u32,
    device: vk.DeviceProxy,
};

family: u32,
proxy: vk.QueueProxy,

pub fn init(options: Options) Self {
    const queue = options.device.getDeviceQueue(options.family, 0);

    const proxy = vk.QueueProxy.init(queue, options.device.wrapper);

    return .{ .proxy = proxy, .family = options.family };
}

pub const SubmitOptions = struct {
    wait_semaphore: ?vk.Semaphore = null,
    signal_semaphore: ?vk.Semaphore = null,
    cmd: vk.CommandBuffer,
    fence: vk.Fence,
};

pub fn submit(self: Self, options: SubmitOptions) !void {
    try self.proxy.submit2(&.{
        .{
            .p_wait_semaphore_infos = if (options.wait_semaphore) |sem| &.{
                .{
                    .device_index = 0,
                    .semaphore = sem,
                    .value = 1,
                    .stage_mask = .{ .color_attachment_output = true },
                },
            } else null,
            .p_signal_semaphore_infos = if (options.signal_semaphore) |sem| &.{
                .{
                    .device_index = 0,
                    .semaphore = sem,
                    .value = 1,
                    .stage_mask = .{ .all_graphics = true },
                },
            } else null,
            .wait_semaphore_info_count = if (options.wait_semaphore) |_| 1 else 0,
            .signal_semaphore_info_count = if (options.signal_semaphore) |_| 1 else 0,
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
    const res = try self.proxy.presentKHR(
        &.{
            .p_swapchains = &.{options.swapchain},
            .swapchain_count = 1,
            .p_wait_semaphores = &.{options.wait_semaphore},
            .wait_semaphore_count = 1,
            .p_image_indices = &.{options.image_index},
        },
    );
    if (res == .suboptimal_khr) {
        return error.SuboptimalKHR;
    }
}
