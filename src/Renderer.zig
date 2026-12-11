const std = @import("std");
const c = @import("c");
const vk = @import("vulkan");
const Instance = @import("Instance.zig");
const Device = @import("Device.zig");
const Swapchain = @import("Swapchain.zig");
const Frame = @import("Frame.zig");
const Image = @import("Image.zig");
const DescriptorAllocator = @import("DescriptorAllocator.zig");
const Pipeline = @import("Pipeline.zig");
const Ui = @import("Ui.zig");

const gradient_color align(@alignOf(u32)) = @embedFile("gradient_color").*;
const sky align(@alignOf(u32)) = @embedFile("sky").*;
const gradient_grid align(@alignOf(u32)) = @embedFile("gradient_grid").*;
const colored_triangle_vert align(@alignOf(u32)) = @embedFile("colored_triangle_vert").*;
const colored_triangle_frag align(@alignOf(u32)) = @embedFile("colored_triangle_frag").*;

const Self = @This();

pub const Options = struct {
    gpa: std.mem.Allocator,
    name: [*c]const u8,
    window: *c.struct_GLFWwindow,
    actual_extent: vk.Extent2D,
    required_layer_names: [][*c]const u8,
    required_device_extensions: [][*c]const u8,
    required_instance_extensions: [][*c]const u8,
    base: *const vk.BaseWrapper,
};

const Vec4 = [4]f32;

pub const PushConstants = extern struct {
    data1: Vec4 = @splat(0),
    data2: Vec4 = @splat(0),
    data3: Vec4 = @splat(0),
    data4: Vec4 = @splat(0),
};

const Effect = struct {
    name: []const u8,
    pipeline: Pipeline,
    data: PushConstants = .{},
};

instance: Instance = undefined,
device: Device = undefined,
swapchain: Swapchain = undefined,
frames: []Frame = undefined,
current_frame: u32 = 0,
image: Image = undefined,
descriptor_allocator: DescriptorAllocator = undefined,
image_descriptor: vk.DescriptorSet = undefined,
image_descriptor_layout: vk.DescriptorSetLayout = undefined,
extent: vk.Extent2D = .{ .width = 0, .height = 0 },
effects: []Effect = undefined,
triangle_pipeline: Pipeline = undefined,
selected_effect: i32 = 0,
ui: Ui = undefined,

pub fn init(options: Options) !Self {
    const gpa = options.gpa;
    var self: Self = .{};

    self.instance = try .init(.{
        .name = options.name,
        .gpa = gpa,
        .required_layer_names = options.required_layer_names,
        .required_extension_names = options.required_instance_extensions,
        .base = options.base,
        .window = options.window,
    });

    self.device = try .init(.{
        .instance = self.instance,
        .gpa = gpa,
        .required_device_extensions = options.required_device_extensions,
    });

    self.swapchain = try .init(.{
        .gpa = gpa,
        .instance = self.instance,
        .device = self.device,
        .actual_extent = options.actual_extent,
    });

    self.image = try .init(.{
        .extent = .{
            .width = options.actual_extent.width,
            .height = options.actual_extent.height,
            .depth = 1,
        },
        .format = .r16g16b16a16_sfloat,
        .device = self.device,
        .instance = self.instance,
    });

    const total_frames = self.swapchain.images.len;
    self.frames = try gpa.alloc(Frame, total_frames);

    for (0..total_frames) |i| {
        self.frames[i] = try .init(.{
            .device = self.device,
        });
    }

    self.descriptor_allocator = try .init(.{
        .device = self.device,
        .gpa = gpa,
        .max_sets = 10,
        .ratios = &.{
            .{
                .descriptor_type = .storage_image,
                .ratio = 1.0,
            },
        },
    });

    self.image_descriptor_layout = try self.device.proxy.createDescriptorSetLayout(&.{
        .binding_count = 1,
        .p_bindings = &.{
            .{
                .descriptor_type = .storage_image,
                .descriptor_count = 1,
                .binding = 0,
                .stage_flags = .{
                    .compute = true,
                },
            },
        },
    }, null);

    self.image_descriptor = try self.descriptor_allocator.alloc(
        self.device,
        self.image_descriptor_layout,
    );
    self.image.writeTo(self.device, self.image_descriptor);

    self.effects = try gpa.alloc(Effect, 3);
    @memcpy(self.effects, &[_]Effect{
        .{
            .name = "gradient_grid",
            .pipeline = try .init(.{
                .device = self.device,
                .properties = .{
                    .compute = .{ .shader = @ptrCast(&gradient_grid) },
                },
                .layouts = &.{self.image_descriptor_layout},
                .push_constants = &.{
                    .{
                        .stage_flags = .{ .compute = true },
                        .offset = 0,
                        .size = @sizeOf(PushConstants),
                    },
                },
            }),
            .data = .{},
        },
        .{
            .name = "gradient",
            .pipeline = try .init(.{
                .device = self.device,
                .properties = .{
                    .compute = .{ .shader = @ptrCast(&gradient_color) },
                },
                .layouts = &.{self.image_descriptor_layout},
                .push_constants = &.{
                    .{
                        .stage_flags = .{ .compute = true },
                        .offset = 0,
                        .size = @sizeOf(PushConstants),
                    },
                },
            }),
            .data = .{
                .data1 = .{ 1, 0, 0, 1 },
                .data2 = .{ 0, 0, 1, 1 },
            },
        },
        .{
            .name = "sky",
            .pipeline = try .init(.{
                .device = self.device,
                .properties = .{
                    .compute = .{ .shader = @ptrCast(&sky) },
                },
                .layouts = &.{self.image_descriptor_layout},
                .push_constants = &.{
                    .{
                        .stage_flags = .{ .compute = true },
                        .offset = 0,
                        .size = @sizeOf(PushConstants),
                    },
                },
            }),
            .data = .{
                .data1 = .{ 0.1, 0.2, 0.4, 0.97 },
            },
        },
    });

    self.triangle_pipeline = try .init(.{
        .device = self.device,
        .layouts = &.{},
        .properties = .{
            .graphics = .{
                .fragment_shader = @ptrCast(&colored_triangle_frag),
                .vertex_shader = @ptrCast(&colored_triangle_vert),
                .color_attachment_format = self.image.format,
            },
        },
    });

    self.ui = try .init(.{
        .gpa = gpa,
        .device = self.device,
        .window = options.window,
        .instance = self.instance,
        .format = self.swapchain.format,
    });

    return self;
}

pub fn deinit(self: Self, gpa: std.mem.Allocator) !void {
    try self.device.proxy.deviceWaitIdle();

    for (self.frames) |frame| {
        frame.deinit(self.device);
    }

    gpa.free(self.frames);

    self.swapchain.deinit(gpa, self.device);
    self.descriptor_allocator.deinit(self.device);
    self.device.proxy.destroyDescriptorSetLayout(self.image_descriptor_layout, null);
    self.ui.deinit(self.device);
    self.image.deinit(self.device);
    for (self.effects) |effect| {
        effect.pipeline.deinit(self.device);
    }
    gpa.free(self.effects);
    self.triangle_pipeline.deinit(self.device);
    self.device.deinit(gpa);
    self.instance.deinit(gpa);
}

pub fn draw(self: *Self, gpa: std.mem.Allocator) !void {
    var selected_effect = &self.effects[@intCast(self.selected_effect)];
    const text = try std.mem.concat(gpa, u8, &.{
        "Selected effect: ",
        selected_effect.name,
    });
    defer gpa.free(text);
    Ui.render(&.{
        .text(text),
        .sliderInt(
            "Effect index",
            &self.selected_effect,
            0,
            @intCast(self.effects.len - 1),
        ),
        .inputFloat4("data1", &selected_effect.data.data1),
        .inputFloat4("data2", &selected_effect.data.data2),
        .inputFloat4("data3", &selected_effect.data.data3),
        .inputFloat4("data4", &selected_effect.data.data4),
    });

    const frame = self.frames[self.current_frame % self.frames.len];
    try frame.wait(self.device);

    const res = try self.device.proxy.acquireNextImageKHR(
        self.swapchain.swapchain,
        1_000_000_000,
        frame.swapchain_semaphor,
        .null,
    );

    self.extent.width = self.image.extent.width;
    self.extent.height = self.image.extent.height;

    const image_index = res.image_index;

    {
        try frame.begin();

        frame.transitionImage(
            self.image.image,
            .undefined,
            .general,
            self.device.graphics_queue.family,
        );

        self.drawBackground(frame, selected_effect);

        frame.transitionImage(
            self.image.image,
            .general,
            .color_attachment_optimal,
            self.device.graphics_queue.family,
        );

        self.drawGeometry(frame);

        frame.transitionImage(
            self.image.image,
            .color_attachment_optimal,
            .transfer_src_optimal,
            self.device.graphics_queue.family,
        );
        frame.transitionImage(
            self.swapchain.images[image_index],
            .undefined,
            .transfer_dst_optimal,
            self.device.graphics_queue.family,
        );
        frame.copyImageToImage(
            self.image.image,
            self.swapchain.images[image_index],
            self.extent,
            self.swapchain.extent,
        );
        frame.transitionImage(
            self.swapchain.images[image_index],
            .transfer_dst_optimal,
            .color_attachment_optimal,
            self.device.graphics_queue.family,
        );
        Ui.draw(frame, self.swapchain.views[image_index], self.swapchain.extent);
        frame.transitionImage(
            self.swapchain.images[image_index],
            .color_attachment_optimal,
            .present_src_khr,
            self.device.graphics_queue.family,
        );

        try frame.end();
    }

    try self.device.graphics_queue.submit(.{
        .wait_semaphore = frame.swapchain_semaphor,
        .signal_semaphore = frame.render_semaphor,
        .cmd = frame.buffer,
        .fence = frame.render_fence,
    });

    try self.device.graphics_queue.present(.{
        .image_index = image_index,
        .wait_semaphore = frame.render_semaphor,
        .swapchain = self.swapchain.swapchain,
    });

    self.current_frame += 1;
}

fn drawBackground(self: *Self, frame: Frame, selected_effect: *const Effect) void {
    frame.proxy.bindPipeline(.compute, selected_effect.pipeline.pipeline);
    frame.proxy.bindDescriptorSets(
        .compute,
        selected_effect.pipeline.layout,
        0,
        &.{self.image_descriptor},
        null,
    );
    frame.proxy.pushConstants(
        selected_effect.pipeline.layout,
        .{ .compute = true },
        0,
        @sizeOf(PushConstants),
        &selected_effect.data,
    );
    frame.proxy.dispatch(
        @ceil(@as(f32, @floatFromInt(self.extent.width)) / 16.0),
        @ceil(@as(f32, @floatFromInt(self.extent.height)) / 16.0),
        1,
    );
}

fn drawGeometry(self: *Self, frame: Frame) void {
    frame.proxy.beginRendering(&.{
        .view_mask = 0,
        .color_attachment_count = 1,
        .layer_count = 1,
        .render_area = .{
            .extent = self.extent,
            .offset = .{
                .x = 0,
                .y = 0,
            },
        },
        .p_color_attachments = &.{
            .{
                .image_layout = .color_attachment_optimal,
                .image_view = self.image.view,
                .load_op = .load,
                .clear_value = .{ .color = .{ .float_32 = @splat(0) } },
                .resolve_image_layout = .color_attachment_optimal,
                .resolve_mode = .{},
                .store_op = .store,
            },
        },
    });
    defer frame.proxy.endRendering();

    frame.proxy.bindPipeline(.graphics, self.triangle_pipeline.pipeline);

    frame.proxy.setViewport(0, &.{
        .{
            .x = 0,
            .y = 0,
            .width = @floatFromInt(self.extent.width),
            .height = @floatFromInt(self.extent.height),
            .min_depth = 0,
            .max_depth = 1,
        },
    });

    frame.proxy.setScissor(0, &.{
        .{
            .extent = self.extent,
            .offset = .{ .x = 0, .y = 0 },
        },
    });

    frame.proxy.draw(3, 1, 0, 0);
}
