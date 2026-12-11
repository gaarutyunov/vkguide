const config = @import("config");
const std = @import("std");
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
inline fn param(comptime name: []const u8, comptime T: type, location: u32) Param(T) {
    comptime return @extern(
        Param(T),
        .{ .name = name, .decoration = .{ .location = location } },
    );
}

const Vec1 = @Vector(1, f32);
const Vec3 = @Vector(3, f32);
const Vec4 = @Vector(4, f32);

const color = param("color", Vec3, 0);

fn vertex() callconv(.spirv_vertex) void {
    const positions: [3]Vec3 = .{
        .{ 1, 1, 0 },
        .{ -1, 1, 0 },
        .{ 0, -1, 0 },
    };

    const colors: [3]Vec3 = .{
        .{ 1, 0, 0 },
        .{ 0, 1, 0 },
        .{ 0, 0, 1 },
    };

    spirv.position_out.* = @shuffle(
        f32,
        positions[spirv.vertex_index],
        Vec1{1},
        .{ 0, 1, 2, ~@as(i32, 0) },
    );
    color.* = colors[spirv.vertex_index];
}

fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
    f_color.* = @shuffle(
        f32,
        color.*,
        Vec1{1},
        .{ 0, 1, 2, ~@as(i32, 0) },
    );
}

const f_color = @extern(*addrspace(.output) Vec4, .{
    .name = "f_color",
    .decoration = .{
        .location = 0,
    },
});
