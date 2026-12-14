const std = @import("std");
const c = @import("c");
const vk = @import("vulkan");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");
const Memory = @import("Memory.zig");

const Self = @This();

pub const Options = struct {
    format: vk.Format,
    extent: vk.Extent3D,
    device: Device,
    instance: Instance,
    usage: vk.ImageUsageFlags,
};

image: vk.Image,
memory: Memory,
view: vk.ImageView,
extent: vk.Extent3D,
format: vk.Format,

pub fn init(options: Options) !Self {
    const sharing_mode: vk.SharingMode =
        if (options.device.graphics_queue.family == options.device.present_queue.family)
            .exclusive
        else
            .concurrent;

    const image = try options.device.proxy.createImage(&vk.ImageCreateInfo{
        .format = options.format,
        .extent = options.extent,
        .mip_levels = 1,
        .array_layers = 1,
        .samples = .{ .@"1" = true },
        .tiling = .optimal,
        .usage = options.usage,
        .image_type = .@"2d",
        .sharing_mode = sharing_mode,
        .initial_layout = .undefined,
    }, null);
    errdefer options.device.proxy.destroyImage(image, null);

    var memory: Memory = try .init(.{
        .target = .{
            .image = image,
        },
        .flags = .{ .device_local = true },
        .device = options.device,
        .instance = options.instance,
    });
    errdefer memory.deinit(options.device);

    const view = try options.device.proxy.createImageView(&.{
        .image = image,
        .format = options.format,
        .view_type = .@"2d",
        .components = .{
            .r = .identity,
            .g = .identity,
            .b = .identity,
            .a = .identity,
        },
        .subresource_range = .{
            .aspect_mask = vk.ImageAspectFlags{
                .color = !options.usage.depth_stencil_attachment,
                .depth = options.usage.depth_stencil_attachment,
            },
            .base_mip_level = 0,
            .level_count = 1,
            .base_array_layer = 0,
            .layer_count = 1,
        },
    }, null);

    return .{
        .extent = .{
            .width = options.extent.width,
            .height = options.extent.height,
            .depth = 1,
        },
        .format = options.format,
        .image = image,
        .view = view,
        .memory = memory,
    };
}

pub fn deinit(self: *Self, device: Device) void {
    device.proxy.destroyImage(self.image, null);
    self.memory.deinit(device);
    device.proxy.destroyImageView(self.view, null);
    self.* = undefined;
}

pub fn writeTo(self: Self, device: Device, descriptor: vk.DescriptorSet) void {
    device.proxy.updateDescriptorSets(&.{
        .{
            .descriptor_count = 1,
            .descriptor_type = .storage_image,
            .dst_set = descriptor,
            .dst_array_element = 0,
            .dst_binding = 0,
            .p_image_info = &.{
                .{
                    .image_layout = .general,
                    .image_view = self.view,
                    .sampler = .null,
                },
            },
        },
    }, null);
}
