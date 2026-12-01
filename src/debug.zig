const std = @import("std");
const ChunkType = @import("chunk.zig");
const ValueType = @import("value.zig");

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

        if (offset > 0 and chunk.lines.items[offset] == chunk.lines.items[offset - 1]) {
            try self.writer.print("   | ", .{});
        } else {
            try self.writer.print("{d:>4} ", .{chunk.lines.items[offset]});
        }

        const instruction: u8 = chunk.code.items[offset];
        switch (instruction) {
            @backingInt(ChunkType.OpCode.OP_CONSTANT) => {
                return try self.constantInstruction(chunk, "OP_CONSTANT", offset);
            },
            @backingInt(ChunkType.OpCode.OP_ADD) => {
                return try self.simpleInstruction("OP_ADD", offset);
            },
            @backingInt(ChunkType.OpCode.OP_SUBTRACT) => {
                return try self.simpleInstruction("OP_SUBTRACT", offset);
            },
            @backingInt(ChunkType.OpCode.OP_MULTIPLY) => {
                return try self.simpleInstruction("OP_MULTIPLY", offset);
            },
            @backingInt(ChunkType.OpCode.OP_DIVIDE) => {
                return try self.simpleInstruction("OP_DIVIDE", offset);
            },
            @backingInt(ChunkType.OpCode.OP_NEGATE) => {
                return try self.simpleInstruction("OP_NEGATE", offset);
            },
            @backingInt(ChunkType.OpCode.OP_RETURN) => {
                return try self.simpleInstruction("OP_RETURN", offset);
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

    fn constantInstruction(self: *Disassembler, chunk: ChunkType.Chunk, name: []const u8, offset: usize) !usize {
        const constant: u8 = chunk.code.items[offset + 1];
        try self.writer.print("{s:<16} {d:0>4} '", .{ name, constant });
        try ValueType.printValue(self.writer, chunk.constants.items[constant]);
        try self.writer.writeAll("'\n");
        return offset + 2;
    }
};
