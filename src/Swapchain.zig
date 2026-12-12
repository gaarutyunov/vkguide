const std = @import("std");
const c = @import("c");
const vk = @import("vulkan");
const Instance = @import("Instance.zig");
const Device = @import("Device.zig");
const Image = @import("Image.zig");

const Self = @This();

pub const Options = struct {
    gpa: std.mem.Allocator,
    instance: Instance,
    device: Device,
    actual_extent: vk.Extent2D,
};

swapchain: vk.SwapchainKHR,
extent: vk.Extent2D,
images: []vk.Image,
views: []vk.ImageView,
format: vk.Format,

pub fn init(options: Options) !Self {
    const gpa = options.gpa;
    const device = options.device;
    const instance = options.instance;
    const physical_device = device.physical_device;
    const surface = instance.surface;

    const caps = try instance.proxy.getPhysicalDeviceSurfaceCapabilitiesKHR(
        physical_device,
        surface,
    );

    const surface_format = try chooseFormat(instance.proxy, physical_device, surface, gpa);
    const present_mode = try choosePresentMode(instance.proxy, physical_device, surface, gpa);
    const extent = try chooseExtent(caps, options.actual_extent);

    if (extent.height == 0 or extent.width == 0) return error.InvalidExtent;

    const image_count = @min(caps.max_image_count, caps.min_image_count + 1);

    const qfi = [_]u32{
        device.graphics_queue.family,
        device.present_queue.family,
    };
    const sharing_mode: vk.SharingMode = if (qfi[0] != qfi[1])
        .concurrent
    else
        .exclusive;

    const swapchain = try device.proxy.createSwapchainKHR(&.{
        .min_image_count = image_count,
        .surface = surface,
        .image_format = surface_format.format,
        .image_color_space = surface_format.color_space,
        .image_extent = extent,
        .image_array_layers = 1,
        .image_usage = .{
            .color_attachment = true,
            .transfer_dst = true,
        },
        .present_mode = present_mode,
        .clipped = .true,
        .composite_alpha = .{ .opaque_khr = true },
        .image_sharing_mode = sharing_mode,
        .queue_family_index_count = qfi.len,
        .p_queue_family_indices = &qfi,
        .pre_transform = caps.current_transform,
    }, null);
    errdefer device.proxy.destroySwapchainKHR(swapchain, null);

    const images = try device.proxy.getSwapchainImagesAllocKHR(
        swapchain,
        gpa,
    );
    errdefer gpa.free(images);
    const views = try gpa.alloc(vk.ImageView, images.len);
    errdefer gpa.free(views);

    for (images, 0..) |image, i| {
        views[i] = try device.proxy.createImageView(&.{
            .image = image,
            .format = surface_format.format,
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
        errdefer device.proxy.destroyImageView(views[i], null);
    }

    return .{
        .views = views,
        .swapchain = swapchain,
        .format = surface_format.format,
        .images = images,
        .extent = extent,
    };
}

pub fn deinit(self: *Self, gpa: std.mem.Allocator, device: Device) void {
    for (self.views) |view| {
        device.proxy.destroyImageView(view, null);
    }
    gpa.free(self.views);
    gpa.free(self.images);
    device.proxy.destroySwapchainKHR(self.swapchain, null);
    self.* = undefined;
}

fn chooseFormat(
    instance: vk.InstanceProxy,
    device: vk.PhysicalDevice,
    surface: vk.SurfaceKHR,
    gpa: std.mem.Allocator,
) !vk.SurfaceFormatKHR {
    const preferred: vk.SurfaceFormatKHR = .{
        .format = .b8g8r8_unorm,
        .color_space = .srgb_nonlinear_khr,
    };

    const available_formats =
        try instance.getPhysicalDeviceSurfaceFormatsAllocKHR(
            device,
            surface,
            gpa,
        );
    defer gpa.free(available_formats);

    for (available_formats) |format| {
        if (std.meta.eql(preferred, format)) {
            return preferred;
        }
    }

    return available_formats[0];
}

fn choosePresentMode(
    instance: vk.InstanceProxy,
    device: vk.PhysicalDevice,
    surface: vk.SurfaceKHR,
    gpa: std.mem.Allocator,
) !vk.PresentModeKHR {
    const preferred: vk.PresentModeKHR = .fifo_khr;

    const available_modes =
        try instance.getPhysicalDeviceSurfacePresentModesAllocKHR(
            device,
            surface,
            gpa,
        );
    defer gpa.free(available_modes);

    for (available_modes) |mode| {
        if (preferred == mode) {
            return preferred;
        }
    }

    return preferred;
}

fn chooseExtent(
    caps: vk.SurfaceCapabilitiesKHR,
    actual_extent: vk.Extent2D,
) !vk.Extent2D {
    if (caps.current_extent.width != std.math.maxInt(u32)) {
        return caps.current_extent;
    }

    return .{
        .width = std.math.clamp(
            actual_extent.width,
            caps.min_image_extent.width,
            caps.max_image_extent.width,
        ),
        .height = std.math.clamp(
            actual_extent.height,
            caps.min_image_extent.height,
            caps.max_image_extent.height,
        ),
    };
}
