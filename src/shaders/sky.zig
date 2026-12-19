// License Creative Commons Attribution-NonCommercial-ShareAlike 3.0 Unported License.

const std = @import("std");
const spirv = std.spirv;
const glsl = spirv.glsl;
const types = @import("types");
const helpers = @import("helpers.zig");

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

const data = @extern(*addrspace(.storage_buffer) const types.SceneData, .{
    .name = "scene_data",
    .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
});

const image = @extern(*addrspace(.constant) const Image, .{
    .name = "image",
    .decoration = .{ .descriptor = .{ .binding = 1, .set = 0 } },
});

const Vec2u32 = @Vector(2, u32);

const Vec1f32 = @Vector(1, f32);
const Vec2f32 = @Vector(2, f32);
const Vec3f32 = @Vector(3, f32);
const Vec4f32 = @Vector(4, f32);

fn noise2d(x: Vec2f32) f32 {
    const xhash = @cos(x[0] * 37.0);
    const yhash = @cos(x[1] * 57.0);

    return glsl.fract(415.92653 * (xhash + yhash));
}

fn noisyStarField(sample_pos: Vec2f32, threshold: f32) f32 {
    const star_val = noise2d(sample_pos);

    return if (star_val >= threshold)
        glsl.pow((star_val - threshold) / (1.0 - threshold), 6.0)
    else
        0.0;
}

fn stableStartField(sample_pos: Vec2f32, threshold: f32) f32 {
    const fract = glsl.fract(sample_pos);
    const fract_x, const fract_y = fract;
    const floor_sample = @floor(sample_pos);
    const v1 = noisyStarField(floor_sample, threshold);
    const v2 = noisyStarField(floor_sample + Vec2f32{ 0, 1 }, threshold);
    const v3 = noisyStarField(floor_sample + Vec2f32{ 1, 0 }, threshold);
    const v4 = noisyStarField(floor_sample + Vec2f32{ 1, 1 }, threshold);

    return v1 * (1 - fract_x) * (1 - fract_y) +
        v2 * (1 - fract_x) * fract_y +
        v3 * fract_x * (1 - fract_y) +
        v4 * fract_x * fract_y;
}

fn calcColor(coord: Vec2f32, image_size: Vec2f32) Vec4f32 {
    const effect = helpers.getItem(
        data,
        "data_buffer",
        "effect_index",
        "",
        types.Data,
    );
    const xyz: Vec3f32 = @shuffle(f32, effect.data1, undefined, .{ 0, 1, 2 });
    var color = xyz * @as(Vec3f32, @splat(coord[1])) /
        @as(Vec3f32, @splat(image_size[1]));
    const threshold = effect.data1[3];

    const x_rate = 0.2;
    const y_rate = -0.06;
    const sample_pos = coord + Vec2f32{ x_rate * 1.0, y_rate * 1.0 };
    const val = stableStartField(sample_pos, threshold);
    color += @as(Vec3f32, @splat(val));

    return @shuffle(f32, color, Vec1f32{1}, .{ 0, 1, 2, ~@as(i32, 0) });
}

export fn main() callconv(.{ .spirv_kernel = .{ .x = 16, .y = 16, .z = 1 } }) void {
    const texel_coord: Vec2u32 = @shuffle(
        u32,
        spirv.global_invocation_id,
        undefined,
        Vec2u32{ 0, 1 },
    );
    const image_size: Vec2u32 = @call(.always_inline, spirv.image.querySize, .{image});
    if (@reduce(.And, texel_coord < image_size)) {
        spirv.image.write(
            image,
            u32,
            texel_coord,
            calcColor(@floatFromInt(texel_coord), @floatFromInt(image_size)),
        );
    }
}
