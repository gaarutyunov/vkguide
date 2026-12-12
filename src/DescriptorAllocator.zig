const std = @import("std");
const vk = @import("vulkan");
const Device = @import("Device.zig");

const Self = @This();

pub const Ratio = struct {
    descriptor_type: vk.DescriptorType,
    ratio: f32,
};

pub const Options = struct {
    gpa: std.mem.Allocator,
    device: Device,
    max_sets: u32,
    ratios: []const Ratio,
    flags: vk.DescriptorPoolCreateFlags = .{},
};

pool: vk.DescriptorPool,

pub fn init(options: Options) !Self {
    const gpa = options.gpa;

    var list: std.ArrayList(vk.DescriptorPoolSize) = try .initCapacity(
        gpa,
        options.ratios.len,
    );
    defer list.deinit(gpa);

    for (options.ratios) |ratio| {
        list.appendAssumeCapacity(.{
            .descriptor_count = @trunc(ratio.ratio * @as(f32, @floatFromInt(options.max_sets))),
            .type = ratio.descriptor_type,
        });
    }

    const pool = try options.device.proxy.createDescriptorPool(&.{
        .max_sets = options.max_sets,
        .p_pool_sizes = @ptrCast(list.items.ptr),
        .pool_size_count = @intCast(list.items.len),
        .flags = options.flags,
    }, null);

    return .{
        .pool = pool,
    };
}

pub fn alloc(self: Self, device: Device, layout: vk.DescriptorSetLayout) !vk.DescriptorSet {
    var descriptors: [1]vk.DescriptorSet = undefined;

    try device.proxy.allocateDescriptorSets(&.{
        .descriptor_pool = self.pool,
        .descriptor_set_count = 1,
        .p_set_layouts = @ptrCast(&[_]vk.DescriptorSetLayout{layout}),
    }, @ptrCast(&descriptors));

    return descriptors[0];
}

pub fn reset(self: Self, device: Device) void {
    device.proxy.resetDescriptorPool(self.pool, .{});
}

pub fn deinit(self: *Self, device: Device) void {
    device.proxy.destroyDescriptorPool(self.pool, null);
    self.* = undefined;
}
