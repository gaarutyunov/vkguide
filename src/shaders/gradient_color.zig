const std = @import("std");
const spirv = std.spirv;
const PushConstants = @import("types").PushConstants;

const Image = @SpirvType(.{
    .image = .{
        .dim = .@"2d",
        .format = .rgba16f,
        .usage = .{ .storage = f32 },
        .access = .write_only,
        .arrayed = false,
        .depth = .not_depth,
        .multisampled = false,
    },
});

const image = @extern(*addrspace(.constant) const Image, .{
    .name = "image",
    .decoration = .{ .descriptor = .{ .binding = 0, .set = 0 } },
});

const constants = @extern(*addrspace(.push_constant) const PushConstants, .{
    .name = "push_constants",
});

const Vec2u32 = @Vector(2, u32);
const Vec2f32 = @Vector(2, f32);
const Vec4f32 = @Vector(4, f32);

export fn main() callconv(.{ .spirv_kernel = .{ .x = 16, .y = 16, .z = 1 } }) void {
    const texel_coord: Vec2u32 = @shuffle(
        u32,
        spirv.global_invocation_id,
        undefined,
        Vec2u32{ 0, 1 },
    );
    const image_size: Vec2u32 = @call(.always_inline, spirv.image.querySize, .{image});

    const top_color: Vec4f32 = constants.data1;
    const bottom_color: Vec4f32 = constants.data2;

    if (@reduce(.And, texel_coord < image_size)) {
        const blend: f32 = @as(f32, @floatFromInt(texel_coord[1])) /
            @as(f32, @floatFromInt(image_size[1]));

        spirv.image.write(
            image,
            u32,
            texel_coord,
            spirv.glsl.mix(top_color, bottom_color, @as(Vec4f32, @splat(blend))),
        );
    }
}
