const std = @import("std");
const c = @import("c");
const vk = @import("vulkan");
const Instance = @import("Instance.zig");
const Queue = @import("Queue.zig");

const Self = @This();

pub const Options = struct {
    gpa: std.mem.Allocator,
    instance: Instance,
    required_device_extensions: [][*c]const u8,
};

proxy: vk.DeviceProxy,
physical_device: vk.PhysicalDevice,
graphics_queue: Queue,
present_queue: Queue,

pub fn init(options: Options) !Self {
    const gpa = options.gpa;

    const candidate = try chooseDevice(
        options.instance.proxy,
        gpa,
        options.instance.surface,
        options.required_device_extensions,
    );
    const physical_device = candidate.physical_device;
    const device = try initCandidate(
        options.instance.proxy,
        candidate,
        options.required_device_extensions,
    );

    const vkd = try gpa.create(vk.DeviceWrapper);
    vkd.* = vk.DeviceWrapper.load(
        device,
        options.instance.proxy.wrapper.dispatch.vkGetDeviceProcAddr.?,
    );
    const proxy = vk.DeviceProxy.init(device, vkd);
    const graphics_queue: Queue = .init(.{
        .family = candidate.queues.graphics_family,
        .device = proxy,
    });
    const present_queue: Queue = .init(.{
        .family = candidate.queues.present_family,
        .device = proxy,
    });

    return .{
        .graphics_queue = graphics_queue,
        .present_queue = present_queue,
        .proxy = proxy,
        .physical_device = physical_device,
    };
}

pub fn deinit(self: *Self, gpa: std.mem.Allocator) void {
    self.proxy.destroyDevice(null);
    gpa.destroy(self.proxy.wrapper);
    self.* = undefined;
}

const QueueAllocation = struct {
    graphics_family: u32,
    present_family: u32,
};

const DeviceCandidate = struct {
    physical_device: vk.PhysicalDevice,
    props: vk.PhysicalDeviceProperties,
    queues: QueueAllocation,
};

fn chooseDevice(
    instance: vk.InstanceProxy,
    allocator: std.mem.Allocator,
    surface: vk.SurfaceKHR,
    extension_names: [][*c]const u8,
) !DeviceCandidate {
    const pdevs = try instance.enumeratePhysicalDevicesAlloc(allocator);
    defer allocator.free(pdevs);

    for (pdevs) |pdev| {
        if (try checkSuitable(
            instance,
            pdev,
            allocator,
            surface,
            extension_names,
        )) |candidate| {
            return candidate;
        }
    }

    return error.NoSuitableDevice;
}

fn checkSuitable(
    instance: vk.InstanceProxy,
    pdev: vk.PhysicalDevice,
    allocator: std.mem.Allocator,
    surface: vk.SurfaceKHR,
    extension_names: [][*c]const u8,
) !?DeviceCandidate {
    if (!try checkExtensionsSupport(instance, pdev, allocator, extension_names)) {
        return null;
    }

    if (!try checkSurfaceSupport(instance, pdev, surface)) {
        return null;
    }

    if (try allocateQueues(instance, pdev, allocator, surface)) |allocation| {
        const props = instance.getPhysicalDeviceProperties(pdev);
        return DeviceCandidate{
            .physical_device = pdev,
            .props = props,
            .queues = allocation,
        };
    }

    return null;
}

fn checkSurfaceSupport(
    instance: vk.InstanceProxy,
    pdev: vk.PhysicalDevice,
    surface: vk.SurfaceKHR,
) !bool {
    var format_count: u32 = undefined;
    _ = try instance.getPhysicalDeviceSurfaceFormatsKHR(
        pdev,
        surface,
        &format_count,
        null,
    );

    var present_mode_count: u32 = undefined;
    _ = try instance.getPhysicalDeviceSurfacePresentModesKHR(
        pdev,
        surface,
        &present_mode_count,
        null,
    );

    return format_count > 0 and present_mode_count > 0;
}

fn checkExtensionsSupport(
    instance: vk.InstanceProxy,
    pdev: vk.PhysicalDevice,
    allocator: std.mem.Allocator,
    extension_names: [][*c]const u8,
) !bool {
    const propsv = try instance.enumerateDeviceExtensionPropertiesAlloc(pdev, null, allocator);
    defer allocator.free(propsv);

    for (extension_names) |ext| {
        for (propsv) |props| {
            if (std.mem.eql(
                u8,
                std.mem.span(ext),
                std.mem.sliceTo(&props.extension_name, 0),
            )) {
                break;
            }
        } else {
            return false;
        }
    }

    return true;
}

fn allocateQueues(
    instance: vk.InstanceProxy,
    pdev: vk.PhysicalDevice,
    allocator: std.mem.Allocator,
    surface: vk.SurfaceKHR,
) !?QueueAllocation {
    const families = try instance.getPhysicalDeviceQueueFamilyPropertiesAlloc(pdev, allocator);
    defer allocator.free(families);

    var graphics_family: ?u32 = null;
    var present_family: ?u32 = null;

    for (families, 0..) |properties, i| {
        const family: u32 = @intCast(i);

        if (graphics_family == null and properties.queue_flags.graphics) {
            graphics_family = family;
        }

        if (present_family == null and
            (try instance.getPhysicalDeviceSurfaceSupportKHR(pdev, family, surface)) == .true)
        {
            present_family = family;
        }
    }
    if (graphics_family != null and present_family != null) {
        return QueueAllocation{
            .graphics_family = graphics_family.?,
            .present_family = present_family.?,
        };
    }

    return null;
}

fn initCandidate(
    instance: vk.InstanceProxy,
    candidate: DeviceCandidate,
    extension_names: [][*c]const u8,
) !vk.Device {
    const priority = [_]f32{1};
    const qci = [_]vk.DeviceQueueCreateInfo{
        .{
            .queue_family_index = candidate.queues.graphics_family,
            .queue_count = 1,
            .p_queue_priorities = &priority,
        },
        .{
            .queue_family_index = candidate.queues.present_family,
            .queue_count = 1,
            .p_queue_priorities = &priority,
        },
    };

    const queue_count: u32 = if (candidate.queues.graphics_family == candidate.queues.present_family)
        1
    else
        2;

    return try instance.createDevice(candidate.physical_device, &.{
        .queue_create_info_count = queue_count,
        .p_queue_create_infos = &qci,
        .enabled_extension_count = @intCast(extension_names.len),
        .pp_enabled_extension_names = @ptrCast(extension_names.ptr),
        .enabled_layer_count = 0,
        .pp_enabled_layer_names = null,
        .p_next = &vk.PhysicalDeviceVulkan13Features{
            .dynamic_rendering = .true,
            .synchronization_2 = .true,
            .p_next = @ptrCast(@constCast(&vk.PhysicalDeviceVulkan12Features{
                .buffer_device_address = .true,
                .descriptor_indexing = .true,
                .runtime_descriptor_array = .true,
                .descriptor_binding_variable_descriptor_count = .true,
            })),
        },
        .p_enabled_features = &vk.PhysicalDeviceFeatures{
            .shader_int_64 = .true,
        },
    }, null);
}
