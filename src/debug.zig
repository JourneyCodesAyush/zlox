const std = @import("std");
const ChunkType = @import("chunk.zig");

pub const Disassembler = struct {
    writer: *std.Io.Writer,

    pub fn init(writer: *std.Io.Writer) Disassembler {
        return .{
            .writer = writer,
        };
    }

    pub fn disassembleChunk(
        self: *Disassembler,
        chunk: ChunkType.Chunk,
        name: []const u8,
    ) !void {
        try self.writer.print("==== {s} ====\n", .{name});

        var offset: usize = 0;

        while (offset < chunk.code.items.len) {
            offset = try self.disassembleInstruction(chunk, offset);
        }
    }

    pub fn disassembleInstruction(self: *Disassembler, chunk: ChunkType.Chunk, offset: usize) !usize {
        try self.writer.print("{d:0>4} ", .{offset});

        const instruction: u8 = chunk.code.items[offset];
        switch (instruction) {
            @backingInt(ChunkType.OpCode.OP_RETURN) => {
                return self.simpleInstruction("OP_RETURN", offset) catch return 0;
            },
            else => {
                try self.writer.print("Unknown opcode {d}\n", .{instruction});
                return offset + 1;
            },
        }
    }

    fn simpleInstruction(self: *Disassembler, name: []const u8, offset: usize) !usize {
        try self.writer.print("{s} \n", .{name});
        return offset + 1;
    }
};
