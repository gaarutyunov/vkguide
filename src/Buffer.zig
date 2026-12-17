const std = @import("std");
const vk = @import("vulkan");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");
const Memory = @import("Memory.zig");
const ImmediateSubmit = @import("ImmediateSubmit.zig");

const Buffer = @This();

pub const Options = struct {
    device: Device,
    instance: Instance,
    size: usize,
    usage: vk.BufferUsageFlags,
    memory: vk.MemoryPropertyFlags,
};

handle: vk.Buffer,
memory: Memory,

pub fn init(options: Options) !Buffer {
    const sharing_mode: vk.SharingMode =
        if (options.device.graphics_queue.family == options.device.present_queue.family)
            .exclusive
        else
            .concurrent;

    const buffer = try options.device.proxy.createBuffer(&.{
        .size = options.size,
        .sharing_mode = sharing_mode,
        .usage = options.usage,
    }, null);
    errdefer options.device.proxy.destroyBuffer(buffer, null);

    const memory: Memory = try .init(.{
        .instance = options.instance,
        .device = options.device,
        .target = .{
            .buffer = buffer,
        },
        .flags = options.memory,
        .allocate_flags = if (options.usage.shader_device_address)
            .{ .device_address = true }
        else
            null,
    });

    return .{
        .handle = buffer,
        .memory = memory,
    };
}

pub const WriteToOptions = struct {
    device: Device,
    descriptor: vk.DescriptorSet,
    descriptor_type: vk.DescriptorType,
    size: u32,
    offset: u32 = 0,
    binding: u32 = 0,
};

pub fn writeTo(self: Buffer, options: WriteToOptions) void {
    options.device.proxy.updateDescriptorSets(&.{
        .{
            .descriptor_count = 1,
            .descriptor_type = options.descriptor_type,
            .dst_set = options.descriptor,
            .dst_array_element = 0,
            .dst_binding = options.binding,
            .p_buffer_info = &.{
                .{
                    .offset = options.offset,
                    .buffer = self.handle,
                    .range = options.size,
                },
            },
        },
    }, null);
}

pub fn deinit(self: *Buffer, device: Device) void {
    device.proxy.destroyBuffer(self.handle, null);
    self.memory.deinit(device);
    self.* = undefined;
}

pub fn getDeviceAddress(self: Buffer, device: Device) vk.DeviceAddress {
    return device.proxy.getBufferDeviceAddress(&.{ .buffer = self.handle });
}

pub const Writer = struct {
    const Options = struct {
        gpa: std.mem.Allocator,
        device: Device,
        instance: Instance,
        size: usize,
        dst_buffers_count: usize,
    };

    const Copy = struct {
        dst_buffer: vk.Buffer,
        src_offset: usize,
        size: usize,
    };

    buffer: []volatile u8,
    offset: usize = 0,
    staging_buffer: Buffer,
    copies: std.ArrayList(Copy),

    pub fn init(options: Writer.Options) !Writer {
        var staging_buffer: Buffer = try .init(.{
            .device = options.device,
            .instance = options.instance,
            .size = options.size,
            .usage = .{ .transfer_src = true },
            .memory = .{ .host_visible = true, .host_coherent = true },
        });
        errdefer staging_buffer.deinit(options.device);

        const ptr: [*]volatile u8 = @ptrCast(@alignCast(try staging_buffer.memory.map(options.device)));

        const buffer = ptr[0..staging_buffer.memory.size];

        return .{
            .buffer = buffer,
            .staging_buffer = staging_buffer,
            .copies = try .initCapacity(options.gpa, options.dst_buffers_count),
        };
    }

    pub fn write(self: *Writer, value: anytype, dst: Buffer) !void {
        const bytes = switch (@typeInfo(@TypeOf(value))) {
            .array => std.mem.sliceAsBytes(value),
            .pointer => |p| switch (p.size) {
                .one => std.mem.asBytes(value),
                else => std.mem.sliceAsBytes(value),
            },
            else => std.mem.asBytes(value),
        };
        if (self.offset + bytes.len > self.buffer.len) return error.StagingBufferFull;

        @memcpy(self.buffer[self.offset..][0..bytes.len], bytes);
        self.copies.appendAssumeCapacity(.{
            .dst_buffer = dst.handle,
            .src_offset = self.offset,
            .size = bytes.len,
        });
        self.offset += bytes.len;
    }

    pub fn flush(self: Writer, device: Device) !void {
        const Context = struct {
            buffer: vk.Buffer,
            copies: []Copy,

            pub fn callback(c: @This(), cmd: vk.CommandBufferProxy) void {
                for (c.copies) |copy| {
                    cmd.copyBuffer(c.buffer, copy.dst_buffer, &.{
                        .{
                            .size = copy.size,
                            .src_offset = copy.src_offset,
                            .dst_offset = 0,
                        },
                    });
                }
            }
        };
        const ctx: Context = .{
            .buffer = self.staging_buffer.handle,
            .copies = self.copies.items,
        };
        var imm_submit: ImmediateSubmit = try .init(.{
            .device = device,
        });
        defer imm_submit.deinit(device);

        try imm_submit.submit(device, Context, Context.callback, ctx);
    }

    pub fn deinit(self: *Writer, gpa: std.mem.Allocator, device: Device) void {
        self.staging_buffer.deinit(device);
        self.copies.deinit(gpa);
        self.* = undefined;
    }
};
