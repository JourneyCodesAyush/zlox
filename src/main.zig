const std = @import("std");
const Io = std.Io;
const ChunkType = @import("chunk.zig");

const DebugType = @import("debug.zig");

pub fn main(init: std.process.Init) !void {

    // This is appropriate for anything that lives as long as the process.
    const arena: std.mem.Allocator = init.arena.allocator();

    // Accessing command line arguments:
    // const args = try init.minimal.args.toSlice(arena);

    // In order to do I/O operations need an `Io` instance.
    const io = init.io;

    // Stdout is for the actual output of your application, for example if you
    // are implementing gzip, then only the compressed bytes should be sent to
    // stdout, not any debugging messages.
    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout_writer = &stdout_file_writer.interface;

    defer stdout_writer.flush() catch {}; // Don't forget to flush!

    var chunk: ChunkType.Chunk = .init();
    defer chunk.deinit(arena);

    try chunk.write(arena, @backingInt(ChunkType.OpCode.OP_RETURN), 123);

    const constant: usize = try chunk.addConstant(arena, 1.2);
    try chunk.write(arena, @backingInt(ChunkType.OpCode.OP_CONSTANT), 123);
    try chunk.write(arena, @intCast(constant), 123);

    var disassembler: DebugType.Disassembler = .init(stdout_writer);
    try disassembler.disassembleChunk(chunk, "test chunk");
}
