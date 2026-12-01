const std = @import("std");

pub const Value = f64;

pub fn printValue(writer: *std.Io.Writer, value: Value) !void {
    try writer.print("{d}", .{value});
}

pub const ValueArray = struct {
    values: std.ArrayList(Value),

    pub fn init() ValueArray {
        return .{
            .values = .empty,
        };
    }

    /// Release all the memory held by the chunk
    pub fn deinit(self: *ValueArray, gpa: std.mem.Allocator) void {
        self.values.deinit(gpa);
    }

    pub fn write(self: *ValueArray, gpa: std.mem.Allocator, value: Value) !void {
        try self.values.append(gpa, value);
    }
};
