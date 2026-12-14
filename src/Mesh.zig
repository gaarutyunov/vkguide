const std = @import("std");
const vk = @import("vulkan");
const c = @import("c");
const Buffer = @import("Buffer.zig");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");
const math = @import("math.zig");

const Mesh = @This();

const Vec3 = [3]f32;
const Vec4 = [4]f32;

pub const Vertex = extern struct {
    position: Vec3 = @splat(0),
    uvx: f32 = 0,
    normal: Vec3 = @splat(0),
    uvy: f32 = 0,
    color: Vec4 = @splat(0),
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

pub fn init(options: Options) !Mesh {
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

pub fn deinit(self: *Mesh, device: Device) void {
    self.vertex_buffer.deinit(device);
    self.index_buffer.deinit(device);
    self.* = undefined;
}

pub const Asset = struct {
    const GeoSurface = struct {
        start_index: u32,
        count: u32,
    };

    name: []const u8,
    surfaces: []GeoSurface,
    mesh: Mesh,

    pub fn deinit(self: *Asset, gpa: std.mem.Allocator, device: Device) void {
        gpa.free(self.name);
        gpa.free(self.surfaces);
        self.mesh.deinit(device);
        self.* = undefined;
    }
};

const AttributeType = enum(c_uint) {
    position = c.cgltf_attribute_type_position,
    color = c.cgltf_attribute_type_color,
    normal = c.cgltf_attribute_type_normal,
    texcoord = c.cgltf_attribute_type_texcoord,
    _,

    pub fn toField(comptime self: AttributeType) ?VertexField {
        return switch (self) {
            .texcoord, _ => null, // uvx and uvy should be handled differently
            inline else => |a| std.meta.stringToEnum(VertexField, @tagName(a)),
        };
    }
};

const VertexField = std.meta.FieldEnum(Vertex);

const LoadOptions = struct {
    gpa: std.mem.Allocator,
    size: usize = 64,
    device: Device,
    instance: Instance,
    comptime override_colors: bool = true,
};

pub fn loadGltf(data: []const u8, options: LoadOptions) ![]Asset {
    const gpa = options.gpa;
    const size = options.size;

    var gltf: [*c]c.cgltf_data = null;
    const result = c.cgltf_parse(&c.cgltf_options{}, data.ptr, data.len, &gltf);
    if (result != c.cgltf_result_success) return error.ParsingCgltfFailed;
    defer c.cgltf_free(gltf);

    if (c.cgltf_load_buffers(&c.cgltf_options{}, gltf, null) != c.cgltf_result_success)
        return error.LoadBuffersFailed;

    var list: std.ArrayList(Asset) = try .initCapacity(gpa, size);

    var indices: std.ArrayList(u32) = try .initCapacity(gpa, size);
    defer indices.deinit(gpa);
    var vertices: std.ArrayList(Vertex) = try .initCapacity(gpa, size);
    defer vertices.deinit(gpa);
    var surfaces: std.ArrayList(Asset.GeoSurface) = try .initCapacity(gpa, size);

    for (0..gltf.*.nodes_count) |node_idx| {
        const mesh_ptr = gltf.*.nodes[node_idx].mesh orelse continue;
        const mesh = mesh_ptr.*;
        indices.clearRetainingCapacity();
        vertices.clearRetainingCapacity();

        var world_transform_raw: [16]f32 = undefined;
        c.cgltf_node_transform_world(
            @ptrCast(&gltf.*.nodes[node_idx]),
            @ptrCast(&world_transform_raw),
        );
        const world_transform: math.Mat = math.loadMat(&world_transform_raw);
        const world_normals: math.Mat = math.transpose(math.inverse(world_transform));

        for (0..mesh.primitives_count) |primitive_idx| {
            const primitive = mesh.primitives[primitive_idx];
            if (primitive.type != c.cgltf_primitive_type_triangles) continue;

            const index_accesor = primitive.indices.*;
            try surfaces.append(gpa, .{
                .start_index = @intCast(indices.items.len),
                .count = @intCast(index_accesor.count),
            });

            const slice = try indices.addManyAsSlice(gpa, index_accesor.count);

            const copied_n = index_accesor.unpack_indices(
                @ptrCast(slice.ptr),
                @sizeOf(u32),
                slice.len,
            );
            std.debug.assert(copied_n == slice.len);

            const initial_vtx: usize = vertices.items.len;
            var initialized_vertices: bool = false;

            for (0..primitive.attributes_count) |attr_idx| {
                const attr = primitive.attributes[attr_idx];
                const attr_type: AttributeType = @fromBackingInt(attr.type);
                switch (attr_type) {
                    _ => continue,
                    else => {},
                }
                defer {
                    initialized_vertices = true;
                }
                const accessor = attr.data.*;
                const num_components = c.cgltf_num_components(accessor.type);
                const values: []f32 = try gpa.alloc(f32, num_components * accessor.count);
                defer gpa.free(values);
                const unpacked = accessor.unpack_floats(@ptrCast(values.ptr), values.len);
                std.debug.assert(unpacked == values.len);

                for (0..accessor.count) |i| {
                    const vertex: *Vertex = blk: {
                        if (!initialized_vertices) {
                            break :blk try vertices.addOne(gpa);
                        }

                        break :blk &vertices.items[initial_vtx + i];
                    };
                    const vertex_attr_values =
                        values[i * num_components ..][0..num_components];

                    switch (attr_type) {
                        .texcoord => {
                            std.debug.assert(vertex_attr_values.len == 2);
                            vertex.uvx = vertex_attr_values[0];
                            vertex.uvy = vertex_attr_values[1];
                        },
                        .position => {
                            std.debug.assert(vertex_attr_values.len == 3);
                            const positions = math.mul(
                                math.load(vertex_attr_values, math.Vec, 3),
                                world_transform,
                            );
                            @memcpy(&vertex.position, &math.vecToArr3(positions));
                        },
                        .normal => {
                            std.debug.assert(vertex_attr_values.len == 3);
                            const normals = math.normalize3(math.mul(
                                math.load(vertex_attr_values, math.Vec, 3),
                                world_normals,
                            ));
                            @memcpy(&vertex.normal, &math.vecToArr3(normals));
                        },
                        .color => {
                            std.debug.assert(vertex_attr_values.len == 4);
                            @memcpy(&vertex.color, vertex_attr_values);
                        },
                        _ => {},
                    }
                }
            }
        }

        if (options.override_colors) {
            for (vertices.items) |*vertex| {
                inline for (0..3) |j| {
                    vertex.color[j] = vertex.normal[j];
                }
            }
        }

        try list.append(gpa, .{
            .name = if (mesh.name) |name| try gpa.dupe(u8, std.mem.span(name)) else "",
            .surfaces = try surfaces.toOwnedSlice(gpa),
            .mesh = try .init(.{
                .gpa = gpa,
                .vertices = vertices.items,
                .indices = indices.items,
                .device = options.device,
                .instance = options.instance,
            }),
        });
    }

    return list.toOwnedSlice(gpa);
}
