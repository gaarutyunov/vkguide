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
const Buffer = @import("Buffer.zig");
const Mesh = @import("Mesh.zig");
const math = @import("math.zig");

const gradient_color align(@alignOf(u32)) = @embedFile("gradient_color").*;
const sky align(@alignOf(u32)) = @embedFile("sky").*;
const gradient_grid align(@alignOf(u32)) = @embedFile("gradient_grid").*;
const colored_triangle_vert align(@alignOf(u32)) = @embedFile("colored_triangle_vert").*;
const colored_triangle_frag align(@alignOf(u32)) = @embedFile("colored_triangle_frag").*;
const colored_triangle_mesh align(@alignOf(u32)) = @embedFile("colored_triangle_mesh").*;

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
    resolution: ?vk.Extent2D = null,
};

const Vec4 = [4]f32;
const Mat4 = [4]Vec4;

pub const PushConstants = extern struct {
    data1: Vec4 = @splat(0),
    data2: Vec4 = @splat(0),
    data3: Vec4 = @splat(0),
    data4: Vec4 = @splat(0),
};

pub const MeshPushConstants = extern struct {
    world_matrix: Mat4,
    vertex_buffer: usize,
};

const Effect = struct {
    name: []const u8,
    pipeline: Pipeline,
    data: PushConstants = .{},
};

instance: Instance,
device: Device,
swapchain: Swapchain,
frames: []Frame,
current_frame: u32 = 0,
image: Image,
depth_image: Image,
descriptor_allocator: DescriptorAllocator,
image_descriptor: vk.DescriptorSet,
image_descriptor_layout: vk.DescriptorSetLayout,
extent: vk.Extent2D = .{ .width = 0, .height = 0 },
effects: []Effect,
selected_effect: i32 = 0,
render_scale: f32 = 1,
ui: Ui,
meshes: []Mesh.Asset,
mesh_pipeline: Pipeline,

pub fn init(options: Options) !Self {
    const gpa = options.gpa;

    var instance: Instance = try .init(.{
        .name = options.name,
        .gpa = gpa,
        .required_layer_names = options.required_layer_names,
        .required_extension_names = options.required_instance_extensions,
        .base = options.base,
        .window = options.window,
    });
    errdefer instance.deinit(gpa);

    var device: Device = try .init(.{
        .instance = instance,
        .gpa = gpa,
        .required_device_extensions = options.required_device_extensions,
    });
    errdefer device.deinit(gpa);

    var swapchain: Swapchain = try .init(.{
        .gpa = gpa,
        .instance = instance,
        .device = device,
        .actual_extent = options.actual_extent,
    });
    errdefer swapchain.deinit(gpa, device);

    const resolution = options.resolution orelse options.actual_extent;

    var image: Image = try .init(.{
        .extent = .{
            .width = resolution.width,
            .height = resolution.height,
            .depth = 1,
        },
        .format = .r16g16b16a16_sfloat,
        .device = device,
        .instance = instance,
        .usage = .{
            .transfer_src = true,
            .transfer_dst = true,
            .storage = true,
            .color_attachment = true,
        },
    });
    errdefer image.deinit(device);

    var depth_image: Image = try .init(.{
        .extent = .{
            .width = resolution.width,
            .height = resolution.height,
            .depth = 1,
        },
        .format = .d32_sfloat,
        .device = device,
        .instance = instance,
        .usage = .{
            .depth_stencil_attachment = true,
        },
    });
    errdefer depth_image.deinit(device);

    const total_frames = swapchain.images.len;
    var frames = try gpa.alloc(Frame, total_frames);
    errdefer gpa.free(frames);

    for (0..total_frames) |i| {
        frames[i] = try .init(.{
            .device = device,
        });
    }

    errdefer {
        for (frames) |*frame| {
            frame.deinit(device);
        }
    }

    var descriptor_allocator: DescriptorAllocator = try .init(.{
        .device = device,
        .gpa = gpa,
        .max_sets = 10,
        .ratios = &.{
            .{
                .descriptor_type = .storage_image,
                .ratio = 1.0,
            },
        },
    });
    errdefer descriptor_allocator.deinit(device);

    const image_descriptor_layout = try device.proxy.createDescriptorSetLayout(&.{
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
    errdefer device.proxy.destroyDescriptorSetLayout(image_descriptor_layout, null);

    const image_descriptor = try descriptor_allocator.alloc(
        device,
        image_descriptor_layout,
    );
    image.writeTo(device, image_descriptor);

    const effects = try gpa.alloc(Effect, 3);
    errdefer gpa.free(effects);
    @memcpy(effects, &[_]Effect{
        .{
            .name = "gradient_grid",
            .pipeline = try .init(.{
                .device = device,
                .properties = .{
                    .compute = .{ .shader = @ptrCast(&gradient_grid) },
                },
                .layouts = &.{image_descriptor_layout},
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
                .device = device,
                .properties = .{
                    .compute = .{ .shader = @ptrCast(&gradient_color) },
                },
                .layouts = &.{image_descriptor_layout},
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
                .device = device,
                .properties = .{
                    .compute = .{ .shader = @ptrCast(&sky) },
                },
                .layouts = &.{image_descriptor_layout},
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
    errdefer {
        for (effects) |*effect| {
            effect.pipeline.deinit(device);
        }
    }

    var ui: Ui = try .init(.{
        .gpa = gpa,
        .device = device,
        .window = options.window,
        .instance = instance,
        .format = swapchain.format,
    });
    errdefer ui.deinit(device);

    const meshes = try Mesh.loadGltf(@embedFile("assets/basicmesh.glb"), .{
        .gpa = gpa,
        .instance = instance,
        .device = device,
    });
    errdefer {
        for (meshes) |*asset| {
            asset.deinit(gpa, device);
        }
    }

    var mesh_pipeline: Pipeline = try .init(.{
        .device = device,
        .properties = .{
            .graphics = .{
                .fragment_shader = @ptrCast(&colored_triangle_frag),
                .vertex_shader = @ptrCast(&colored_triangle_mesh),
                .color_attachment_format = image.format,
                .depth_attachment_format = depth_image.format,
                .depth_testing_enabled = true,
                .blend_kind = .additive,
            },
        },
        .layouts = &.{},
        .push_constants = &.{
            .{
                .size = @sizeOf(MeshPushConstants),
                .offset = 0,
                .stage_flags = .{ .vertex = true },
            },
        },
    });
    errdefer mesh_pipeline.deinit(device);

    return .{
        .device = device,
        .frames = frames,
        .effects = effects,
        .image_descriptor_layout = image_descriptor_layout,
        .descriptor_allocator = descriptor_allocator,
        .swapchain = swapchain,
        .instance = instance,
        .image = image,
        .depth_image = depth_image,
        .image_descriptor = image_descriptor,
        .ui = ui,
        .mesh_pipeline = mesh_pipeline,
        .meshes = meshes,
    };
}

pub fn deinit(self: *Self, gpa: std.mem.Allocator) !void {
    try self.device.proxy.deviceWaitIdle();

    for (self.frames) |*frame| {
        frame.deinit(self.device);
    }

    gpa.free(self.frames);

    self.swapchain.deinit(gpa, self.device);
    self.descriptor_allocator.deinit(self.device);
    self.device.proxy.destroyDescriptorSetLayout(self.image_descriptor_layout, null);
    self.ui.deinit(self.device);
    self.image.deinit(self.device);
    self.depth_image.deinit(self.device);
    for (self.effects) |*effect| {
        effect.pipeline.deinit(self.device);
    }
    gpa.free(self.effects);
    self.mesh_pipeline.deinit(self.device);
    for (self.meshes) |*asset| {
        asset.deinit(gpa, self.device);
    }
    gpa.free(self.meshes);
    self.device.deinit(gpa);
    self.instance.deinit(gpa);
    self.* = undefined;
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
        .sliderFloat(
            "Render Scale",
            &self.render_scale,
            0.3,
            1,
        ),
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
    const needs_resize = res.result == .suboptimal_khr;

    self.extent.width = @trunc(
        @as(f32, @floatFromInt(@min(self.image.extent.width, self.swapchain.extent.width))) *
            self.render_scale,
    );
    self.extent.height = @trunc(
        @as(f32, @floatFromInt(@min(self.image.extent.height, self.swapchain.extent.height))) *
            self.render_scale,
    );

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
        frame.transitionImage(
            self.depth_image.image,
            .undefined,
            .depth_attachment_optimal,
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
    if (needs_resize) {
        return error.SuboptimalKHR;
    }
}

pub fn resize(self: *Self, gpa: std.mem.Allocator, extent: vk.Extent2D) !void {
    try self.device.proxy.deviceWaitIdle();

    self.swapchain.deinit(gpa, self.device);

    self.swapchain = try .init(.{
        .gpa = gpa,
        .instance = self.instance,
        .device = self.device,
        .actual_extent = extent,
    });
}

fn drawBackground(self: *Self, frame: Frame, selected_effect: *const Effect) void {
    frame.proxy.bindPipeline(.compute, selected_effect.pipeline.handle);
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
        .p_depth_attachment = &vk.RenderingAttachmentInfo{
            .image_layout = .depth_attachment_optimal,
            .image_view = self.depth_image.view,
            .load_op = .clear,
            .clear_value = .{
                .depth_stencil = .{
                    .depth = 0,
                    .stencil = 0,
                },
            },
            .resolve_image_layout = .depth_attachment_optimal,
            .resolve_mode = .{},
            .store_op = .store,
        },
    });
    defer frame.proxy.endRendering();

    frame.proxy.bindPipeline(.graphics, self.mesh_pipeline.handle);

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

    const model = math.identity();
    const view = math.lookAtRh(
        .{ 0, 0, 5, 1 },
        .{ 0, 0, 0, 1 },
        .{ 0, 1, 0, 0 },
    );
    var projection = math.perspectiveFovRh(
        std.math.degreesToRadians(70),
        @as(f32, @floatFromInt(self.extent.width)) /
            @as(f32, @floatFromInt(self.extent.height)),
        10000,
        0.1,
    );
    projection[1][1] *= -1;
    const world_matrix = math.mul(math.mul(model, view), projection);

    frame.proxy.pushConstants(
        self.mesh_pipeline.layout,
        .{ .vertex = true },
        0,
        @sizeOf(MeshPushConstants),
        &MeshPushConstants{
            .world_matrix = .{
                world_matrix[0],
                world_matrix[1],
                world_matrix[2],
                world_matrix[3],
            },
            .vertex_buffer = self.meshes[2].mesh.vertex_buffer_address,
        },
    );
    frame.proxy.bindIndexBuffer(self.meshes[2].mesh.index_buffer.handle, 0, .uint32);

    frame.proxy.drawIndexed(
        self.meshes[2].surfaces[0].count,
        1,
        self.meshes[2].surfaces[0].start_index,
        0,
        0,
    );
}
