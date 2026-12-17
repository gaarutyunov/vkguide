const config = @import("config");
const std = @import("std");
const types = @import("types");
const MeshPushConstants = types.MeshPushConstants;
const Vertex = types.Vertex;
const spirv = std.spirv;
const glsl = spirv.glsl;

const Vec1 = @Vector(1, f32);
const Vec2 = @Vector(2, f32);
const Vec3 = @Vector(3, f32);
const Vec4 = @Vector(4, f32);

const color = @extern(*addrspace(.output) Vec3, .{
    .name = "color",
    .decoration = .{ .location = 0 },
});

const uv = @extern(*addrspace(.output) Vec2, .{
    .name = "uv",
    .decoration = .{ .location = 1 },
});

const constants = @extern(*addrspace(.push_constant) const MeshPushConstants, .{
    .name = "push_constants",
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

export fn main() callconv(.spirv_vertex) void {
    const addr = constants.vertex_buffer +
        @as(u64, spirv.vertex_index) * @sizeOf(Vertex);
    const vptr: *addrspace(.physical_storage_buffer) const Vertex =
        @ptrFromInt(addr);
    const v = vptr.*;
    spirv.position_out.* = mulMat4Vec4(
        constants.world_matrix,
        @shuffle(f32, v.position, Vec1{1}, .{ 0, 1, 2, ~@as(i32, 0) }),
    );
    color.* = @shuffle(f32, v.color, undefined, .{ 0, 1, 2 });
    uv.* = .{ v.uvx, v.uvy };
}
