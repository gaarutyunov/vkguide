const std = @import("std");
const vk = @import("vulkan");
const Instance = @import("Instance.zig");
const Device = @import("Device.zig");

const Self = @This();

pub const Options = struct {
    instance: Instance,
    device: Device,
    target: union(enum) {
        image: vk.Image,
        buffer: vk.Buffer,
    },
    flags: vk.MemoryPropertyFlags,
    allocate_flags: ?vk.MemoryAllocateFlags = null,
};

handle: vk.DeviceMemory,
mapped: ?*anyopaque = null,
size: usize,

pub fn init(options: Options) !Self {
    const mem_req = switch (options.target) {
        .image => |image| options.device.proxy.getImageMemoryRequirements(image),
        .buffer => |buffer| options.device.proxy.getBufferMemoryRequirements(buffer),
    };

    const handle = try options.device.proxy.allocateMemory(&.{
        .allocation_size = mem_req.size,
        .memory_type_index = getMemoryTypeIndex(
            options.instance,
            options.device,
            mem_req.memory_type_bits,
            options.flags,
        ),
        .p_next = if (options.allocate_flags) |flags| &vk.MemoryAllocateFlagsInfo{
            .flags = flags,
            .device_mask = 0,
        } else null,
    }, null);
    errdefer options.device.proxy.freeMemory(handle, null);

    switch (options.target) {
        .image => |image| try options.device.proxy.bindImageMemory(image, handle, 0),
        .buffer => |buffer| try options.device.proxy.bindBufferMemory(buffer, handle, 0),
    }

    return .{ .handle = handle, .size = mem_req.size };
}

pub fn map(self: *Self, device: Device) !*anyopaque {
    return self.mapped orelse {
        self.mapped = try device.proxy.mapMemory(self.handle, 0, self.size, .{});
        return self.mapped.?;
    };
}

pub fn CopyOptions(comptime T: type) type {
    return struct {
        device: Device,
        offset: usize = 0,
        value: []const T,
    };
}

pub fn memcpy(self: *Self, comptime T: type, options: CopyOptions(T)) !void {
    const ptr: [*]volatile T = @ptrCast(@alignCast(try self.map(options.device)));

    const buffer = ptr[0..self.size];

    @memcpy(buffer[options.offset..][0..options.value.len], options.value);
}

pub fn deinit(self: *Self, device: Device) void {
    device.proxy.freeMemory(self.handle, null);
    self.* = undefined;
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
            if (mem_type.property_flags.contains(flags)) {
                return @intCast(i);
            }
        }

        bits >>= 1;
    }

    return 0;
}
