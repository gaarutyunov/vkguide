// Reexport types for shaders
const Renderer = @import("Renderer.zig");
pub const PushConstants = Renderer.PushConstants;
pub const MeshPushConstants = Renderer.MeshPushConstants;
pub const SceneData = Renderer.SceneData;
pub const Vec4Struct = Renderer.Vec4Struct;
const Mesh = @import("Mesh.zig");
pub const Vertex = Mesh.Vertex;
