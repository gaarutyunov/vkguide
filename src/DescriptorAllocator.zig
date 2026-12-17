const std = @import("std");
const vk = @import("vulkan");
const Device = @import("Device.zig");

const Self = @This();

pub const Options = struct {
    device: Device,
    max_sets: u32,
    pool_sizes: []const vk.DescriptorPoolSize,
    flags: vk.DescriptorPoolCreateFlags = .{},
};

pool: vk.DescriptorPool,

pub fn init(options: Options) !Self {
    const pool = try options.device.proxy.createDescriptorPool(&.{
        .max_sets = options.max_sets,
        .p_pool_sizes = @ptrCast(options.pool_sizes.ptr),
        .pool_size_count = @intCast(options.pool_sizes.len),
        .flags = options.flags,
    }, null);

    return .{
        .pool = pool,
    };
}

pub const AllocOptions = struct {
    device: Device,
    layout: vk.DescriptorSetLayout,
    variable_count: []const u32 = &.{},
};

pub fn alloc(
    self: Self,
    options: AllocOptions,
) !vk.DescriptorSet {
    const device = options.device;
    const layout = options.layout;
    var descriptor: vk.DescriptorSet = undefined;

    try device.proxy.allocateDescriptorSets(&.{
        .descriptor_pool = self.pool,
        .descriptor_set_count = 1,
        .p_set_layouts = @ptrCast(&[_]vk.DescriptorSetLayout{layout}),
        .p_next = if (options.variable_count.len != 0)
            @ptrCast(&vk.DescriptorSetVariableDescriptorCountAllocateInfoEXT{
                .descriptor_set_count = @intCast(options.variable_count.len),
                .p_descriptor_counts = @ptrCast(options.variable_count.ptr),
            })
        else
            null,
    }, @ptrCast(&descriptor));

    return descriptor;
}

pub fn reset(self: Self, device: Device) void {
    device.proxy.resetDescriptorPool(self.pool, .{});
}

pub fn deinit(self: *Self, device: Device) void {
    device.proxy.destroyDescriptorPool(self.pool, null);
    self.* = undefined;
}
