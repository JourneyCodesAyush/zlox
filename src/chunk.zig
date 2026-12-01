const std = @import("std");

pub const OpCode = enum(u8) {
    OP_RETURN,
};

pub const Chunk = struct {
    code: std.ArrayList(u8),

    pub fn init() Chunk {
        return .{
            .code = .empty,
        };
    }

    /// Release all the memory held by the chunk
    pub fn deinit(self: *Chunk, gpa: std.mem.Allocator) void {
        self.code.deinit(gpa);
    }

    pub fn write(self: *Chunk, gpa: std.mem.Allocator, byte: u8) !void {
        try self.code.append(gpa, byte);
    }
};
