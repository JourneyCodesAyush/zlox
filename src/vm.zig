const std = @import("std");
const ChunkType = @import("chunk.zig");
const CompilerType = @import("compiler.zig");
const ScannerType = @import("scanner.zig");
const DebugType = @import("debug.zig");
const ValueType = @import("value.zig");
const ObjectType = @import("object.zig");

const HeapType = @import("heap.zig");
const natives = @import("natives.zig");
const InterpretError = @import("errors.zig").InterpretError;

const DEBUG_TRACE_EXECUTION = @import("common.zig").DEBUG_TRACE_EXECUTION;

const FRAMES_MAX = 64;
const STACK_MAX = FRAMES_MAX * 256;

const CallFrame = struct {
    closure: *ObjectType.ObjClosure,

    /// index into function.chunk.code.items
    ip: usize,

    /// stack index of this frame's slot 0
    slots: usize,
};

pub const VirtualMachine = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    stderr_writer: *std.Io.Writer,
    heap: HeapType.Heap,

    frames: [FRAMES_MAX]CallFrame = undefined,
    frame_count: usize = 0,

    stack: [STACK_MAX]ValueType.Value = undefined,
    stack_top: usize = 0,

    init_string: ?*ObjectType.ObjString = null,
    open_upvalues: ?*ObjectType.ObjUpvalue = null,

    pub fn init(io: std.Io, allocator: std.mem.Allocator, writer: *std.Io.Writer, stderr_writer: *std.Io.Writer) error{OutOfMemory}!VirtualMachine {
        var vm: VirtualMachine = .{
            .io = io,
            .allocator = allocator,
            .writer = writer,
            .stderr_writer = stderr_writer,
            .heap = .init(allocator),
        };

        try vm.defineNative("clock", 0, natives.clock);
        vm.init_string = try vm.heap.copyString("init");
        errdefer vm.deinit();

        return vm;
    }

    pub fn deinit(self: *VirtualMachine) void {
        self.heap.deinit();
    }

    pub fn interpret(self: *VirtualMachine, source: []const u8) InterpretError!void {
        const scanner = ScannerType.Scanner.init(source);

        var compiler = CompilerType.Compiler.init(
            self.allocator,
            self.stderr_writer,
            scanner,
            &self.heap,
        );

        const function = try compiler.compile() orelse return InterpretError.CompileError;

        self.resetStack();

        // Temporarily root the function while allocating its closure
        self.push(ValueType.objVal(&function.obj));
        const closure = try self.heap.newClosure(function);

        _ = self.pop();
        self.push(ValueType.objVal(&closure.obj));
        if (!try self.call(closure, 0))
            return InterpretError.RuntimeError;

        try self.run();
    }

    pub fn defineNative(self: *VirtualMachine, name: []const u8, arity: u8, function: ObjectType.NativeFn) !void {
        // TODO(GC): the name and native must be rooted while both are allocated.
        const name_string = try self.heap.copyString(name);
        const native = try self.heap.newNative(function, arity);
        try self.heap.defineGlobal(name_string, ValueType.objVal(&native.obj));
    }

    fn collectGarbage(self: *VirtualMachine) void {
        self.markRoots();
        self.heap.collect();
    }

    fn markRoots(self: *VirtualMachine) void {
        for (0..self.stack_top) |i| {
            self.heap.markValue(self.stack[i]);
        }

        for (0..self.frame_count) |i| {
            self.heap.markObject(&self.frames[i].closure.obj);
        }

        if (self.init_string) |init_string| {
            self.heap.markObject(&init_string.obj);
        }
        var upvalue = self.open_upvalues;
        while (upvalue) |uv| : (upvalue = uv.next) {
            self.heap.markObject(&uv.obj);
        }
    }

    fn run(self: *VirtualMachine) InterpretError!void {
        while (true) {
            if (self.heap.should_collect) {
                self.collectGarbage();
            }

            if (comptime DEBUG_TRACE_EXECUTION) {
                try self.stderr_writer.print("          ", .{});
                for (0..self.stack_top) |i| {
                    try self.stderr_writer.print("[ ", .{});
                    try ValueType.printValue(self.stderr_writer, self.stack[i]);
                    try self.stderr_writer.print(" ]", .{});
                }
                try self.stderr_writer.writeByte('\n');

                var disassembler = DebugType.Disassembler.init(self.stderr_writer);
                const frame = self.currentFrame();
                _ = try disassembler.disassembleInstruction(
                    frame.closure.function.chunk,
                    frame.ip,
                );
            }

            const instruction: ChunkType.OpCode = @fromBackingInt(@intCast(self.readByte()));
            switch (instruction) {
                .OP_CONSTANT => {
                    const value: ValueType.Value = self.readConstant();
                    self.push(value);
                },
                .OP_NIL => {
                    self.push(ValueType.nil_val);
                },
                .OP_TRUE => {
                    self.push(ValueType.boolVal(true));
                },
                .OP_FALSE => {
                    self.push(ValueType.boolVal(false));
                },
                .OP_POP => {
                    _ = self.pop();
                },
                .OP_GET_LOCAL => {
                    const slot = self.readByte();
                    self.push(self.stack[self.currentFrame().slots + slot]);
                },
                .OP_SET_LOCAL => {
                    const slot = self.readByte();
                    self.stack[self.currentFrame().slots + slot] = self.peek(0);
                },
                .OP_GET_GLOBAL => {
                    const name = readString(self.readConstant());

                    const value = (self.heap.getGlobal(name)) orelse {
                        try self.runtimeError("Undefined variable '{s}'.", .{name.chars});
                        return InterpretError.RuntimeError;
                    };

                    self.push(value);
                },
                .OP_DEFINE_GLOBAL => {
                    const name = readString(self.readConstant());
                    try self.heap.defineGlobal(name, self.peek(0));
                    _ = self.pop();
                },
                .OP_SET_GLOBAL => {
                    const name = readString(self.readConstant());
                    if (!try self.heap.setGlobal(name, self.peek(0))) {
                        try self.runtimeError("Undefined variable '{s}'.", .{name.chars});
                        return InterpretError.RuntimeError;
                    }
                },
                .OP_GET_UPVALUE => {
                    const slot = self.readByte();
                    const frame = self.currentFrame();
                    const upvalue = frame.closure.upvalues[slot] orelse unreachable;

                    const value = switch (upvalue.state) {
                        .open => |index| self.stack[index],
                        .closed => |v| v,
                    };
                    self.push(value);
                },
                .OP_SET_UPVALUE => {
                    const slot = self.readByte();
                    const frame = self.currentFrame();

                    const upvalue = frame.closure.upvalues[slot] orelse unreachable;

                    switch (upvalue.state) {
                        .open => |index| self.stack[index] = self.peek(0),
                        .closed => |*v| v.* = self.peek(0),
                    }
                },
                .OP_GET_PROPERTY => {
                    if (!ValueType.isInstance(self.peek(0))) {
                        try self.runtimeError("Only instances have properties.", .{});
                        return InterpretError.RuntimeError;
                    }

                    const instance = ValueType.asInstance(self.peek(0));
                    const name = readString(self.readConstant());

                    const val = instance.fields.getPtr(name);
                    if (val) |value| {
                        _ = self.pop(); // instance
                        self.push(value.*);
                    } else if (!try self.bindMethod(instance.class, name)) {
                        return InterpretError.RuntimeError;
                    }
                },
                .OP_SET_PROPERTY => {
                    if (!ValueType.isInstance(self.peek(1))) {
                        try self.runtimeError("Only instances have fields.", .{});
                        return InterpretError.RuntimeError;
                    }

                    const instance = ValueType.asInstance(self.peek(1));
                    instance.fields.put(self.heap.allocator, readString(self.readConstant()), self.peek(0)) catch {
                        // TODO(GC): handle this from heap
                        // No dangling allocators here and there
                        @panic("Error allocating memory to instance field.");
                    };

                    const value = self.pop();
                    _ = self.pop();
                    self.push(value);
                },
                .OP_GET_SUPER => {
                    const name = readString(self.readConstant());
                    const superclass = ValueType.asClass(self.pop());

                    if (!try self.bindMethod(superclass, name)) {
                        return InterpretError.RuntimeError;
                    }
                },
                .OP_EQUAL => {
                    const a = self.pop();
                    const b = self.pop();
                    self.push(ValueType.boolVal(ValueType.valuesEqual(a, b)));
                },
                .OP_GREATER => {
                    try self.binaryOp(.greater);
                },
                .OP_LESS => {
                    try self.binaryOp(.less);
                },
                .OP_ADD => {
                    if (ValueType.isString(self.peek(0)) and ValueType.isString(self.peek(1))) {
                        try self.concatenate();
                    } else if (ValueType.isNumber(self.peek(0)) and ValueType.isNumber(self.peek(1))) {
                        try self.binaryOp(.add);
                    } else {
                        try self.runtimeError("Operands must be two numbers or two strings.", .{});
                        return InterpretError.RuntimeError;
                    }
                },
                .OP_SUBTRACT => {
                    try self.binaryOp(.subtract);
                },
                .OP_MULTIPLY => {
                    try self.binaryOp(.multiply);
                },
                .OP_DIVIDE => {
                    try self.binaryOp(.divide);
                },
                .OP_NOT => {
                    self.push(ValueType.boolVal(isFalsey(self.pop())));
                },
                .OP_NEGATE => {
                    if (!ValueType.isNumber(self.peek(0))) {
                        try self.runtimeError("Operand must be a number.", .{});
                        return InterpretError.RuntimeError;
                    }
                    self.push(ValueType.numberVal(-ValueType.asNumber(self.pop())));
                },
                .OP_PRINT => {
                    try ValueType.printValue(self.writer, self.pop());
                    try self.writer.writeByte('\n');
                },
                .OP_JUMP => {
                    const offset = self.readShort();
                    self.currentFrame().ip += offset;
                },
                .OP_JUMP_IF_FALSE => {
                    const offset = self.readShort();
                    if (isFalsey(self.peek(0))) {
                        self.currentFrame().ip += offset;
                    }
                },
                .OP_LOOP => {
                    const offset = self.readShort();
                    self.currentFrame().ip -= offset;
                },
                .OP_CALL => {
                    const arg_count = self.readByte();
                    if (!try self.callValue(self.peek(arg_count), arg_count)) return InterpretError.RuntimeError;
                },
                .OP_INVOKE => {
                    const method = readString(self.readConstant());
                    const arg_count = self.readByte();
                    if (!try self.invoke(method, arg_count)) {
                        return InterpretError.RuntimeError;
                    }
                },
                .OP_SUPER_INVOKE => {
                    const method = readString(self.readConstant());
                    const arg_count = self.readByte();
                    const superclass = ValueType.asClass(self.pop());
                    if (!try self.invokeFromClass(superclass, method, arg_count)) {
                        return InterpretError.RuntimeError;
                    }
                },
                .OP_CLOSURE => {
                    const function = ValueType.asFunction(self.readConstant());
                    const closure = try self.heap.newClosure(function);
                    self.push(ValueType.objVal(&closure.obj));

                    const frame = self.currentFrame();
                    for (0..closure.upvalues.len) |i| {
                        const is_local = self.readByte();
                        const index = self.readByte();
                        if (is_local == 1) {
                            closure.upvalues[i] =
                                try self.captureUpvalue(frame.slots + index);
                        } else {
                            closure.upvalues[i] = frame.closure.upvalues[index];
                        }
                    }
                },
                .OP_CLOSE_UPVALUE => {
                    self.closeUpvalues(self.stack_top - 1);
                    _ = self.pop();
                },
                .OP_RETURN => {
                    const result = self.pop();
                    const slots = self.currentFrame().slots;

                    self.closeUpvalues(slots);

                    self.frame_count -= 1;

                    if (self.frame_count == 0) {
                        _ = self.pop();
                        return;
                    }
                    self.stack_top = slots;
                    self.push(result);
                },
                .OP_CLASS => {
                    const class = try self.heap.newClass(readString(self.readConstant()));
                    self.push(ValueType.objVal(&class.obj));
                },
                .OP_INHERIT => {
                    const superclass = self.peek(1);
                    if (!ValueType.isClass(superclass)) {
                        try self.runtimeError("Superclass must be a class.", .{});
                        return InterpretError.RuntimeError;
                    }
                    const subclass = ValueType.asClass(self.peek(0));
                    subclass.methods = try ValueType.asClass(superclass).methods.clone(self.heap.allocator);
                    _ = self.pop();
                },
                .OP_METHOD => {
                    try self.defineMethod(readString(self.readConstant()));
                },
            }
        }
    }

    fn invoke(self: *VirtualMachine, name: *ObjectType.ObjString, arg_count: u8) !bool {
        const receiver = self.peek(arg_count);

        if (!ValueType.isInstance(receiver)) {
            try self.runtimeError("Only instances have methods.", .{});
            return false;
        }

        const instance = ValueType.asInstance(receiver);

        if (instance.fields.get(name)) |value| {
            self.stack[self.stack_top - arg_count - 1] = value;
            return try self.callValue(value, arg_count);
        }

        return try self.invokeFromClass(instance.class, name, arg_count);
    }

    fn invokeFromClass(self: *VirtualMachine, class: *ObjectType.ObjClass, name: *ObjectType.ObjString, arg_count: u8) !bool {
        const method = class.methods.getPtr(name);
        if (method) |method_to_invoke| {
            return try self.call(ValueType.asClosure(method_to_invoke.*), arg_count);
        }

        try self.runtimeError("Undefined property '{s}'.", .{name.chars});
        return false;
    }

    fn defineMethod(self: *VirtualMachine, name: *ObjectType.ObjString) !void {
        const method = self.peek(0);
        const class = ValueType.asClass(self.peek(1));
        try class.methods.put(self.heap.allocator, name, method);
        _ = self.pop();
    }

    fn bindMethod(self: *VirtualMachine, class: *ObjectType.ObjClass, name: *ObjectType.ObjString) !bool {
        const method = class.methods.getPtr(name) orelse {
            try self.runtimeError("Undefined property '{s}'.", .{name.chars});
            return false;
        };

        const bound = try self.heap.newBoundMethod(self.peek(0), ValueType.asClosure(method.*));

        _ = self.pop();
        self.push(ValueType.objVal(&bound.obj));
        return true;
    }

    fn callValue(self: *VirtualMachine, callee: ValueType.Value, arg_count: u8) !bool {
        if (ValueType.isObj(callee)) {
            switch (ValueType.objType(callee)) {
                .OBJ_BOUND_METHOD => {
                    const bound = ValueType.asBoundMethod(callee);
                    self.stack[self.stack_top - arg_count - 1] = bound.receiver;
                    return self.call(bound.method, arg_count);
                },
                .OBJ_CLASS => {
                    const class = ValueType.asClass(callee);
                    const instance = try self.heap.newInstance(class);
                    self.stack[self.stack_top - arg_count - 1] = ValueType.objVal(&instance.obj);

                    const initializer = class.methods.getPtr(self.init_string.?);
                    if (initializer) |init_method| {
                        return try self.call(ValueType.asClosure(init_method.*), arg_count);
                    } else if (arg_count != 0) {
                        try self.runtimeError("Expected {d} arguments but got {d}.", .{ 0, arg_count });
                        return false;
                    }

                    return true;
                },
                // Only closures are callable: no bare `.OBJ_FUNCTION` reaches the VM
                .OBJ_CLOSURE => {
                    return try self.call(ValueType.asClosure(callee), arg_count);
                },
                .OBJ_NATIVE => {
                    const native = ValueType.asNative(callee);
                    if (arg_count != native.arity) {
                        try self.runtimeError("Expected {d} arguments but got {d}.", .{ native.arity, arg_count });
                        return false;
                    }

                    const result = native.function(self.io, self.stack[self.stack_top - arg_count .. self.stack_top]);
                    self.stack_top -= arg_count + 1;
                    self.push(result);
                    return true;
                },
                // Non-callable object type
                else => {},
            }
        }
        try self.runtimeError("Can only call functions and classes.", .{});
        return false;
    }

    fn call(self: *VirtualMachine, closure: *ObjectType.ObjClosure, arg_count: u8) !bool {
        if (arg_count != closure.function.arity) {
            try self.runtimeError("Expected {d} arguments but got {d}.", .{ closure.function.arity, arg_count });
            return false;
        }

        if (self.frame_count == FRAMES_MAX) {
            try self.runtimeError("Stack overflow.", .{});
            return false;
        }

        self.frames[self.frame_count] = .{
            .closure = closure,
            .ip = 0,
            .slots = self.stack_top - arg_count - 1,
        };
        self.frame_count += 1;
        return true;
    }

    fn captureUpvalue(self: *VirtualMachine, slot: usize) !*ObjectType.ObjUpvalue {
        var previous: ?*ObjectType.ObjUpvalue = null;
        var current = self.open_upvalues;

        // Find the correct position in the sorted list.
        while (current) |upvalue| {
            const location = switch (upvalue.state) {
                .open => |index| index,
                .closed => unreachable, // unless closed upvalues are implemented
            };

            if (location <= slot) break;

            previous = upvalue;
            current = upvalue.next;
        }

        // Reuse an existing upvalue if it captures this slot.
        if (current) |upvalue| {
            if (upvalue.state.open == slot) {
                return upvalue;
            }
        }

        // Create a new upvalue.
        const created = try self.heap.newUpvalue(slot);
        created.next = current;

        // Insert into the linked list.
        if (previous) |prev| {
            prev.next = created;
        } else {
            self.open_upvalues = created;
        }

        return created;
    }

    fn closeUpvalues(self: *VirtualMachine, last: usize) void {
        while (self.open_upvalues) |upvalue| {
            const index = upvalue.state.open;
            if (index < last) {
                break;
            }

            upvalue.state = .{ .closed = self.stack[index] };
            self.open_upvalues = upvalue.next;
            upvalue.next = null;
        }
    }

    fn concatenate(self: *VirtualMachine) !void {
        const b = ValueType.asString(self.pop());
        const a = ValueType.asString(self.pop());

        const total = a.chars.len + b.chars.len;
        const buf = try self.allocator.alloc(u8, total);
        errdefer self.allocator.free(buf);

        @memcpy(buf[0..a.chars.len], a.chars);
        @memcpy(buf[a.chars.len..], b.chars);

        const result = try self.heap.takeString(buf);
        self.push(ValueType.objVal(&result.obj));
    }

    fn readString(value: ValueType.Value) *ObjectType.ObjString {
        return ValueType.asString(value);
    }

    fn readShort(self: *VirtualMachine) u16 {
        const frame = self.currentFrame();
        const code = frame.closure.function.chunk.code.items;

        const high = code[frame.ip];
        const low = code[frame.ip + 1];

        frame.ip += 2;
        return (@as(u16, high) << 8 | @as(u16, low));
    }

    fn isFalsey(value: ValueType.Value) bool {
        return ValueType.isNil(value) or (ValueType.isBool(value) and !ValueType.asBool(value));
    }

    fn peek(self: *VirtualMachine, distance: usize) ValueType.Value {
        std.debug.assert(self.stack_top > distance);
        return self.stack[self.stack_top - 1 - distance];
    }

    fn runtimeError(self: *VirtualMachine, comptime fmt: []const u8, args: anytype) !void {
        try self.stderr_writer.print(fmt, args);
        try self.stderr_writer.writeByte('\n');

        var i = self.frame_count;
        while (i > 0) {
            i -= 1;
            const frame = &self.frames[i];
            const function = frame.closure.function;
            const line = function.chunk.lines.items[frame.ip - 1];

            try self.stderr_writer.print("[line {d}] in ", .{line});
            if (function.name) |name| {
                try self.stderr_writer.print("{s}()\n", .{name.chars});
            } else {
                try self.stderr_writer.writeAll("script\n");
            }
        }

        self.resetStack();
    }

    fn resetStack(self: *VirtualMachine) void {
        self.stack_top = 0;
        self.frame_count = 0;
        self.open_upvalues = null;
    }

    fn currentFrame(self: *VirtualMachine) *CallFrame {
        return &self.frames[self.frame_count - 1];
    }

    /// Read `byte` from chunk and increment ip
    fn readByte(self: *VirtualMachine) u8 {
        const frame = self.currentFrame();
        const byte = frame.closure.function.chunk.code.items[frame.ip];
        frame.ip += 1;
        return byte;
    }

    /// Read constant from chunk's `constants`  array
    fn readConstant(self: *VirtualMachine) ValueType.Value {
        const constant_index = self.readByte();
        return self.currentFrame().closure.function.chunk.constants.items[constant_index];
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

    fn binaryOp(self: *VirtualMachine, comptime op: enum { add, subtract, multiply, divide, greater, less }) InterpretError!void {
        if (!ValueType.isNumber(self.peek(0)) or !ValueType.isNumber(self.peek(1))) {
            try self.runtimeError("Operands must be numbers.", .{});
            return InterpretError.RuntimeError;
        }

        const b = ValueType.asNumber(self.pop());
        const a = ValueType.asNumber(self.pop());

        self.push(switch (op) {
            .add => ValueType.numberVal(a + b),
            .subtract => ValueType.numberVal(a - b),
            .multiply => ValueType.numberVal(a * b),
            .divide => ValueType.numberVal(a / b),
            .greater => ValueType.boolVal(a > b),
            .less => ValueType.boolVal(a < b),
        });
    }
};
