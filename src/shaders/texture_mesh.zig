const config = @import("config");
const std = @import("std");
const types = @import("types");
const Vertex = types.Vertex;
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
const texture_index = param("texture_index", u32, 1, true);

const data = @extern(*addrspace(.uniform) const types.SceneData, .{
    .name = "scene_data",
    .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
});

fn mulMat4Vec4(m: [4]types.Vec4Struct, v: Vec4) Vec4 {
    var r: Vec4 = @splat(0);
    inline for (0..4) |i| {
        const col_s = m[i];
        const col: Vec4 = .{ col_s.x, col_s.y, col_s.z, col_s.w };
        r += col * @as(Vec4, @splat(v[i]));
    }
    return r;
}

fn vertex() callconv(.spirv_vertex) void {
    const addr = data.vertex_buffer +
        @as(u64, spirv.vertex_index) * @sizeOf(Vertex);
    const vptr: *addrspace(.physical_storage_buffer) const Vertex =
        @ptrFromInt(addr);
    const v = vptr.*;
    spirv.position_out.* = mulMat4Vec4(
        data.world_matrix,
        @shuffle(f32, v.position, Vec1{1}, .{ 0, 1, 2, ~@as(i32, 0) }),
    );
    uv.* = .{ v.uvx, v.uvy };
    texture_index.* = data.texture_index;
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
    f_color.* = spirv.image.sample(&textures[texture_index.*], uv.*);
}
