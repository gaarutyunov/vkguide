const std = @import("std");
const c = @import("c");
const vk = @import("vulkan");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");
const Memory = @import("Memory.zig");
const Buffer = @import("Buffer.zig");
const ImmediateSubmit = @import("ImmediateSubmit.zig");

const Image = @This();

pub const Options = struct {
    format: vk.Format,
    extent: vk.Extent3D,
    device: Device,
    instance: Instance,
    usage: vk.ImageUsageFlags,
    sampler: ?vk.Filter = null,
};

image: vk.Image,
sampler: ?vk.Sampler,
memory: Memory,
view: vk.ImageView,
extent: vk.Extent3D,
format: vk.Format,

pub fn init(options: Options) !Image {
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
    errdefer options.device.proxy.destroyImageView(view, null);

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
        .sampler = if (options.sampler) |filter|
            try options.device.proxy.createSampler(&vk.SamplerCreateInfo{
                .mag_filter = filter,
                .min_filter = filter,
                .address_mode_u = .repeat,
                .address_mode_v = .repeat,
                .address_mode_w = .repeat,
                .anisotropy_enable = .false,
                .mipmap_mode = .linear,
                .unnormalized_coordinates = .false,
                .mip_lod_bias = 0,
                .max_anisotropy = 1,
                .border_color = .float_opaque_black,
                .compare_enable = .false,
                .compare_op = .never,
                .max_lod = 0,
                .min_lod = 0,
            }, null)
        else
            null,
    };
}

pub fn size(self: Image) u32 {
    return self.extent.width * self.extent.height * self.extent.depth * 4;
}

pub fn deinit(self: *Image, device: Device) void {
    device.proxy.destroyImage(self.image, null);
    self.memory.deinit(device);
    device.proxy.destroyImageView(self.view, null);
    if (self.sampler) |sampler| device.proxy.destroySampler(sampler, null);
    self.* = undefined;
}

pub const WriteToOptions = struct {
    device: Device,
    descriptor: vk.DescriptorSet,
    descriptor_type: vk.DescriptorType,
    image_layout: vk.ImageLayout,
    binding: u32 = 0,
};

pub fn writeTo(self: Image, options: WriteToOptions) void {
    options.device.proxy.updateDescriptorSets(&.{
        .{
            .descriptor_count = 1,
            .descriptor_type = options.descriptor_type,
            .dst_set = options.descriptor,
            .dst_array_element = 0,
            .dst_binding = options.binding,
            .p_image_info = &.{
                .{
                    .image_layout = options.image_layout,
                    .image_view = self.view,
                    .sampler = self.sampler orelse .null,
                },
            },
        },
    }, null);
}

pub fn transition(
    self: Image,
    cmd: vk.CommandBufferProxy,
    old_layout: vk.ImageLayout,
    new_layout: vk.ImageLayout,
    queue_family: u32,
) void {
    transitionImage(self.image, cmd, old_layout, new_layout, queue_family);
}

pub fn transitionImage(
    image: vk.Image,
    cmd: vk.CommandBufferProxy,
    old_layout: vk.ImageLayout,
    new_layout: vk.ImageLayout,
    queue_family: u32,
) void {
    cmd.pipelineBarrier2(&.{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = &.{
            .{
                .image = image,
                .src_stage_mask = .{ .all_commands = true },
                .src_access_mask = .{ .memory_write = true },
                .dst_access_mask = .{ .memory_write = true, .memory_read = true },
                .dst_stage_mask = .{ .all_commands = true },
                .old_layout = old_layout,
                .new_layout = new_layout,
                .subresource_range = .{
                    .aspect_mask = .{
                        .color = new_layout != .depth_attachment_optimal,
                        .depth = new_layout == .depth_attachment_optimal,
                    },
                    .level_count = vk.REMAINING_MIP_LEVELS,
                    .base_mip_level = 0,
                    .base_array_layer = 0,
                    .layer_count = vk.REMAINING_ARRAY_LAYERS,
                },
                .dst_queue_family_index = queue_family,
                .src_queue_family_index = queue_family,
            },
        },
    });
}

pub fn copyToImage(
    self: Image,
    cmd: vk.CommandBufferProxy,
    dst_image: vk.Image,
    src_size: vk.Extent2D,
    dst_size: vk.Extent2D,
) void {
    cmd.blitImage2(&vk.BlitImageInfo2{
        .src_image = self.image,
        .dst_image = dst_image,
        .src_image_layout = .transfer_src_optimal,
        .dst_image_layout = .transfer_dst_optimal,
        .filter = .linear,
        .region_count = 1,
        .p_regions = &.{
            .{
                .src_subresource = .{
                    .aspect_mask = .{ .color = true },
                    .layer_count = 1,
                    .base_array_layer = 0,
                    .mip_level = 0,
                },
                .dst_subresource = .{
                    .aspect_mask = .{ .color = true },
                    .layer_count = 1,
                    .base_array_layer = 0,
                    .mip_level = 0,
                },
                .src_offsets = .{
                    .{ .x = 0, .y = 0, .z = 0 },
                    .{ .x = @intCast(src_size.width), .y = @intCast(src_size.height), .z = 1 },
                },
                .dst_offsets = .{
                    .{ .x = 0, .y = 0, .z = 0 },
                    .{ .x = @intCast(dst_size.width), .y = @intCast(dst_size.height), .z = 1 },
                },
            },
        },
    });
}

pub const Writer = struct {
    const Options = struct {
        gpa: std.mem.Allocator,
        device: Device,
        instance: Instance,
        size: usize,
        dst_count: usize,
    };

    const Copy = struct {
        dst: Image,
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
            .copies = try .initCapacity(options.gpa, options.dst_count),
        };
    }

    pub fn write(self: *Writer, value: anytype, dst: Image) !void {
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
            .dst = dst,
            .src_offset = self.offset,
            .size = bytes.len,
        });
        self.offset += bytes.len;
    }

    pub fn flush(self: Writer, device: Device) !void {
        const Context = struct {
            buffer: vk.Buffer,
            copies: []Copy,
            device: Device,

            pub fn callback(this: @This(), cmd: vk.CommandBufferProxy) void {
                for (this.copies) |copy| {
                    copy.dst.transition(
                        cmd,
                        .undefined,
                        .transfer_dst_optimal,
                        this.device.graphics_queue.family,
                    );
                    cmd.copyBufferToImage(this.buffer, copy.dst.image, .transfer_dst_optimal, &.{
                        vk.BufferImageCopy{
                            .buffer_image_height = 0,
                            .buffer_offset = copy.src_offset,
                            .image_extent = copy.dst.extent,
                            .buffer_row_length = 0,
                            .image_offset = std.mem.zeroes(vk.Offset3D),
                            .image_subresource = .{
                                .aspect_mask = .{ .color = true },
                                .base_array_layer = 0,
                                .mip_level = 0,
                                .layer_count = 1,
                            },
                        },
                    });
                    copy.dst.transition(
                        cmd,
                        .transfer_dst_optimal,
                        .shader_read_only_optimal,
                        this.device.graphics_queue.family,
                    );
                }
            }
        };
        const ctx: Context = .{
            .buffer = self.staging_buffer.handle,
            .copies = self.copies.items,
            .device = device,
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
