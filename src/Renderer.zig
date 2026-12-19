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
const math = @import("math");

const gradient_color align(@alignOf(u32)) = @embedFile("gradient_color").*;
const sky align(@alignOf(u32)) = @embedFile("sky").*;
const gradient_grid align(@alignOf(u32)) = @embedFile("gradient_grid").*;
const mesh_vert align(@alignOf(u32)) = @embedFile("mesh_vert").*;
const mesh_frag align(@alignOf(u32)) = @embedFile("mesh_frag").*;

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
pub const Mat4 = [16]f32;

pub const SceneData = extern struct {
    world_matrix: Mat4,
    ambient_color: Vec4,
    sunlight_color: Vec4,
    sunlight_direction: Vec4,
    vertex_buffer: u64,
    data_buffer: u64,
    effect_index: u32,
    material_index: u32,
    material_offset: u32,
    texture_index: u32,
};

pub const Data = extern struct {
    data1: Vec4 = @splat(0),
    data2: Vec4 = @splat(0),
    data3: Vec4 = @splat(0),
    data4: Vec4 = @splat(0),
};

instance: Instance,
device: Device,
swapchain: Swapchain,
frames: []Frame,
current_frame: u32 = 0,
image: Image,
depth_image: Image,
descriptor_allocator: DescriptorAllocator,
effect_layout: vk.DescriptorSetLayout,
mesh_layout: vk.DescriptorSetLayout,
extent: vk.Extent2D = .{ .width = 0, .height = 0 },
render_scale: f32 = 1,
ui: Ui,
meshes: []Mesh.Asset,
selected_mesh: i32 = 2,
pipelines: []Pipeline,
data: []const Data,
data_buffer: Buffer,
effects_count: u32 = 3,
selected_effect: i32 = 0,
materials_count: u32 = 2,
selected_material: i32 = 0,
textures: []Image,
selected_texture: i32 = 3,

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

    var white_texture: Image = try .init(Image.Options{
        .sampler = .linear,
        .device = device,
        .extent = .{ .width = 1, .height = 1, .depth = 1 },
        .format = .r8g8b8a8_unorm,
        .instance = instance,
        .usage = .{
            .sampled = true,
            .transfer_dst = true,
        },
    });
    errdefer white_texture.deinit(device);

    const white_color = math.packUnorm4x8([4]f32{ 1, 1, 1, 1 });

    var grey_texture: Image = try .init(Image.Options{
        .sampler = .linear,
        .device = device,
        .extent = .{ .width = 1, .height = 1, .depth = 1 },
        .format = .r8g8b8a8_unorm,
        .instance = instance,
        .usage = .{
            .sampled = true,
            .transfer_dst = true,
        },
    });
    errdefer grey_texture.deinit(device);

    const grey_color = math.packUnorm4x8([4]f32{ 0.66, 0.66, 0.66, 1 });

    var black_texture: Image = try .init(Image.Options{
        .sampler = .linear,
        .device = device,
        .extent = .{ .width = 1, .height = 1, .depth = 1 },
        .format = .r8g8b8a8_unorm,
        .instance = instance,
        .usage = .{
            .sampled = true,
            .transfer_dst = true,
        },
    });
    errdefer black_texture.deinit(device);

    const black_color = math.packUnorm4x8([4]f32{ 0.2, 0.2, 0.2, 1 });

    var checker_texture: Image = try .init(Image.Options{
        .sampler = .nearest,
        .device = device,
        .extent = .{ .width = 16, .height = 16, .depth = 1 },
        .format = .r8g8b8a8_unorm,
        .instance = instance,
        .usage = .{
            .sampled = true,
            .transfer_dst = true,
        },
    });
    errdefer checker_texture.deinit(device);

    var writer: Image.Writer = try .init(.{
        .gpa = gpa,
        .instance = instance,
        .device = device,
        .dst_count = 4,
        .size = white_texture.size() + grey_texture.size() + black_texture.size() + checker_texture.size(),
    });
    errdefer writer.deinit(gpa, device);

    const magenta_color = math.packUnorm4x8([4]f32{ 1, 0, 1, 1 });
    var checker_pixels: [16 * 16]u32 = undefined;
    for (0..16) |x| {
        for (0..16) |y| {
            checker_pixels[y * 16 + x] = if ((x % 2) ^ (y % 2) != 0)
                magenta_color
            else
                black_color;
        }
    }

    try writer.write(&white_color, white_texture);
    try writer.write(&grey_color, grey_texture);
    try writer.write(&black_color, black_texture);
    try writer.write(&checker_pixels, checker_texture);
    try writer.flush(device);
    writer.deinit(gpa, device);

    const textures = try gpa.dupe(Image, &.{
        white_texture,
        grey_texture,
        black_texture,
        checker_texture,
    });
    errdefer gpa.free(textures);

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

    var descriptor_allocator: DescriptorAllocator = try .init(.{
        .device = device,
        .max_sets = 1000,
        .pool_sizes = &.{
            .{
                .type = .storage_image,
                .descriptor_count = 1000,
            },
            .{
                .type = .combined_image_sampler,
                .descriptor_count = 1000,
            },
            .{
                .type = .storage_buffer,
                .descriptor_count = 1000,
            },
        },
        .flags = .{ .update_after_bind = true },
    });
    errdefer descriptor_allocator.deinit(device);

    var frames = try gpa.alloc(Frame, total_frames);
    errdefer gpa.free(frames);

    const mesh_layout: vk.DescriptorSetLayout =
        try device.proxy.createDescriptorSetLayout(&.{
            .binding_count = 2,
            .p_bindings = &.{
                .{
                    .descriptor_type = .storage_buffer,
                    .descriptor_count = 1,
                    .binding = 0,
                    .stage_flags = .{ .vertex = true, .fragment = true },
                },
                .{
                    .descriptor_type = .combined_image_sampler,
                    .descriptor_count = @intCast(textures.len),
                    .binding = 1,
                    .stage_flags = .{ .fragment = true },
                },
            },
            .p_next = @ptrCast(&vk.DescriptorSetLayoutBindingFlagsCreateInfoEXT{
                .binding_count = 2,
                .p_binding_flags = &.{
                    .{},
                    .{ .variable_descriptor_count = true },
                },
            }),
            .flags = .{ .update_after_bind_pool = true },
        }, null);
    errdefer device.proxy.destroyDescriptorSetLayout(mesh_layout, null);

    const effect_layout = try device.proxy.createDescriptorSetLayout(&.{
        .binding_count = 2,
        .p_bindings = &.{
            .{
                .descriptor_type = .storage_buffer,
                .descriptor_count = 1,
                .binding = 0,
                .stage_flags = .{ .compute = true },
            },
            .{
                .descriptor_type = .storage_image,
                .descriptor_count = 1,
                .binding = 1,
                .stage_flags = .{ .compute = true },
            },
        },
    }, null);
    errdefer device.proxy.destroyDescriptorSetLayout(effect_layout, null);

    for (0..total_frames) |i| {
        const mesh_descriptor = try descriptor_allocator.alloc(.{
            .variable_count = &[_]u32{@intCast(textures.len)},
            .layout = mesh_layout,
            .device = device,
        });

        const effect_descriptor = try descriptor_allocator.alloc(.{
            .device = device,
            .layout = effect_layout,
        });

        frames[i] = try .init(.{
            .instance = instance,
            .device = device,
            .buffer_size = @sizeOf(SceneData),
            .mesh_descriptor = mesh_descriptor,
            .effect_descriptor = effect_descriptor,
        });

        const image_info = blk: {
            const images = try gpa.alloc(vk.DescriptorImageInfo, textures.len);

            for (textures, 0..) |texture, j| {
                images[j] = .{
                    .image_layout = .shader_read_only_optimal,
                    .image_view = texture.view,
                    .sampler = texture.sampler.?,
                };
            }

            break :blk images;
        };

        defer gpa.free(image_info);

        device.proxy.updateDescriptorSets(&.{
            .{
                .descriptor_type = .storage_buffer,
                .descriptor_count = 1,
                .dst_array_element = 0,
                .dst_binding = 0,
                .dst_set = mesh_descriptor,
                .p_buffer_info = &.{
                    .{
                        .offset = 0,
                        .range = frames[i].buffer.memory.size,
                        .buffer = frames[i].buffer.handle,
                    },
                },
            },
            .{
                .descriptor_type = .combined_image_sampler,
                .descriptor_count = @intCast(textures.len),
                .dst_array_element = 0,
                .dst_binding = 1,
                .dst_set = mesh_descriptor,
                .p_image_info = @ptrCast(image_info),
            },
            .{
                .descriptor_type = .storage_buffer,
                .descriptor_count = 1,
                .dst_array_element = 0,
                .dst_binding = 0,
                .dst_set = effect_descriptor,
                .p_buffer_info = &.{
                    .{
                        .offset = 0,
                        .range = frames[i].buffer.memory.size,
                        .buffer = frames[i].buffer.handle,
                    },
                },
            },
            .{
                .descriptor_type = .storage_image,
                .descriptor_count = 1,
                .dst_array_element = 0,
                .dst_binding = 1,
                .dst_set = effect_descriptor,
                .p_image_info = &.{
                    vk.DescriptorImageInfo{
                        .image_layout = .general,
                        .image_view = image.view,
                        .sampler = .null,
                    },
                },
            },
        }, null);
    }

    errdefer {
        for (frames) |*frame| {
            frame.deinit(device);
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
        } else gpa.free(meshes);
    }

    const pipelines = try gpa.dupe(Pipeline, &.{
        // effects
        // gradient_grid
        try .init(.{
            .device = device,
            .properties = .{
                .compute = .{ .shader = @ptrCast(&gradient_grid) },
            },
            .layouts = &.{effect_layout},
        }),
        // gradient_color
        try .init(.{
            .device = device,
            .properties = .{
                .compute = .{ .shader = @ptrCast(&gradient_color) },
            },
            .layouts = &.{effect_layout},
        }),
        // sky
        try .init(.{
            .device = device,
            .properties = .{
                .compute = .{ .shader = @ptrCast(&sky) },
            },
            .layouts = &.{effect_layout},
        }),
        // materials
        // opaque
        try .init(.{
            .device = device,
            .properties = .{
                .graphics = .{
                    .fragment_shader = @ptrCast(&mesh_frag),
                    .vertex_shader = @ptrCast(&mesh_vert),
                    .color_attachment_format = image.format,
                    .depth_attachment_format = depth_image.format,
                    .depth_testing_enabled = true,
                    .blend_kind = .none,
                },
            },
            .layouts = &.{mesh_layout},
        }),
        // transparent
        try .init(.{
            .device = device,
            .properties = .{
                .graphics = .{
                    .fragment_shader = @ptrCast(&mesh_frag),
                    .vertex_shader = @ptrCast(&mesh_vert),
                    .color_attachment_format = image.format,
                    .depth_attachment_format = depth_image.format,
                    .depth_testing_enabled = false,
                    .blend_kind = .additive,
                },
            },
            .layouts = &.{mesh_layout},
        }),
    });
    errdefer {
        for (pipelines) |*pipeline| {
            pipeline.deinit(device);
        } else gpa.free(pipelines);
    }

    var data_buffer: Buffer = try .init(.{
        .device = device,
        .instance = instance,
        .memory = .{ .host_visible = true, .host_coherent = true },
        .usage = .{ .storage_buffer = true, .shader_device_address = true },
        .size = @sizeOf(Data) * pipelines.len,
    });
    errdefer data_buffer.deinit(device);

    return .{
        .device = device,
        .frames = frames,
        .effect_layout = effect_layout,
        .descriptor_allocator = descriptor_allocator,
        .swapchain = swapchain,
        .instance = instance,
        .image = image,
        .depth_image = depth_image,
        .ui = ui,
        .meshes = meshes,
        .mesh_layout = mesh_layout,
        .textures = textures,
        .pipelines = pipelines,
        .data = &.{
            // effects
            // gradient_grid
            .{},
            // gradient_color
            .{
                .data1 = .{ 1, 0, 0, 1 },
                .data2 = .{ 0, 0, 1, 1 },
            },
            // sky
            .{
                .data1 = .{ 0.1, 0.2, 0.4, 0.97 },
            },
            // materials
            .{
                .data1 = .{ 1, 1, 1, 1 },
                .data2 = .{ 1, 0.5, 0, 0 },
            },
            .{
                .data1 = .{ 1, 1, 1, 1 },
                .data2 = .{ 1, 0.5, 0, 0 },
            },
        },
        .data_buffer = data_buffer,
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
    self.device.proxy.destroyDescriptorSetLayout(self.effect_layout, null);
    self.device.proxy.destroyDescriptorSetLayout(self.mesh_layout, null);
    self.ui.deinit(self.device);
    self.image.deinit(self.device);
    self.depth_image.deinit(self.device);
    for (self.meshes) |*asset| {
        asset.deinit(gpa, self.device);
    } else gpa.free(self.meshes);
    for (self.textures) |*texture| {
        texture.deinit(self.device);
    } else gpa.free(self.textures);
    for (self.pipelines) |*pipeline| {
        pipeline.deinit(self.device);
    } else gpa.free(self.pipelines);
    self.data_buffer.deinit(self.device);
    self.device.deinit(gpa);
    self.instance.deinit(gpa);
    self.* = undefined;
}

pub fn draw(self: *Self, gpa: std.mem.Allocator) !void {
    _ = gpa;
    self.drawUi();

    var frame = self.frames[self.current_frame % self.frames.len];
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

    try self.bindData(&frame);

    {
        try frame.begin();

        self.image.transition(
            frame.proxy,
            .undefined,
            .general,
            self.device.graphics_queue.family,
        );

        self.drawBackground(frame);

        self.image.transition(
            frame.proxy,
            .general,
            .color_attachment_optimal,
            self.device.graphics_queue.family,
        );
        self.depth_image.transition(
            frame.proxy,
            .undefined,
            .depth_attachment_optimal,
            self.device.graphics_queue.family,
        );

        self.drawGeometry(frame);

        self.image.transition(
            frame.proxy,
            .color_attachment_optimal,
            .transfer_src_optimal,
            self.device.graphics_queue.family,
        );
        Image.transitionImage(
            self.swapchain.images[image_index],
            frame.proxy,
            .undefined,
            .transfer_dst_optimal,
            self.device.graphics_queue.family,
        );
        self.image.copyToImage(
            frame.proxy,
            self.swapchain.images[image_index],
            self.extent,
            self.swapchain.extent,
        );
        Image.transitionImage(
            self.swapchain.images[image_index],
            frame.proxy,
            .transfer_dst_optimal,
            .color_attachment_optimal,
            self.device.graphics_queue.family,
        );
        Ui.draw(frame, self.swapchain.views[image_index], self.swapchain.extent);
        Image.transitionImage(
            self.swapchain.images[image_index],
            frame.proxy,
            .color_attachment_optimal,
            .present_src_khr,
            self.device.graphics_queue.family,
        );

        try frame.end();
    }

    try self.device.graphics_queue.submit(.{
        .wait_semaphore = frame.swapchain_semaphor,
        .signal_semaphore = frame.render_semaphor,
        .cmd = frame.proxy.handle,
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

fn drawUi(self: *Self) void {
    const selected_effect = &self.data[@intCast(self.selected_effect)];
    Ui.render(&.{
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
            @intCast(self.effects_count - 1),
        ),
        .sliderInt(
            "Mesh index",
            &self.selected_mesh,
            0,
            @intCast(self.meshes.len - 1),
        ),
        .sliderInt(
            "Material index",
            &self.selected_material,
            0,
            @intCast(self.data.len - self.effects_count - 1),
        ),
        .sliderInt(
            "Texture index",
            &self.selected_texture,
            0,
            @intCast(self.textures.len - 1),
        ),
        .inputFloat4("data1", &selected_effect.data1),
        .inputFloat4("data2", &selected_effect.data2),
        .inputFloat4("data3", &selected_effect.data3),
        .inputFloat4("data4", &selected_effect.data4),
    });
}

fn bindData(self: *Self, frame: *Frame) !void {
    try self.data_buffer.memory.memcpy(Data, .{
        .device = self.device,
        .value = self.data,
    });
    try frame.buffer.memory.memcpy(SceneData, .{
        .device = self.device,
        .value = &.{
            blk: {
                const selected_mesh = self.meshes[@intCast(self.selected_mesh)];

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

                break :blk .{
                    .world_matrix = world_matrix[0] ++
                        world_matrix[1] ++
                        world_matrix[2] ++
                        world_matrix[3],
                    .ambient_color = @splat(0.1),
                    .sunlight_color = @splat(1),
                    .sunlight_direction = .{ 0, 1, 0.5, 1 },
                    .texture_index = @intCast(self.selected_texture),
                    .effect_index = @intCast(self.selected_effect),
                    .material_index = @intCast(self.selected_material),
                    .material_offset = self.effects_count,
                    .data_buffer = self.data_buffer.getDeviceAddress(self.device),
                    .vertex_buffer = selected_mesh.mesh.vertex_buffer.getDeviceAddress(
                        self.device,
                    ),
                };
            },
        },
    });
}

fn drawBackground(self: *Self, frame: Frame) void {
    const selected_effect = self.pipelines[@intCast(self.selected_effect)];

    frame.proxy.bindPipeline(.compute, selected_effect.handle);
    frame.proxy.bindDescriptorSets(
        .compute,
        selected_effect.layout,
        0,
        &.{frame.effect_descriptor},
        null,
    );
    frame.proxy.dispatch(
        @ceil(@as(f32, @floatFromInt(self.extent.width)) / 16.0),
        @ceil(@as(f32, @floatFromInt(self.extent.height)) / 16.0),
        1,
    );
}

fn drawGeometry(self: *Self, frame: Frame) void {
    const selected_material = self.pipelines[@intCast(self.selected_material + @as(i32, @intCast(self.effects_count)))];
    const selected_mesh = self.meshes[@intCast(self.selected_mesh)];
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

    frame.proxy.bindDescriptorSets(
        .graphics,
        selected_material.layout,
        0,
        &.{frame.mesh_descriptor},
        null,
    );

    frame.proxy.bindPipeline(.graphics, selected_material.handle);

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

    frame.proxy.bindIndexBuffer(selected_mesh.mesh.index_buffer.handle, 0, .uint32);

    frame.proxy.drawIndexed(
        selected_mesh.surfaces[0].count,
        1,
        selected_mesh.surfaces[0].start_index,
        0,
        0,
    );
}
