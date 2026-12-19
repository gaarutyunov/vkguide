pub inline fn getItem(
    data: anytype,
    comptime buffer_address_field: []const u8,
    comptime index_field: []const u8,
    comptime offset_field: []const u8,
    comptime T: type,
) T {
    const buffer: u64 = @field(data, buffer_address_field);
    const index: u32 = @field(data, index_field);
    const offset: u32 = if (offset_field.len == 0) 0 else @field(data, offset_field);

    const addr = buffer +
        @as(u64, index + offset) * @sizeOf(T);
    const ptr: *addrspace(.physical_storage_buffer) const T =
        @ptrFromInt(addr);

    return ptr.*;
}
