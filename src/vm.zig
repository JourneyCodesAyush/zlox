const std = @import("std");
const ChunkType = @import("chunk.zig");
const DebugType = @import("debug.zig");
const ValueType = @import("value.zig");

const DEBUG_TRACE_EXECUTION: bool = true;

pub const InterpretResult = enum {
    INTERPRET_OK,
    INTERPRET_COMPILE_ERROR,
    INTERPRET_RUNTIME_ERROR,
};

pub const VirtualMachine = struct {
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,

    chunk: ?*ChunkType.Chunk = null,
    ip: usize = 0,

    stack: [256]ValueType.Value = undefined,
    stack_top: usize = 0,

    pub fn init(allocator: std.mem.Allocator, writer: *std.Io.Writer) VirtualMachine {
        return .{
            .allocator = allocator,
            .writer = writer,
        };
    }

    pub fn deinit(self: *VirtualMachine) void {
        _ = self;
    }

    pub fn interpret(self: *VirtualMachine, chunk: *ChunkType.Chunk) !InterpretResult {
        self.chunk = chunk;
        self.ip = 0;

        return self.run();
    }

    fn run(self: *VirtualMachine) !InterpretResult {
        while (true) {
            if (comptime DEBUG_TRACE_EXECUTION) {
                try self.writer.print("          ", .{});
                for (0..self.stack_top) |i| {
                    try self.writer.print("[ ", .{});
                    try ValueType.printValue(self.writer, self.stack[i]);
                    try self.writer.print(" ]", .{});
                }
                try self.writer.writeByte('\n');

                var disassembler = DebugType.Disassembler.init(self.writer);

                _ = try disassembler.disassembleInstruction(
                    self.chunk.?.*,
                    self.ip,
                );
            }

            const instruction = self.readByte();
            switch (instruction) {
                @backingInt(ChunkType.OpCode.OP_CONSTANT) => {
                    const value: ValueType.Value = self.readConstant();
                    self.push(value);
                },
                @backingInt(ChunkType.OpCode.OP_ADD) => {
                    self.binaryOp(.add);
                },
                @backingInt(ChunkType.OpCode.OP_SUBTRACT) => {
                    self.binaryOp(.subtract);
                },
                @backingInt(ChunkType.OpCode.OP_MULTIPLY) => {
                    self.binaryOp(.multiply);
                },
                @backingInt(ChunkType.OpCode.OP_DIVIDE) => {
                    self.binaryOp(.divide);
                },
                @backingInt(ChunkType.OpCode.OP_NEGATE) => {
                    self.push(-self.pop());
                },
                @backingInt(ChunkType.OpCode.OP_RETURN) => {
                    try ValueType.printValue(self.writer, self.pop());
                    return .INTERPRET_OK;
                },
                else => {},
            }
        }
    }

    /// Read `byte` from chunk and increment ip
    fn readByte(self: *VirtualMachine) u8 {
        const byte = self.chunk.?.code.items[self.ip];
        self.ip += 1;
        return byte;
    }

    /// Read constant from chunk's `constants`  array
    fn readConstant(self: *VirtualMachine) ValueType.Value {
        const constant_index = self.readByte();
        return self.chunk.?.constants.items[constant_index];
    }

    /// Push element to the VM's `stack`
    fn push(self: *VirtualMachine, value: ValueType.Value) void {
        self.stack[self.stack_top] = value;
        self.stack_top += 1;
    }

    /// Pop element from the VM's `stack`
    fn pop(self: *VirtualMachine) ValueType.Value {
        self.stack_top -= 1;
        return self.stack[self.stack_top];
    }

    fn binaryOp(self: *VirtualMachine, comptime op: enum { add, subtract, multiply, divide }) void {
        const b = self.pop();
        const a = self.pop();

        self.push(switch (op) {
            .add => a + b,
            .subtract => a - b,
            .multiply => a * b,
            .divide => a / b,
        });
    }
};
