const std = @import("std");
const c = @import("c");
const vk = @import("vulkan");

const Self = @This();

pub const Options = struct {
    name: [*c]const u8,
    gpa: std.mem.Allocator,
    required_layer_names: [][*c]const u8,
    required_extension_names: [][*c]const u8,
    base: *const vk.BaseWrapper,
    window: *c.struct_GLFWwindow,
};

proxy: vk.InstanceProxy,
surface: vk.SurfaceKHR,
debug_messenger: vk.DebugUtilsMessengerEXT,

pub fn init(options: Options) !Self {
    const gpa = options.gpa;
    try validateLayers(options.base, gpa, options.required_layer_names);
    try validateExtensions(options.base, gpa, options.required_extension_names);

    const instance = try options.base.createInstance(&.{
        .p_application_info = &.{
            .p_application_name = options.name,
            .application_version = vk.makeApiVersion(0, 0, 0, 0).toU32(),
            .p_engine_name = options.name,
            .engine_version = vk.makeApiVersion(0, 0, 0, 0).toU32(),
            .api_version = vk.API_VERSION_1_3.toU32(),
        },
        .enabled_layer_count = @intCast(options.required_layer_names.len),
        .pp_enabled_layer_names = @ptrCast(options.required_layer_names.ptr),
        .enabled_extension_count = @intCast(
            options.required_extension_names.len,
        ),
        .pp_enabled_extension_names = @ptrCast(options.required_extension_names.ptr),
        .flags = .{ .enumerate_portability_khr = true },
    }, null);

    const vki = try gpa.create(vk.InstanceWrapper);
    errdefer gpa.destroy(vki);

    vki.* = vk.InstanceWrapper.load(
        instance,
        options.base.dispatch.vkGetInstanceProcAddr.?,
    );
    const proxy = vk.InstanceProxy.init(instance, vki);
    errdefer proxy.destroyInstance(null);

    const debug_messenger = try proxy.createDebugUtilsMessengerEXT(&.{
        .message_severity = .{
            //.verbose_ext = true,
            //.info_ext = true,
            .warning_ext = true,
            .error_ext = true,
        },
        .message_type = .{
            .general_ext = true,
            .validation_ext = true,
            .performance_ext = true,
        },
        .pfn_user_callback = &debugUtilsMessengerCallback,
        .p_user_data = null,
    }, null);
    errdefer proxy.destroyDebugUtilsMessengerEXT(debug_messenger, null);

    const surface = try createSurface(instance, options.window);

    return .{
        .debug_messenger = debug_messenger,
        .proxy = proxy,
        .surface = surface,
    };
}

pub fn deinit(self: *Self, gpa: std.mem.Allocator) void {
    self.proxy.destroyDebugUtilsMessengerEXT(self.debug_messenger, null);
    self.proxy.destroySurfaceKHR(self.surface, null);
    self.proxy.destroyInstance(null);
    gpa.destroy(self.proxy.wrapper);
    self.* = undefined;
}

fn createSurface(instance: vk.Instance, window: *c.struct_GLFWwindow) !vk.SurfaceKHR {
    var surface: vk.SurfaceKHR = undefined;
    const result: vk.Result = @fromBackingInt(@intCast(c.glfwCreateWindowSurface(
        @ptrCast(instance),
        window,
        null,
        @ptrCast(&surface),
    )));
    if (result != .success) {
        return error.SurfaceInitFailed;
    }

    return surface;
}

fn validateLayers(
    base: *const vk.BaseWrapper,
    gpa: std.mem.Allocator,
    layer_names: [][*c]const u8,
) !void {
    const available_layers =
        try base.enumerateInstanceLayerPropertiesAlloc(gpa);
    defer gpa.free(available_layers);
    for (layer_names) |required_layer| {
        for (available_layers) |layer| {
            if (std.mem.eql(
                u8,
                std.mem.span(required_layer),
                std.mem.sliceTo(&layer.layer_name, 0),
            )) {
                break;
            }
        } else {
            return error.MissingLayer;
        }
    }
}

fn validateExtensions(
    base: *const vk.BaseWrapper,
    gpa: std.mem.Allocator,
    extension_names: [][*c]const u8,
) !void {
    const available_extensions =
        try base.enumerateInstanceExtensionPropertiesAlloc(null, gpa);
    defer gpa.free(available_extensions);
    for (extension_names) |required_extension| {
        for (available_extensions) |extension| {
            if (std.mem.eql(
                u8,
                std.mem.span(required_extension),
                std.mem.sliceTo(&extension.extension_name, 0),
            )) {
                break;
            }
        } else {
            return error.MissingExtension;
        }
    }
}

fn debugUtilsMessengerCallback(
    message_severity: vk.DebugUtilsMessageSeverityFlagsEXT,
    message_types: vk.DebugUtilsMessageTypeFlagsEXT,
    p_callback_data: ?*const vk.DebugUtilsMessengerCallbackDataEXT,
    p_user_data: ?*anyopaque,
) callconv(vk.vulkan_call_conv) vk.Bool32 {
    _ = message_types;
    _ = p_user_data;

    const default: [*:0]const u8 = "Unrecognized validation layer message";
    const msg = (if (p_callback_data) |cb| cb.p_message else null) orelse default;
    const log = std.log.scoped(.vulkan);
    switch (message_severity) {
        .{ .error_ext = true } => log.err("{s}", .{msg}),
        .{ .warning_ext = true } => log.warn("{s}", .{msg}),
        .{ .info_ext = true } => log.info("{s}", .{msg}),
        .{ .verbose_ext = true } => log.debug("{s}", .{msg}), // reverse order so the worst is printed
        else => log.info("{s}", .{msg}),
    }

    const data = p_callback_data orelse return .false;
    if (data.object_count == 0 or data.p_objects == null) return .false;

    const objects = data.p_objects.?[0..data.object_count];
    for (objects) |obj| {
        const name = if (obj.p_object_name) |ptr| std.mem.span(ptr) else "Unnamed";
        std.debug.print("    | {s} 0x{x} {s}\n", .{ @tagName(obj.object_type), obj.object_handle, name });
    }
    if (message_severity.error_ext == true) @panic("vulkan error");
    // panic to have the stack trace of where the error happened
    // besides that sometimes the code crashes something and you have to manually force kill it with killall, panic prevents this

    return .false;
}
