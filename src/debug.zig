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

        const instruction: ChunkType.OpCode = @fromBackingInt(@intCast(chunk.code.items[offset]));
        switch (instruction) {
            .OP_CONSTANT, .OP_GET_GLOBAL, .OP_DEFINE_GLOBAL, .OP_SET_GLOBAL, .OP_GET_PROPERTY, .OP_SET_PROPERTY, .OP_GET_SUPER, .OP_CLASS, .OP_METHOD => {
                return try self.constantInstruction(
                    chunk,
                    @tagName(instruction),
                    offset,
                );
            },
            .OP_GET_LOCAL, .OP_SET_LOCAL, .OP_GET_UPVALUE, .OP_SET_UPVALUE, .OP_CALL => {
                return try self.byteInstruction(@tagName(instruction), chunk, offset);
            },
            .OP_NIL, .OP_TRUE, .OP_FALSE, .OP_POP, .OP_EQUAL, .OP_GREATER, .OP_LESS, .OP_ADD, .OP_SUBTRACT, .OP_MULTIPLY, .OP_DIVIDE, .OP_NOT, .OP_NEGATE, .OP_PRINT, .OP_CLOSE_UPVALUE, .OP_RETURN, .OP_INHERIT => {
                return try self.simpleInstruction(@tagName(instruction), offset);
            },
            .OP_JUMP, .OP_JUMP_IF_FALSE => {
                return try self.jumpInstruction(@tagName(instruction), 1, chunk, offset);
            },
            .OP_LOOP => {
                return try self.jumpInstruction(@tagName(instruction), -1, chunk, offset);
            },
            .OP_CLOSURE => {
                const constant = chunk.code.items[offset + 1];

                try self.writer.print(
                    "{s:<16} {d:0>4} ",
                    .{ @tagName(instruction), constant },
                );

                try ValueType.printValue(
                    self.writer,
                    chunk.constants.items[constant],
                );

                try self.writer.writeByte('\n');

                const function = ValueType.asFunction(
                    chunk.constants.items[constant],
                );

                for (0..function.upvalue_count) |i| {
                    const upvalue_offset = offset + 2 + (i * 2);

                    const is_local = chunk.code.items[upvalue_offset] == 1;
                    const index = chunk.code.items[upvalue_offset + 1];

                    try self.writer.print(
                        "{d:0>4}      |                     {s} {d}\n",
                        .{
                            upvalue_offset,
                            if (is_local) "local" else "upvalue",
                            index,
                        },
                    );
                }

                return offset + 2 + (2 * function.upvalue_count);
            },
            .OP_INVOKE, .OP_SUPER_INVOKE => {
                return self.invokeInstruction(@tagName(instruction), chunk, offset);
            },
        }
    }

    fn simpleInstruction(self: *Disassembler, name: []const u8, offset: usize) !usize {
        try self.writer.print("{s} \n", .{name});
        return offset + 1;
    }

    fn byteInstruction(self: *Disassembler, name: []const u8, chunk: ChunkType.Chunk, offset: usize) !usize {
        const slot = chunk.code.items[offset + 1];
        try self.writer.print("{s:<16} {d:0>4}\n", .{ name, slot });
        return offset + 2;
    }

    fn jumpInstruction(self: *Disassembler, name: []const u8, sign: i32, chunk: ChunkType.Chunk, offset: usize) !usize {
        const high = chunk.code.items[offset + 1];
        const low = chunk.code.items[offset + 2];

        const jump = (@as(u16, high) << 8) | low;

        const destination: i64 =
            @as(i64, @intCast(offset)) +
            3 +
            @as(i64, sign) * @as(i64, jump);

        try self.writer.print("{s:<16} {d:0>4} -> {d}\n", .{ name, offset, destination });

        return offset + 3;
    }

    fn constantInstruction(self: *Disassembler, chunk: ChunkType.Chunk, name: []const u8, offset: usize) !usize {
        const constant: u8 = chunk.code.items[offset + 1];
        try self.writer.print("{s:<16} {d:0>4} '", .{ name, constant });
        try ValueType.printValue(self.writer, chunk.constants.items[constant]);
        try self.writer.writeAll("'\n");
        return offset + 2;
    }

    fn invokeInstruction(self: *Disassembler, name: []const u8, chunk: ChunkType.Chunk, offset: usize) !usize {
        const constant = chunk.code.items[offset + 1];
        const arg_count = chunk.code.items[offset + 2];

        try self.writer.print("{s:<16} ({d} args) {d:0>4} '", .{ name, arg_count, constant });

        try ValueType.printValue(self.writer, chunk.constants.items[constant]);
        try self.writer.writeAll("'\n");
        return offset + 3;
    }
};
