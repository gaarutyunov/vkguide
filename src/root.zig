// Reexport types for shaders
const Renderer = @import("Renderer.zig");
pub const PushConstants = Renderer.PushConstants;
pub const MeshPushConstants = Renderer.MeshPushConstants;
pub const SceneData = Renderer.SceneData;
pub const Mat4 = Renderer.Mat4;
const Mesh = @import("Mesh.zig");
pub const Vertex = Mesh.Vertex;
