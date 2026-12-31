//! zlox: a Lox bytecode interpreter.
const std = @import("std");
const VirtualMachine = @import("vm.zig").VirtualMachine;
const errors = @import("errors.zig");

pub const InterpretError = errors.InterpretError;
pub const HostError = errors.HostError;

pub const LoxVm = struct {
    vm: *VirtualMachine,

    /// The writers must outlive the LoxVm. The caller flushes them.
    pub fn init(
        io: std.Io,
        allocator: std.mem.Allocator,
        out: *std.Io.Writer,
        err_out: *std.Io.Writer,
    ) error{OutOfMemory}!LoxVm {
        const vm = try allocator.create(VirtualMachine);
        errdefer allocator.destroy(vm);
        vm.* = try VirtualMachine.init(io, allocator, out, err_out);
        return .{ .vm = vm };
    }

    pub fn deinit(self: *LoxVm) void {
        const allocator = self.vm.allocator;
        self.vm.deinit();
        allocator.destroy(self.vm);
        self.* = undefined;
    }

    /// Globals persist between calls, including after a failed one.
    pub fn interpret(self: *LoxVm, source: []const u8) InterpretError!void {
        return self.vm.interpret(source);
    }
};

test {
    _ = @import("heap.zig");
    _ = @import("scanner.zig");
}

test "interpret reuses the VM after a compile error" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var err_out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer err_out.deinit();

    var lox = try LoxVm.init(std.testing.io, std.testing.allocator, &out.writer, &err_out.writer);
    defer lox.deinit();

    try lox.interpret("var a = 1;");
    try std.testing.expectError(error.CompileError, lox.interpret("var = 2;"));
    try lox.interpret("print a + 2;");

    try std.testing.expectEqualStrings("3\n", out.written());
}

test "escaped closure keeps its value after a runtime error" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var err_out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer err_out.deinit();

    var lox = try LoxVm.init(std.testing.io, std.testing.allocator, &out.writer, &err_out.writer);
    defer lox.deinit();

    try lox.interpret("var f;");
    try std.testing.expectError(error.RuntimeError, lox.interpret(
        \\fun outer() { var x = "old"; fun g() { print x; } f = g; boom(); }
        \\outer();
    ));
    try lox.interpret("{ var a = \"new\"; var b = \"new\"; f(); }");

    try std.testing.expectEqualStrings("old\n", out.written());
}
