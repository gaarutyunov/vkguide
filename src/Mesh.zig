const std = @import("std");
const vk = @import("vulkan");
const Buffer = @import("Buffer.zig");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");

const Self = @This();

const Vec3 = [3]f32;
const Vec4 = [4]f32;

pub const Vertex = extern struct {
    position: Vec3,
    uvx: f32 = 0,
    normal: Vec3 = @splat(0),
    uvy: f32 = 0,
    color: Vec4,
};

pub const Options = struct {
    gpa: std.mem.Allocator,
    indices: []const u32,
    vertices: []const Vertex,
    device: Device,
    instance: Instance,
};

index_buffer: Buffer,
vertex_buffer: Buffer,
vertex_buffer_address: vk.DeviceAddress,

pub fn init(options: Options) !Self {
    const index_buffer_size = options.indices.len * @sizeOf(u32);
    const vertex_buffer_size = options.vertices.len * @sizeOf(Vertex);

    var vertex_buffer: Buffer = try .init(.{
        .size = vertex_buffer_size,
        .device = options.device,
        .instance = options.instance,
        .usage = .{
            .storage_buffer = true,
            .transfer_dst = true,
            .shader_device_address = true,
        },
        .memory = .{ .device_local = true },
    });
    errdefer vertex_buffer.deinit(options.device);

    var index_buffer: Buffer = try .init(.{
        .size = index_buffer_size,
        .device = options.device,
        .instance = options.instance,
        .usage = .{ .index_buffer = true, .transfer_dst = true },
        .memory = .{ .device_local = true },
    });
    errdefer index_buffer.deinit(options.device);

    var writer: Buffer.Writer = try .init(.{
        .dst_buffers_count = 2,
        .device = options.device,
        .gpa = options.gpa,
        .instance = options.instance,
        .size = vertex_buffer_size + index_buffer_size,
    });
    defer writer.deinit(options.gpa, options.device);

    try writer.write(options.vertices, vertex_buffer);
    try writer.write(options.indices, index_buffer);
    try writer.flush(options.device);

    const vertex_buffer_address = vertex_buffer.getDeviceAddress(options.device);

    return .{
        .vertex_buffer = vertex_buffer,
        .vertex_buffer_address = vertex_buffer_address,
        .index_buffer = index_buffer,
    };
}

pub fn deinit(self: *Self, device: Device) void {
    self.vertex_buffer.deinit(device);
    self.index_buffer.deinit(device);
    self.* = undefined;
}
