const std = @import("std");
const vk = @import("vulkan");
const c = @import("c");
const Device = @import("Device.zig");
const Instance = @import("Instance.zig");
const Swapchain = @import("Swapchain.zig");
const Renderer = @import("Renderer.zig");

const required_layer_names: [1][*c]const u8 = .{"VK_LAYER_KHRONOS_validation"};
const required_device_extensions: [2][*c]const u8 = .{
    vk.device_extensions.khr_swapchain.name,
    "VK_KHR_portability_subset",
};
const required_instance_extensions: [3][*c]const u8 = .{
    vk.instance_extensions.ext_debug_utils.name,
    vk.instance_extensions.khr_portability_enumeration.name,
    vk.instance_extensions.khr_get_physical_device_properties_2.name,
};

fn getGlfwInstanceProcAddr(
    instance: ?vk.Instance,
    procname: [*:0]const u8,
) vk.PfnVoidFunction {
    return @ptrCast(c.glfwGetInstanceProcAddress(
        @ptrCast(instance),
        procname,
    ));
}

pub fn main(init: std.process.Init) !void {
    var arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer arena.deinit();
    const gpa = arena.allocator();

    const init_success = c.glfwInit();
    if (init_success == c.GLFW_FALSE) return error.GlfwInitFailed;
    defer c.glfwTerminate();

    c.glfwWindowHint(c.GLFW_CLIENT_API, c.GLFW_NO_API);
    c.glfwWindowHint(c.GLFW_RESIZABLE, c.GLFW_FALSE);
    _ = c.glfwSetErrorCallback(&glfwErrorCallback);

    const window = c.glfwCreateWindow(800, 600, "Vulkan", null, null) orelse
        return error.GlfwWindowCreateFailed;
    defer c.glfwDestroyWindow(window);

    const vkb = vk.BaseWrapper.load(getGlfwInstanceProcAddr);

    var extension_names: std.ArrayList([*c]const u8) = try .initCapacity(gpa, 10);
    try extension_names.appendSlice(gpa, &required_instance_extensions);

    var glfw_inst_ext_count: u32 = 0;
    const glfw_inst_ext = c.glfwGetRequiredInstanceExtensions(&glfw_inst_ext_count);
    try extension_names.appendSlice(gpa, glfw_inst_ext[0..glfw_inst_ext_count]);

    var width: c_int = undefined;
    var height: c_int = undefined;

    c.glfwGetFramebufferSize(window, &width, &height);

    const actual_extent: vk.Extent2D = .{
        .width = @intCast(width),
        .height = @intCast(height),
    };

    const extensions = try extension_names.toOwnedSlice(gpa);
    var renderer: Renderer = try .init(.{
        .name = "VkGuide",
        .gpa = gpa,
        .actual_extent = actual_extent,
        .required_device_extensions = @ptrCast(@constCast(&required_device_extensions)),
        .window = window,
        .base = &vkb,
        .required_instance_extensions = extensions,
        .required_layer_names = @ptrCast(@constCast(&required_layer_names)),
    });
    gpa.free(extensions);

    while (c.glfwWindowShouldClose(window) == c.GLFW_FALSE) {
        c.glfwPollEvents();

        try init.io.sleep(.fromMilliseconds(100), .real);

        try renderer.draw();
    }

    try renderer.deinit(gpa);
}

fn glfwErrorCallback(code: c_int, desc: [*c]const u8) callconv(.c) void {
    const log = std.log.scoped(.glfw);
    log.err("{d}: {s}", .{ code, desc });
}
