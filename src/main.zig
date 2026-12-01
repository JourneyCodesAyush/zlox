const std = @import("std");
const Io = std.Io;
const ChunkType = @import("chunk.zig");
const DebugType = @import("debug.zig");
const VMType = @import("vm.zig");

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

    // 1.2 + 3.4
    const constant_a = try chunk.addConstant(arena, 1.2);
    const constant_b = try chunk.addConstant(arena, 3.4);

    try chunk.write(arena, @backingInt(ChunkType.OpCode.OP_CONSTANT), 123);
    try chunk.write(arena, @intCast(constant_a), 123);

    try chunk.write(arena, @backingInt(ChunkType.OpCode.OP_CONSTANT), 123);
    try chunk.write(arena, @intCast(constant_b), 123);

    try chunk.write(arena, @backingInt(ChunkType.OpCode.OP_ADD), 123);
    try chunk.write(arena, @backingInt(ChunkType.OpCode.OP_RETURN), 123);

    var disassembler: DebugType.Disassembler = .init(stdout_writer);
    try disassembler.disassembleChunk(chunk, "test chunk");

    var vm = VMType.VirtualMachine.init(arena, stdout_writer);
    defer vm.deinit();

    const result = try vm.interpret(&chunk);

    switch (result) {
        .INTERPRET_OK => {},
        .INTERPRET_COMPILE_ERROR => {},
        .INTERPRET_RUNTIME_ERROR => {},
    }
}
