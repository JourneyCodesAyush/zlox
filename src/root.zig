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
