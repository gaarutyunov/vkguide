const config = @import("config");
const std = @import("std");
const types = @import("types");
const math = @import("math");
const helpers = @import("helpers.zig");
const spirv = std.spirv;
const glsl = spirv.glsl;

comptime {
    @export(switch (config.stage) {
        .vert => &vertex,
        .frag => &fragment,
    }, .{ .name = "main" });
}

fn Param(comptime T: type) type {
    return switch (config.stage) {
        .vert => *addrspace(.output) T,
        .frag => *addrspace(.input) const T,
    };
}

/// For vertex it is output, for fragment it is input.
inline fn param(
    comptime name: []const u8,
    comptime T: type,
    location: u32,
    flat: bool,
) Param(T) {
    comptime return @extern(
        Param(T),
        .{
            .name = name,
            .decoration = if (flat) .{
                .flat = location,
            } else .{
                .location = location,
            },
        },
    );
}

const Vec1 = @Vector(1, f32);
const Vec2 = @Vector(2, f32);
const Vec3 = @Vector(3, f32);
const Vec4 = @Vector(4, f32);

const uv = param("uv", Vec2, 0, false);
const color = param("color", Vec3, 1, false);
const normal = param("normal", Vec3, 2, false);

const data = @extern(*addrspace(.storage_buffer) const types.SceneData, .{
    .name = "scene_data",
    .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
});

fn mulMat4Vec4(m: types.Mat4, v: Vec4) Vec4 {
    var r: Vec4 = @splat(0);
    inline for (0..4) |i| {
        const col: Vec4 = m[i];
        r += col * @as(Vec4, @splat(v[i]));
    }
    return r;
}

fn vertex() callconv(.spirv_vertex) void {
    const v = blk: {
        const addr = data.vertex_buffer +
            @as(u64, spirv.vertex_index) * @sizeOf(types.Vertex);
        const ptr: *addrspace(.physical_storage_buffer) const types.Vertex =
            @ptrFromInt(addr);

        break :blk ptr.*;
    };
    const material = helpers.getItem(
        data,
        "data_buffer",
        "material_index",
        "material_offset",
        types.Data,
    );
    const world_matrix = math.matFromArr(data.world_matrix);
    spirv.position_out.* = math.mul(
        @shuffle(f32, v.position, Vec1{1}, .{ 0, 1, 2, ~@as(i32, 0) }),
        world_matrix,
    );
    uv.* = .{ v.uvx, v.uvy };
    color.* = @shuffle(
        f32,
        @as(Vec4, material.data1),
        undefined,
        .{ 0, 1, 2 },
    );
    normal.* = v.normal;
}

const Image = @SpirvType(.{ .image = .{
    .usage = .{ .sampled = f32 },
    .format = .unknown,
    .dim = .@"2d",
    .depth = .not_depth,
    .access = .read_only,
    .arrayed = false,
    .multisampled = false,
} });
const SampledImage = @SpirvType(.{ .sampled_image = Image });
const Textures = @SpirvType(.{ .runtime_array = SampledImage });

const textures = @extern(*addrspace(.constant) const Textures, .{
    .name = "textures",
    .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
});

const f_color = @extern(*addrspace(.output) Vec4, .{
    .name = "f_color",
    .decoration = .{
        .location = 0,
    },
});

fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
    const light_value: f32 = @max(
        math.dot3(
            math.loadArr3(normal.*),
            data.sunlight_direction,
        )[0],
        0.1,
    );
    const tex_color = spirv.image.sample(&textures[data.texture_index], uv.*);
    const color_ = color.* * @shuffle(f32, tex_color, undefined, .{ 0, 1, 2 });
    const ambient = color_ * @shuffle(f32, data.ambient_color, undefined, .{ 0, 1, 2 });

    const result = color_ * @as(Vec3, @splat(light_value)) * @as(Vec3, @splat(data.sunlight_color[3])) + ambient;
    f_color.* = @shuffle(f32, result, Vec1{1}, .{ 0, 1, 2, ~@as(i32, 0) });
}
