const std = @import("std");
const c = @import("c");
const vk = @import("vulkan");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");

const Self = @This();

pub const Options = struct {
    format: vk.Format,
    extent: vk.Extent3D,
    device: Device,
    instance: Instance,
};

image: vk.Image = undefined,
memory: vk.DeviceMemory = undefined,
view: vk.ImageView = undefined,
extent: vk.Extent3D,
format: vk.Format,

pub fn init(options: Options) !Self {
    var self: Self = .{
        .extent = .{
            .width = options.extent.width,
            .height = options.extent.height,
            .depth = 1,
        },
        .format = .r16g16b16a16_sfloat,
    };

    const sharing_mode: vk.SharingMode =
        if (options.device.graphics_queue.family == options.device.present_queue.family)
            .exclusive
        else
            .concurrent;

    self.image = try options.device.proxy.createImage(&vk.ImageCreateInfo{
        .format = options.format,
        .extent = options.extent,
        .mip_levels = 1,
        .array_layers = 1,
        .samples = .{ .@"1" = true },
        .tiling = .optimal,
        .usage = .{
            .transfer_src = true,
            .transfer_dst = true,
            .storage = true,
            .color_attachment = true,
        },
        .image_type = .@"2d",
        .sharing_mode = sharing_mode,
        .initial_layout = .undefined,
    }, null);

    const mem_req = options.device.proxy.getImageMemoryRequirements(self.image);
    self.memory = try options.device.proxy.allocateMemory(&.{
        .allocation_size = mem_req.size,
        .memory_type_index = getMemoryTypeIndex(
            options.instance,
            options.device,
            mem_req.memory_type_bits,
            .{ .device_local = true },
        ),
    }, null);

    try options.device.proxy.bindImageMemory(self.image, self.memory, 0);

    self.view = try options.device.proxy.createImageView(&.{
        .image = self.image,
        .format = options.format,
        .view_type = .@"2d",
        .components = .{
            .r = .identity,
            .g = .identity,
            .b = .identity,
            .a = .identity,
        },
        .subresource_range = .{
            .aspect_mask = .{ .color = true },
            .base_mip_level = 0,
            .level_count = 1,
            .base_array_layer = 0,
            .layer_count = 1,
        },
    }, null);

    return self;
}

pub fn deinit(self: Self, device: Device) void {
    device.proxy.destroyImage(self.image, null);
    device.proxy.freeMemory(self.memory, null);
    device.proxy.destroyImageView(self.view, null);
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

fn getMemoryTypeIndex(
    instance: Instance,
    device: Device,
    type_bits: u32,
    flags: vk.MemoryPropertyFlags,
) u32 {
    const props = instance.proxy.getPhysicalDeviceMemoryProperties(device.physical_device);

    var bits = type_bits;
    for (props.memory_types[0..props.memory_type_count], 0..) |mem_type, i| {
        if (bits & 1 == 1) {
            if (std.meta.eql(mem_type.property_flags, flags)) {
                return @intCast(i);
            }
        }

        bits >>= 1;
    }

    return 0;
}
