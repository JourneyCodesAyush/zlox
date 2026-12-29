const std = @import("std");
const Io = std.Io;
const VMType = @import("vm.zig");

const InterpretError = @import("errors.zig").InterpretError;

const natives = @import("natives.zig");

const exit_usage: u8 = 64;
const exit_compile_error: u8 = 65;
const exit_runtime_error: u8 = 70;
const exit_out_of_memory: u8 = 71;
const exit_io_error: u8 = 74;

fn exitCodeFor(err: InterpretError) u8 {
    return switch (err) {
        error.CompileError => exit_compile_error,
        error.RuntimeError => exit_runtime_error,
        error.OutOfMemory => exit_out_of_memory,
        error.WriteFailed => exit_io_error,
    };
}

/// Loads Lox source code from a file
fn runFromFile(
    io: Io,
    allocator: std.mem.Allocator,
    filename: []const u8,
) ![]u8 {
    if (!std.mem.endsWith(u8, filename, ".lox")) {
        return error.InvalidFileExtension;
    }

    const file = try Io.Dir.cwd().openFile(
        io,
        filename,
        .{ .mode = .read_only },
    );
    defer file.close(io);

    var buffer: [4096]u8 = undefined;
    var file_reader = file.reader(io, &buffer);

    var accumulator: Io.Writer.Allocating = .init(allocator);
    errdefer accumulator.deinit();

    _ = try file_reader.interface.streamRemaining(&accumulator.writer);

    return accumulator.toOwnedSlice();
}

fn runFile(
    vm: *VMType.VirtualMachine,
    io: Io,
    allocator: std.mem.Allocator,
    stderr_writer: *Io.Writer,
    filename: []const u8,
) u8 {
    const source = runFromFile(io, allocator, filename) catch |err| {
        stderr_writer.print("Could not read \"{s}\": {s}\n", .{ filename, @errorName(err) }) catch {};
        return exit_io_error;
    };
    defer allocator.free(source);

    vm.interpret(source) catch |err| {
        if (err == error.OutOfMemory) {
            stderr_writer.writeAll("zlox: out of memory\n") catch {};
        }
        return exitCodeFor(err);
    };
    return 0;
}

/// Starts an interactive REPL for executing Lox source code.
fn runRepl(vm: *VMType.VirtualMachine, writer: *Io.Writer, stderr_writer: *Io.Writer, reader: *Io.Reader) !void {
    while (true) {
        try writer.writeAll("> ");
        const line = (try reader.takeDelimiter('\n')) orelse {
            try writer.writeAll("\n");
            return;
        };

        const trimmed = std.mem.trim(u8, line, "\r\n");

        if (std.mem.eql(u8, trimmed, "q") or
            std.mem.eql(u8, trimmed, "quit") or
            std.mem.eql(u8, trimmed, "exit"))
        {
            try stderr_writer.print("Exiting zlox REPL...\n", .{});
            return;
        }

        if (trimmed.len == 0) continue;

        vm.interpret(trimmed) catch |err| switch (err) {
            error.CompileError, error.RuntimeError => {},
            else => return err,
        };
    }
}

pub fn main(init: std.process.Init) !u8 {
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

    // Stdin.
    var stdin_buffer: [1024]u8 = undefined;
    var stdin_file_reader: Io.File.Reader =
        .init(.stdin(), io, &stdin_buffer);
    const stdin_reader = &stdin_file_reader.interface;

    // Stderr.
    var stderr_buffer: [1024]u8 = undefined;
    var stderr_file_writer: Io.File.Writer =
        .init(.stderr(), io, &stderr_buffer);
    const stderr_writer = &stderr_file_writer.interface;
    defer stderr_writer.flush() catch {};

    // Arguments
    const args = try init.minimal.args.toSlice(arena);

    // args[0] is the executable name.
    const user_args = args[1..];

    // Initialize VM.
    var vm = VMType.VirtualMachine.init(io, arena, stdout_writer, stderr_writer);
    defer vm.deinit();

    try vm.defineNative("clock", 0, natives.clock);
    vm.init_string = try vm.heap.copyString("init");

    switch (user_args.len) {
        0 => {
            try runRepl(&vm, stdout_writer, stderr_writer, stdin_reader);
            return 0;
        },

        1 => return runFile(&vm, io, arena, stderr_writer, user_args[0]),

        else => {
            try stderr_writer.writeAll("Usage: zlox [path]\n");
            return exit_usage;
        },
    }
}
