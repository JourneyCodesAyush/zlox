const std = @import("std");
const ObjectType = @import("object.zig");
const ChunkType = @import("chunk.zig");
const ValueType = @import("value.zig");

const DEBUG_STRESS_GC = @import("common.zig").DEBUG_STRESS_GC;
const DEBUG_LOG_GC = @import("common.zig").DEBUG_LOG_GC;

const INITIAL_GC_THRESHOLD = 1024 * 1024;
const GC_HEAP_GROW_FACTOR = 2;

pub const Heap = struct {
    allocator: std.mem.Allocator,
    strings: std.StringHashMapUnmanaged(*ObjectType.ObjString) = .empty,
    globals: std.AutoHashMapUnmanaged(*ObjectType.ObjString, ValueType.Value) = .empty,
    objects: ?*ObjectType.Obj = null,

    /// Initially `0`
    bytes_allocated: usize = 0,

    /// Arbitrary value, same as in the book (`1 MB`)
    next_gc: usize = INITIAL_GC_THRESHOLD,
    should_collect: bool = false,

    /// Stays out of byte-accounting
    gray_stack: std.ArrayList(*ObjectType.Obj) = .empty,

    pub fn init(allocator: std.mem.Allocator) Heap {
        return .{
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Heap) void {
        var current = self.objects;
        while (current) |obj| {
            const next = obj.next;
            self.freeObject(obj);
            current = next;
        }
        self.objects = null;
        self.strings.deinit(self.allocator);
        self.globals.deinit(self.allocator);
        self.gray_stack.deinit(self.allocator);

        std.debug.assert(self.bytes_allocated == 0);
    }

    fn allocateObject(self: *Heap, comptime T: type, obj_type: ObjectType.ObjType) error{OutOfMemory}!*T {
        comptime {
            if (!@hasField(T, "obj")) @compileError(@typeName(T) ++ " needs an `obj: Obj` field");
        }
        const ptr = try self.allocator.create(T);
        ptr.obj = .{ .obj_type = obj_type, .is_marked = false, .next = self.objects };
        self.objects = &ptr.obj;

        self.trackAlloc(@sizeOf(T));

        if (comptime DEBUG_LOG_GC) {
            std.debug.print("{*} allocate {d} for {s}\n", .{ ptr, @sizeOf(T), @tagName(obj_type) });
        }

        return ptr;
    }

    /// Increases the heap's tracked allocated-byte count by `bytes`.
    fn trackAlloc(self: *Heap, bytes: usize) void {
        self.bytes_allocated += bytes;

        if (DEBUG_STRESS_GC or self.bytes_allocated > self.next_gc) {
            self.should_collect = true;
        }
    }

    /// Decreases the heap's tracked allocated-byte count by `bytes`.
    ///
    /// Asserts that the heap has enough tracked bytes to cover the deallocation
    fn trackFree(self: *Heap, bytes: usize) void {
        std.debug.assert(self.bytes_allocated >= bytes);
        self.bytes_allocated -= bytes;
    }

    pub fn newFunction(self: *Heap) !*ObjectType.ObjFunction {
        const function = try self.allocateObject(ObjectType.ObjFunction, .OBJ_FUNCTION);

        function.arity = 0;
        function.upvalue_count = 0;
        function.name = null;
        function.chunk = ChunkType.Chunk.init();

        return function;
    }

    pub fn newClosure(self: *Heap, function: *ObjectType.ObjFunction) !*ObjectType.ObjClosure {
        const upvalues = try self.allocator.alloc(?*ObjectType.ObjUpvalue, function.upvalue_count);
        errdefer self.allocator.free(upvalues);
        @memset(upvalues, null);

        const closure = try self.allocateObject(ObjectType.ObjClosure, .OBJ_CLOSURE);
        closure.function = function;
        closure.upvalues = upvalues;

        self.trackAlloc(upvalues.len * @sizeOf(?*ObjectType.ObjUpvalue));

        return closure;
    }

    pub fn newInstance(self: *Heap, class: *ObjectType.ObjClass) !*ObjectType.ObjInstance {
        const instance = try self.allocateObject(ObjectType.ObjInstance, .OBJ_INSTANCE);

        instance.class = class;
        instance.fields = .empty;
        return instance;
    }

    pub fn newNative(self: *Heap, native_function: ObjectType.NativeFn, arity: u8) !*ObjectType.ObjNative {
        const function = try self.allocateObject(ObjectType.ObjNative, .OBJ_NATIVE);

        function.arity = arity;
        function.function = native_function;
        return function;
    }

    pub fn newUpvalue(self: *Heap, slot: usize) !*ObjectType.ObjUpvalue {
        const upvalue = try self.allocateObject(ObjectType.ObjUpvalue, .OBJ_UPVALUE);
        upvalue.state = .{ .open = slot };
        upvalue.next = null;
        return upvalue;
    }

    pub fn newClass(self: *Heap, name: *ObjectType.ObjString) !*ObjectType.ObjClass {
        const class = try self.allocateObject(ObjectType.ObjClass, .OBJ_CLASS);
        class.name = name;
        class.methods = .empty;
        return class;
    }

    pub fn newBoundMethod(self: *Heap, receiver: ValueType.Value, method: *ObjectType.ObjClosure) !*ObjectType.ObjBoundMethod {
        const bound = try self.allocateObject(ObjectType.ObjBoundMethod, .OBJ_BOUND_METHOD);

        bound.receiver = receiver;
        bound.method = method;
        return bound;
    }

    pub fn copyString(self: *Heap, chars: []const u8) !*ObjectType.ObjString {
        const owned = try self.allocator.dupe(u8, chars);
        errdefer self.allocator.free(owned);
        return self.takeString(owned);
    }

    /// On success, `chars` may be freed (if it was already interned)
    /// Do NOT touch `chars` buffer if this operation was successful
    /// In case of error, caller still owns the `chars` buffer
    pub fn takeString(self: *Heap, chars: []u8) !*ObjectType.ObjString {
        if (self.strings.get(chars[0..])) |interned| {
            self.allocator.free(chars);
            return interned;
        }
        try self.strings.ensureUnusedCapacity(self.allocator, 1); // can fail, nothing consumed yet
        const s = try self.allocateObject(ObjectType.ObjString, .OBJ_STRING); // can fail, nothing consumed yet
        s.chars = chars;

        self.strings.putAssumeCapacity(s.chars, s); // can't fail now

        self.trackAlloc(s.chars.len);

        return s;
    }

    pub fn defineGlobal(
        self: *Heap,
        name: *ObjectType.ObjString,
        value: ValueType.Value,
    ) !void {
        try self.globals.put(self.allocator, name, value);
    }

    pub fn getGlobal(self: *Heap, name: *ObjectType.ObjString) ?ValueType.Value {
        return self.globals.get(name);
    }

    pub fn setGlobal(self: *Heap, name: *ObjectType.ObjString, value: ValueType.Value) !bool {
        if (!self.globals.contains(name)) {
            return false;
        }

        try self.globals.put(self.allocator, name, value);

        return true;
    }

    /// Frees every object that is not reachable.
    ///
    /// Contract: the caller has already marked all roots except globals
    /// (the VM marks the stack, frames and open upvalues first). Globals are
    /// marked here because the heap owns them.
    pub fn collect(self: *Heap) void {
        const before = self.bytes_allocated;
        if (comptime DEBUG_LOG_GC) {
            std.debug.print("-- GC begin\n", .{});
        }

        self.markGlobals();
        self.traceReferences();
        self.removeWhiteStrings();
        self.sweep();

        self.next_gc = @max(self.bytes_allocated * GC_HEAP_GROW_FACTOR, INITIAL_GC_THRESHOLD);
        self.should_collect = false;
        const after = self.bytes_allocated;

        if (comptime DEBUG_LOG_GC) {
            std.debug.print("-- GC end\n", .{});
            std.debug.print(
                "   collected {d} bytes (from {d} to {d}) next at {d}\n",
                .{ before - after, before, after, self.next_gc },
            );
        }
    }

    fn removeWhiteStrings(self: *Heap) void {
        var strings_to_remove: std.ArrayList(*ObjectType.ObjString) = .empty;
        defer strings_to_remove.deinit(self.allocator);

        var it = self.strings.iterator();
        while (it.next()) |entry| {
            if (!entry.value_ptr.*.obj.is_marked) {
                strings_to_remove.append(
                    self.allocator,
                    entry.value_ptr.*,
                ) catch {
                    @panic("out of memory during GC");
                };
            }
        }

        while (strings_to_remove.pop()) |objstring| {
            _ = self.strings.remove(objstring.chars);
        }
    }

    fn sweep(self: *Heap) void {
        var previous: ?*ObjectType.Obj = null;
        var object: ?*ObjectType.Obj = self.objects;

        while (object) |current| {
            if (current.is_marked) {
                current.is_marked = false;
                previous = current;
                object = current.next;
            } else {
                const unreached = current;
                object = current.next;

                if (previous) |prev| {
                    prev.next = object;
                } else {
                    self.objects = object;
                }
                self.freeObject(unreached);
            }
        }
    }

    pub fn traceReferences(self: *Heap) void {
        while (self.gray_stack.pop()) |object| {
            self.blackenObject(object);
        }
    }

    fn blackenObject(self: *Heap, obj: ?*ObjectType.Obj) void {
        const object = obj orelse return;

        if (comptime DEBUG_LOG_GC) {
            std.debug.print("{*} blacken {s}\n", .{ object, @tagName(object.obj_type) });
        }

        switch (object.obj_type) {
            .OBJ_BOUND_METHOD => {
                const bound: *ObjectType.ObjBoundMethod = @fieldParentPtr("obj", object);

                self.markValue(bound.receiver);
                self.markObject(&bound.method.obj);
            },
            .OBJ_CLASS => {
                const class: *ObjectType.ObjClass = @fieldParentPtr("obj", object);

                self.markObject(&class.name.obj);

                var it = class.methods.iterator();
                while (it.next()) |entry| {
                    self.markObject(&entry.key_ptr.*.obj);
                    self.markValue(entry.value_ptr.*);
                }
            },
            .OBJ_INSTANCE => {
                const s: *ObjectType.ObjInstance = @fieldParentPtr("obj", object);

                self.markObject(&s.class.obj);

                var it = s.fields.iterator();
                while (it.next()) |entry| {
                    self.markObject(&entry.key_ptr.*.obj);
                    self.markValue(entry.value_ptr.*);
                }
            },
            .OBJ_CLOSURE => {
                const closure: *ObjectType.ObjClosure = @fieldParentPtr("obj", object);

                self.markObject(&closure.function.obj);
                for (closure.upvalues) |upvalue| {
                    if (upvalue) |uv| {
                        self.markObject(&uv.obj);
                    }
                }
            },
            .OBJ_FUNCTION => {
                const function: *ObjectType.ObjFunction = @fieldParentPtr("obj", object);

                if (function.name) |name| {
                    self.markObject(&name.obj);
                }

                for (function.chunk.constants.items) |value| {
                    self.markValue(value);
                }
            },
            .OBJ_UPVALUE => {
                const upvalue: *ObjectType.ObjUpvalue = @fieldParentPtr("obj", object);

                switch (upvalue.state) {
                    .closed => |value| self.markValue(value),
                    .open => {},
                }
            },
            .OBJ_NATIVE, .OBJ_STRING => {},
        }
    }

    pub fn markGlobals(self: *Heap) void {
        var it = self.globals.iterator();
        while (it.next()) |entry| {
            self.markObject(&entry.key_ptr.*.obj);
            self.markValue(entry.value_ptr.*);
        }
    }

    pub fn markValue(self: *Heap, value: ValueType.Value) void {
        if (ValueType.isObj(value)) {
            self.markObject(ValueType.asObj(value));
        }
    }

    pub fn markObject(self: *Heap, obj: ?*ObjectType.Obj) void {
        const object = obj orelse return;

        if (object.is_marked) return;

        if (comptime DEBUG_LOG_GC) {
            std.debug.print("{*} mark {s}\n", .{ object, @tagName(object.obj_type) });
        }

        object.is_marked = true;

        self.gray_stack.append(self.allocator, object) catch {
            @panic("out of memory during GC");
        };
    }

    fn freeObject(self: *Heap, obj: *ObjectType.Obj) void {
        if (comptime DEBUG_LOG_GC) {
            std.debug.print("{*} free type {s}\n", .{ obj, @tagName(obj.obj_type) });
        }

        switch (obj.obj_type) {
            .OBJ_BOUND_METHOD => {
                const s: *ObjectType.ObjBoundMethod = @fieldParentPtr("obj", obj);

                self.trackFree(@sizeOf(ObjectType.ObjBoundMethod));

                self.allocator.destroy(s);
            },
            .OBJ_CLASS => {
                const s: *ObjectType.ObjClass = @fieldParentPtr("obj", obj);

                self.trackFree(@sizeOf(ObjectType.ObjClass));
                s.methods.deinit(self.allocator);
                self.allocator.destroy(s);
            },
            .OBJ_INSTANCE => {
                const s: *ObjectType.ObjInstance = @fieldParentPtr("obj", obj);

                self.trackFree(@sizeOf(ObjectType.ObjInstance));

                s.fields.deinit(self.allocator);
                self.allocator.destroy(s);
            },
            .OBJ_STRING => {
                const s: *ObjectType.ObjString = @fieldParentPtr("obj", obj);

                self.trackFree(s.chars.len);
                self.trackFree(@sizeOf(ObjectType.ObjString));

                self.allocator.free(s.chars);
                self.allocator.destroy(s);
            },
            .OBJ_FUNCTION => {
                const s: *ObjectType.ObjFunction = @fieldParentPtr("obj", obj);

                self.trackFree(@sizeOf(ObjectType.ObjFunction));

                s.chunk.deinit(self.allocator);
                self.allocator.destroy(s);
            },
            .OBJ_NATIVE => {
                const s: *ObjectType.ObjNative = @fieldParentPtr("obj", obj);

                self.trackFree(@sizeOf(ObjectType.ObjNative));

                self.allocator.destroy(s);
            },
            .OBJ_CLOSURE => {
                const s: *ObjectType.ObjClosure = @fieldParentPtr("obj", obj);

                self.trackFree(s.upvalues.len * @sizeOf(?*ObjectType.ObjUpvalue));
                self.trackFree(@sizeOf(ObjectType.ObjClosure));

                // function is borrowed, not freed here
                self.allocator.free(s.upvalues);
                self.allocator.destroy(s);
            },
            .OBJ_UPVALUE => {
                const s: *ObjectType.ObjUpvalue = @fieldParentPtr("obj", obj);

                self.trackFree(@sizeOf(ObjectType.ObjUpvalue));

                self.allocator.destroy(s);
            },
        }
    }
};

test "strings are freed by deinit" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const a = try heap.copyString("hello");
    try std.testing.expectEqualStrings("hello", a.chars);

    const buf = try std.testing.allocator.dupe(u8, "world");
    const b = try heap.takeString(buf);
    try std.testing.expectEqualStrings("world", b.chars);
}

test "identical strings are interned" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const a = try heap.copyString("hello");
    const b = try heap.copyString("hello");
    try std.testing.expect(a == b);
}

test "different strings are not interned" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const a = try heap.copyString("hello");
    const b = try heap.copyString("world");
    try std.testing.expect(a != b);
}

test "empty string works and is interned" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const a = try heap.copyString("");
    const b = try heap.copyString("");
    try std.testing.expect(a == b);
    try std.testing.expectEqual(@as(usize, 0), a.chars.len);
}

test "takeString on an existing string returns it and frees the redundant buffer" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const a = try heap.copyString("stri");

    // Simulates concatenation producing a string that already exists.
    const buf = try std.testing.allocator.dupe(u8, "stri");
    const b = try heap.takeString(buf);

    try std.testing.expect(a == b);
    // No manual free: a leak report here means the redundant buffer wasn't freed,
    // and a double free means the heap kept it.
}

// copyString allocation order: 0 = dupe, 1 = map reserve, 2 = create.
test "copyString cleans up when each allocation fails" {
    inline for (.{ 0, 1, 2 }) |fail_index| {
        var failing = std.testing.FailingAllocator.init(
            std.testing.allocator,
            .{ .fail_index = fail_index },
        );
        var heap = Heap.init(failing.allocator());
        defer heap.deinit();

        try std.testing.expectError(error.OutOfMemory, heap.copyString("hello"));
        try std.testing.expect(heap.objects == null);
        try std.testing.expectEqual(@as(u32, 0), heap.strings.count());
    }
}

// takeString allocation order: 0 = map reserve, 1 = create.
test "takeString leaves the caller's buffer untouched on failure" {
    inline for (.{ 0, 1 }) |fail_index| {
        var failing = std.testing.FailingAllocator.init(
            std.testing.allocator,
            .{ .fail_index = fail_index },
        );
        var heap = Heap.init(failing.allocator());
        defer heap.deinit();

        const buf = try std.testing.allocator.dupe(u8, "hello");
        defer std.testing.allocator.free(buf); // the caller still owns it on error

        try std.testing.expectError(error.OutOfMemory, heap.takeString(buf));
        try std.testing.expect(heap.objects == null);
        try std.testing.expectEqualStrings("hello", buf); // still readable, not freed
    }
}

test "newFunction starts blank and is linked into the object list" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();

    try std.testing.expectEqual(@as(u8, 0), function.arity);
    try std.testing.expect(function.name == null);
    try std.testing.expectEqual(@as(usize, 0), function.chunk.code.items.len);
    try std.testing.expect(heap.objects == &function.obj);
}

test "function frees its chunk and itself on deinit" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();

    // Give the chunk real allocations so a missed free shows up as a leak.
    try function.chunk.code.append(std.testing.allocator, 0);
    try function.chunk.lines.append(std.testing.allocator, 1);
    try function.chunk.constants.append(std.testing.allocator, ValueType.numberVal(1.0));
}

test "function name is owned by the heap, not freed twice" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("add");
    const function = try heap.newFunction();
    function.name = name;

    try std.testing.expect(function.name.? == name);
    // A double free of `name` here would be reported by the testing allocator.
}

test "newFunction leaves nothing behind when allocation fails" {
    var failing = std.testing.FailingAllocator.init(
        std.testing.allocator,
        .{ .fail_index = 0 },
    );
    var heap = Heap.init(failing.allocator());
    defer heap.deinit();

    try std.testing.expectError(error.OutOfMemory, heap.newFunction());
    try std.testing.expect(heap.objects == null);
}

test "functions print as <script> or <fn name>" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    var buf: [64]u8 = undefined;

    const script = try heap.newFunction();
    var w1 = std.Io.Writer.fixed(&buf);
    try ValueType.printValue(&w1, ValueType.objVal(&script.obj));
    try std.testing.expectEqualStrings("<script>", w1.buffered());

    const named = try heap.newFunction();
    named.name = try heap.copyString("add");
    var w2 = std.Io.Writer.fixed(&buf);
    try ValueType.printValue(&w2, ValueType.objVal(&named.obj));
    try std.testing.expectEqualStrings("<fn add>", w2.buffered());
}

fn dummyNative(io: std.Io, args: []const ValueType.Value) ValueType.Value {
    _ = io;
    _ = args;
    return ValueType.numberVal(42);
}

test "newNative stores its fields and is linked into the object list" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const native = try heap.newNative(dummyNative, 2);

    try std.testing.expectEqual(@as(u8, 2), native.arity);
    try std.testing.expect(native.function == &dummyNative);
    try std.testing.expect(native.obj.obj_type == .OBJ_NATIVE);
    try std.testing.expect(heap.objects == &native.obj);
}

test "natives are freed by deinit alongside other objects" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    _ = try heap.newNative(dummyNative, 0);
    _ = try heap.copyString("clock");
    _ = try heap.newNative(dummyNative, 1);

    // No assertions needed: a missed free is reported as a leak by the
    // testing allocator, and a double free is reported as a crash.
}

test "newNative leaves nothing behind when allocation fails" {
    var failing = std.testing.FailingAllocator.init(
        std.testing.allocator,
        .{ .fail_index = 0 },
    );
    var heap = Heap.init(failing.allocator());
    defer heap.deinit();

    try std.testing.expectError(error.OutOfMemory, heap.newNative(dummyNative, 0));
    try std.testing.expect(heap.objects == null);
}

test "natives print as <native fn>" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const native = try heap.newNative(dummyNative, 0);

    var buf: [32]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    try ValueType.printValue(&writer, ValueType.objVal(&native.obj));
    try std.testing.expectEqualStrings("<native fn>", writer.buffered());
}

test "native values pass the native type check and cast back" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const native = try heap.newNative(dummyNative, 0);
    const value = ValueType.objVal(&native.obj);

    try std.testing.expect(ValueType.isNative(value));
    try std.testing.expect(!ValueType.isFunction(value));
    try std.testing.expect(!ValueType.isString(value));
    try std.testing.expect(ValueType.asNative(value) == native);
}

test "newClosure stores its function and is linked into the object list" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    const closure = try heap.newClosure(function);

    try std.testing.expect(closure.function == function);
    try std.testing.expect(closure.obj.obj_type == .OBJ_CLOSURE);
    try std.testing.expect(heap.objects == &closure.obj);
    try std.testing.expect(closure.obj.next == &function.obj);
}

test "closures are freed by deinit alongside other objects" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    _ = try heap.newClosure(function);

    _ = try heap.copyString("test");
    _ = try heap.newClosure(function);

    // No assertions needed: a missed free is reported by the
    // testing allocator, and a double free is reported as a crash.
}

test "newClosure leaves nothing behind when allocation fails" {
    var failing = std.testing.FailingAllocator.init(
        std.testing.allocator,
        .{ .fail_index = 0 },
    );
    var heap = Heap.init(failing.allocator());
    defer heap.deinit();

    // Create the function using the normal allocator so only closure
    // allocation is affected by the failing allocator.
    const function = try std.testing.allocator.create(ObjectType.ObjFunction);
    defer std.testing.allocator.destroy(function);

    try std.testing.expectError(error.OutOfMemory, heap.newClosure(function));
    try std.testing.expect(heap.objects == null);
}

test "closures print as <fn name>" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    function.name = try heap.copyString("add");

    const closure = try heap.newClosure(function);

    var buf: [64]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    try ValueType.printValue(&writer, ValueType.objVal(&closure.obj));

    try std.testing.expectEqualStrings("<fn add>", writer.buffered());
}

test "closure values pass the closure type check and cast back" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    const closure = try heap.newClosure(function);
    const value = ValueType.objVal(&closure.obj);

    try std.testing.expect(ValueType.isClosure(value));
    try std.testing.expect(!ValueType.isFunction(value));
    try std.testing.expect(!ValueType.isNative(value));
    try std.testing.expect(!ValueType.isString(value));
    try std.testing.expect(ValueType.asClosure(value) == closure);
}

test "newClosure sizes its upvalue array from the function" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    function.upvalue_count = 3;
    const closure = try heap.newClosure(function);

    try std.testing.expectEqual(@as(usize, 3), closure.upvalues.len);
    for (closure.upvalues) |upvalue| try std.testing.expect(upvalue == null);
}

test "newClosure with no upvalues has an empty array" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const closure = try heap.newClosure(try heap.newFunction());
    try std.testing.expectEqual(@as(usize, 0), closure.upvalues.len);
}

test "heap frees a closure and its upvalue objects once" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    function.upvalue_count = 1;
    const closure = try heap.newClosure(function);
    closure.upvalues[0] = try heap.newUpvalue(0);
    // testing allocator reports a leak or double free at deinit
}

test "newUpvalue starts open at the given slot" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const upvalue = try heap.newUpvalue(3);

    try std.testing.expect(upvalue.obj.obj_type == .OBJ_UPVALUE);
    try std.testing.expectEqual(@as(usize, 3), upvalue.state.open);
    try std.testing.expect(upvalue.next == null);
}

test "closed upvalue holds its value" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const upvalue = try heap.newUpvalue(0);
    upvalue.state = .{ .closed = ValueType.numberVal(1) };

    try std.testing.expectEqual(@as(f64, 1), ValueType.asNumber(upvalue.state.closed));
}

test "newFunction starts with no upvalues" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    try std.testing.expectEqual(@as(u16, 0), function.upvalue_count);
}

test "globals can be looked up using separately interned names" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const defined_name = try heap.copyString("x");
    const lookup_name = try heap.copyString("x");

    try std.testing.expect(defined_name == lookup_name);

    try heap.defineGlobal(defined_name, ValueType.numberVal(42));

    const result = heap.getGlobal(lookup_name);

    try std.testing.expect(result != null);
    try std.testing.expectEqual(@as(f64, 42), ValueType.asNumber(result.?));
}

test "setGlobal returns false when the name does not exist" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("missing");

    const result = try heap.setGlobal(name, ValueType.numberVal(42));

    try std.testing.expect(!result);
    try std.testing.expectEqual(@as(u32, 0), heap.globals.count());
    try std.testing.expect(heap.getGlobal(name) == null);
}

test "setGlobal updates an existing global" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("x");

    try heap.defineGlobal(name, ValueType.numberVal(10));

    const result = try heap.setGlobal(name, ValueType.numberVal(42));

    try std.testing.expect(result);

    const value = heap.getGlobal(name);
    try std.testing.expect(value != null);
    try std.testing.expectEqual(@as(f64, 42), ValueType.asNumber(value.?));
}

test "heap deinit frees globals and their strings without leaks" {
    var heap = Heap.init(std.testing.allocator);

    const name = try heap.copyString("global");
    try heap.defineGlobal(name, ValueType.numberVal(42));

    // Deinit must free both the globals map allocation and
    // the interned string owned by the heap.
    heap.deinit();
}

test "copyString accounts for string struct and character bytes" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    _ = try heap.copyString("abc");

    try std.testing.expectEqual(
        @sizeOf(ObjectType.ObjString) + 3,
        heap.bytes_allocated,
    );
}

test "interning an existing string does not increase bytes allocated" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    _ = try heap.copyString("abc");

    const expected = @sizeOf(ObjectType.ObjString) + 3;

    try std.testing.expectEqual(expected, heap.bytes_allocated);

    _ = try heap.copyString("abc");

    try std.testing.expectEqual(expected, heap.bytes_allocated);
}

test "takeString on an interned string does not change bytes allocated" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    _ = try heap.copyString("abc");

    const before = heap.bytes_allocated;

    const buffer = try std.testing.allocator.dupe(u8, "abc");
    const string = try heap.takeString(buffer);

    try std.testing.expectEqualStrings("abc", string.chars);
    try std.testing.expectEqual(before, heap.bytes_allocated);
}

test "newClosure accounts for its upvalue slice" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    function.upvalue_count = 3;

    _ = try heap.newClosure(function);

    const expected =
        @sizeOf(ObjectType.ObjFunction) +
        @sizeOf(ObjectType.ObjClosure) +
        (3 * @sizeOf(?*ObjectType.ObjUpvalue));

    try std.testing.expectEqual(expected, heap.bytes_allocated);
}

test "heap accounts for allocations across object types" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    // String: struct + character buffer.
    _ = try heap.copyString("abc");

    // Function.
    const function = try heap.newFunction();

    // Native function.
    _ = try heap.newNative(dummyNative, 0);

    // Upvalue.
    _ = try heap.newUpvalue(0);

    // Closure with three upvalue slots.
    function.upvalue_count = 3;
    _ = try heap.newClosure(function);

    const expected =
        (@sizeOf(ObjectType.ObjString) + 3) +
        @sizeOf(ObjectType.ObjFunction) +
        @sizeOf(ObjectType.ObjNative) +
        @sizeOf(ObjectType.ObjUpvalue) +
        @sizeOf(ObjectType.ObjClosure) +
        (3 * @sizeOf(?*ObjectType.ObjUpvalue));

    try std.testing.expectEqual(expected, heap.bytes_allocated);
}

test "marking a string marks it" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const string = try heap.copyString("hello");

    heap.markObject(&string.obj);

    try std.testing.expect(string.obj.is_marked);
    try std.testing.expectEqual(@as(usize, 1), heap.gray_stack.items.len);
}

test "marking an object twice adds it to the gray stack only once" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const string = try heap.copyString("hello");

    heap.markObject(&string.obj);
    heap.markObject(&string.obj);

    try std.testing.expect(string.obj.is_marked);
    try std.testing.expectEqual(@as(usize, 1), heap.gray_stack.items.len);
}

test "closed upvalue marks its referenced value" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const string = try heap.copyString("captured");
    const upvalue = try heap.newUpvalue(0);

    upvalue.state = .{ .closed = ValueType.objVal(&string.obj) };

    heap.markObject(&upvalue.obj);
    heap.traceReferences();

    try std.testing.expect(upvalue.obj.is_marked);
    try std.testing.expect(string.obj.is_marked);
    try std.testing.expectEqual(@as(usize, 0), heap.gray_stack.items.len);
}

test "open upvalue does not mark any referenced objects" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const string = try heap.copyString("not captured yet");
    const upvalue = try heap.newUpvalue(3);

    heap.markObject(&upvalue.obj);
    heap.traceReferences();

    try std.testing.expect(upvalue.obj.is_marked);
    try std.testing.expect(!string.obj.is_marked);
    try std.testing.expectEqual(@as(usize, 0), heap.gray_stack.items.len);
}

test "unreachable objects remain unmarked" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const root = try heap.copyString("root");
    const unreachable_string = try heap.copyString("unreachable");

    heap.markObject(&root.obj);
    heap.traceReferences();

    try std.testing.expect(root.obj.is_marked);
    try std.testing.expect(!unreachable_string.obj.is_marked);
}

test "globals mark their keys and values" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("global");
    const value = try heap.copyString("hello");

    try heap.defineGlobal(name, ValueType.objVal(&value.obj));

    heap.markGlobals();
    heap.traceReferences();

    try std.testing.expect(name.obj.is_marked);
    try std.testing.expect(value.obj.is_marked);
    try std.testing.expectEqual(@as(usize, 0), heap.gray_stack.items.len);
}

test "closure marks its function name constants and upvalues" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();

    const name = try heap.copyString("myFunction");
    const constant = try heap.copyString("constant");
    const captured = try heap.copyString("captured");

    function.name = name;

    try function.chunk.constants.append(
        heap.allocator,
        ValueType.objVal(&constant.obj),
    );

    function.upvalue_count = 1;

    const closure = try heap.newClosure(function);

    const upvalue = try heap.newUpvalue(0);
    upvalue.state = .{ .closed = ValueType.objVal(&captured.obj) };

    closure.upvalues[0] = upvalue;

    heap.markObject(&closure.obj);
    heap.traceReferences();

    try std.testing.expect(closure.obj.is_marked);
    try std.testing.expect(function.obj.is_marked);
    try std.testing.expect(name.obj.is_marked);
    try std.testing.expect(constant.obj.is_marked);
    try std.testing.expect(upvalue.obj.is_marked);
    try std.testing.expect(captured.obj.is_marked);

    try std.testing.expectEqual(@as(usize, 0), heap.gray_stack.items.len);
}

test "traceReferences drains the gray stack recursively" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    const name = try heap.copyString("nested");

    function.name = name;

    heap.markObject(&function.obj);
    heap.traceReferences();

    try std.testing.expect(function.obj.is_marked);
    try std.testing.expect(name.obj.is_marked);
    try std.testing.expectEqual(@as(usize, 0), heap.gray_stack.items.len);
}

test "marking a null object does nothing" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    heap.markObject(null);

    try std.testing.expectEqual(@as(usize, 0), heap.gray_stack.items.len);
}

test "shared references mark an object only once" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const shared = try heap.copyString("shared");

    const first = try heap.newFunction();
    const second = try heap.newFunction();

    first.name = shared;
    second.name = shared;

    heap.markObject(&first.obj);
    heap.markObject(&second.obj);

    heap.traceReferences();

    try std.testing.expect(shared.obj.is_marked);
    try std.testing.expectEqual(@as(usize, 0), heap.gray_stack.items.len);
}

test "collect frees unreachable strings and updates byte accounting" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    _ = try heap.copyString("hello");

    const expected =
        @sizeOf(ObjectType.ObjString) + "hello".len;

    try std.testing.expectEqual(expected, heap.bytes_allocated);

    heap.collect();

    try std.testing.expectEqual(@as(usize, 0), heap.bytes_allocated);
    try std.testing.expect(heap.objects == null);
    try std.testing.expectEqual(@as(u32, 0), heap.strings.count());
}

test "collect preserves reachable objects and clears their marks" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const string = try heap.copyString("root");

    heap.markObject(&string.obj);
    heap.collect();

    try std.testing.expect(heap.objects == &string.obj);
    try std.testing.expect(string.obj.is_marked == false);
    try std.testing.expectEqual(
        @sizeOf(ObjectType.ObjString) + 4,
        heap.bytes_allocated,
    );
}

test "sweep correctly unlinks unreachable head middle and tail objects" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    _ = try heap.newFunction();
    const middle = try heap.newFunction();
    const head = try heap.newFunction();

    // List: head -> middle -> tail
    try std.testing.expect(heap.objects == &head.obj);

    // Keep only the middle object.
    middle.obj.is_marked = true;

    heap.sweep();

    try std.testing.expect(heap.objects == &middle.obj);
    try std.testing.expect(middle.obj.next == null);
    try std.testing.expect(!middle.obj.is_marked);

    try std.testing.expectEqual(
        @sizeOf(ObjectType.ObjFunction),
        heap.bytes_allocated,
    );
}

test "copyString reinterns a string after its previous object is collected" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    _ = try heap.copyString("hello");

    heap.collect();

    try std.testing.expect(heap.objects == null);
    try std.testing.expectEqual(@as(u32, 0), heap.strings.count());

    const replacement = try heap.copyString("hello");

    try std.testing.expectEqualStrings("hello", replacement.chars);
    try std.testing.expect(heap.objects == &replacement.obj);
}

test "collect preserves reachable closure graph" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    const name = try heap.copyString("add");
    const constant = try heap.copyString("constant");
    const captured = try heap.copyString("captured");

    function.name = name;

    try function.chunk.constants.append(
        heap.allocator,
        ValueType.objVal(&constant.obj),
    );

    function.upvalue_count = 1;

    const closure = try heap.newClosure(function);

    const upvalue = try heap.newUpvalue(0);
    upvalue.state = .{ .closed = ValueType.objVal(&captured.obj) };
    closure.upvalues[0] = upvalue;

    // Root the closure through a global.
    const global_name = try heap.copyString("test");
    try heap.defineGlobal(
        global_name,
        ValueType.objVal(&closure.obj),
    );

    heap.collect();

    // Closure and function survive.
    try std.testing.expect(closure.function == function);
    try std.testing.expect(function.name.? == name);

    // Function name and constants survive.
    try std.testing.expectEqualStrings("add", name.chars);
    try std.testing.expectEqualStrings("constant", constant.chars);

    // Upvalue survives and retains its captured object.
    try std.testing.expect(closure.upvalues[0].? == upvalue);

    try std.testing.expect(
        ValueType.isObj(upvalue.state.closed),
    );

    try std.testing.expect(
        ValueType.asObj(upvalue.state.closed) == &captured.obj,
    );

    try std.testing.expectEqualStrings(
        "captured",
        captured.chars,
    );

    // Every surviving object has been reset for the next GC cycle.
    try std.testing.expect(!closure.obj.is_marked);
    try std.testing.expect(!function.obj.is_marked);
    try std.testing.expect(!name.obj.is_marked);
    try std.testing.expect(!constant.obj.is_marked);
    try std.testing.expect(!captured.obj.is_marked);
    try std.testing.expect(!upvalue.obj.is_marked);
}

test "collect can run repeatedly" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const root = try heap.copyString("root");

    try heap.defineGlobal(root, ValueType.nil_val);

    heap.collect();

    try std.testing.expect(root.obj.is_marked == false);
    try std.testing.expect(heap.objects == &root.obj);

    heap.collect();

    try std.testing.expect(root.obj.is_marked == false);
    try std.testing.expect(heap.objects == &root.obj);
    try std.testing.expectEqual(
        @sizeOf(ObjectType.ObjString) + 4,
        heap.bytes_allocated,
    );
}

test "collect preserves shared reachable strings" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const shared = try heap.copyString("shared");

    const first = try heap.newFunction();
    const second = try heap.newFunction();

    first.name = shared;
    second.name = shared;

    const first_root = try heap.copyString("first");
    const second_root = try heap.copyString("second");

    try heap.defineGlobal(first_root, ValueType.objVal(&first.obj));
    try heap.defineGlobal(second_root, ValueType.objVal(&second.obj));

    heap.collect();

    try std.testing.expect(!shared.obj.is_marked);
    try std.testing.expect(!first.obj.is_marked);
    try std.testing.expect(!second.obj.is_marked);

    try std.testing.expect(heap.strings.get("shared").? == shared);
}

test "collect on an empty heap keeps next_gc at the initial threshold" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    heap.collect();

    try std.testing.expectEqual(@as(usize, INITIAL_GC_THRESHOLD), heap.next_gc);
    try std.testing.expect(!heap.should_collect);
}

test "collect frees an unreachable closure, its upvalue slice and upvalues" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();
    function.upvalue_count = 2;

    const closure = try heap.newClosure(function);

    const upvalue = try heap.newUpvalue(0);
    upvalue.state = .{ .closed = ValueType.numberVal(1) };
    closure.upvalues[0] = upvalue;

    try std.testing.expect(heap.bytes_allocated > 0);

    heap.collect();

    try std.testing.expectEqual(@as(usize, 0), heap.bytes_allocated);
    try std.testing.expect(heap.objects == null);
}

test "copyString triggers GC when character allocation crosses threshold" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    // Object allocation alone must not exceed the threshold.
    heap.next_gc = @sizeOf(ObjectType.ObjString);

    try std.testing.expect(!heap.should_collect);

    _ = try heap.copyString("hello");

    // The string struct reaches the threshold, but its character
    // allocation pushes the total beyond it.
    try std.testing.expect(heap.bytes_allocated > heap.next_gc);
    try std.testing.expect(heap.should_collect);
}

test "newClosure triggers GC when upvalue allocation crosses threshold" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const function = try heap.newFunction();

    function.upvalue_count = 3;

    // Account for everything allocated before the upvalue slice.
    // The closure struct alone must not exceed the threshold.
    heap.next_gc =
        heap.bytes_allocated + @sizeOf(ObjectType.ObjClosure);

    try std.testing.expect(!heap.should_collect);

    _ = try heap.newClosure(function);

    // The upvalue slice pushes the total beyond the threshold.
    try std.testing.expect(heap.bytes_allocated > heap.next_gc);
    try std.testing.expect(heap.should_collect);
}

test "trackAlloc triggers GC when allocation exceeds threshold" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    heap.next_gc = 100;

    heap.trackAlloc(100);

    // Equal to the threshold should not trigger collection.
    try std.testing.expect(!heap.should_collect);

    heap.trackAlloc(1);

    try std.testing.expect(heap.should_collect);

    heap.trackFree(101);
}

test "trackFree decreases allocated bytes correctly" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    heap.trackAlloc(100);
    heap.trackAlloc(50);

    try std.testing.expectEqual(@as(usize, 150), heap.bytes_allocated);

    heap.trackFree(50);

    try std.testing.expectEqual(@as(usize, 100), heap.bytes_allocated);

    heap.trackFree(100);

    try std.testing.expectEqual(@as(usize, 0), heap.bytes_allocated);
}

test "trackAlloc and trackFree preserve allocation totals" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    heap.trackAlloc(128);
    heap.trackAlloc(256);
    heap.trackAlloc(512);

    try std.testing.expectEqual(@as(usize, 896), heap.bytes_allocated);

    heap.trackFree(256);

    try std.testing.expectEqual(@as(usize, 640), heap.bytes_allocated);

    heap.trackAlloc(128);

    try std.testing.expectEqual(@as(usize, 768), heap.bytes_allocated);

    heap.trackFree(768);

    try std.testing.expectEqual(@as(usize, 0), heap.bytes_allocated);
}

test "newClass accounts for ObjClass allocation" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("Brioche");

    const bytes_before = heap.bytes_allocated;

    _ = try heap.newClass(name);

    try std.testing.expectEqual(
        bytes_before + @sizeOf(ObjectType.ObjClass),
        heap.bytes_allocated,
    );
}

test "class marks its name during tracing" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("Brioche");
    const class = try heap.newClass(name);

    heap.markObject(&class.obj);
    heap.traceReferences();

    try std.testing.expect(class.obj.is_marked);
    try std.testing.expect(name.obj.is_marked);
}

test "collect frees an unreachable class but preserves its name" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("Brioche");

    const string_bytes = heap.bytes_allocated;

    _ = try heap.newClass(name);

    try std.testing.expectEqual(
        string_bytes + @sizeOf(ObjectType.ObjClass),
        heap.bytes_allocated,
    );

    // Keep the name alive independently of the class.
    heap.markObject(&name.obj);

    heap.collect();

    try std.testing.expectEqual(string_bytes, heap.bytes_allocated);
}

// Instance survives collection when rooted and marks its class.
test "instance survives collection when rooted and marks its class" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("Brochie");
    const class = try heap.newClass(name);
    const instance = try heap.newInstance(class);

    const bytes_before = heap.bytes_allocated;

    // Root the instance.
    heap.markObject(&instance.obj);
    heap.collect();

    try std.testing.expectEqual(bytes_before, heap.bytes_allocated);
}

// An unreachable instance is freed.
test "unreachable instance is freed" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("Brochie");
    const class = try heap.newClass(name);
    _ = try heap.newInstance(class);

    try std.testing.expect(heap.bytes_allocated > 0);

    // No roots: everything should be collected.
    heap.collect();

    try std.testing.expectEqual(@as(usize, 0), heap.bytes_allocated);
}

// An instance keeps its field's value alive.
test "instance with a field keeps field value alive" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const name = try heap.copyString("Brochie");
    const class = try heap.newClass(name);
    const instance = try heap.newInstance(class);

    const key = try heap.copyString("favorite");
    const field_value = try heap.copyString("coffee");

    try instance.fields.put(
        heap.allocator,
        key,
        ValueType.objVal(&field_value.obj),
    );

    const bytes_before = heap.bytes_allocated;

    // Rooting the instance should retain its fields.
    heap.markObject(&instance.obj);
    heap.collect();

    try std.testing.expectEqual(bytes_before, heap.bytes_allocated);
}

// All allocated objects are freed during deinit.
test "bytes allocated returns to zero at deinit" {
    var heap = Heap.init(std.testing.allocator);

    const name = try heap.copyString("Brochie");
    const class = try heap.newClass(name);
    _ = try heap.newInstance(class);

    try std.testing.expect(heap.bytes_allocated > 0);

    heap.deinit();

    try std.testing.expectEqual(@as(usize, 0), heap.bytes_allocated);
}

test "class methods are marked during garbage collection" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const class_name = try heap.copyString("Brunch");
    const class = try heap.newClass(class_name);

    const method_name = try heap.copyString("eggs");
    const function = try heap.newFunction();
    const closure = try heap.newClosure(function);

    try class.methods.put(
        heap.allocator,
        method_name,
        ValueType.objVal(&closure.obj),
    );

    // Root the class.
    heap.markObject(&class.obj);
    heap.traceReferences();

    try std.testing.expect(class.obj.is_marked);
    try std.testing.expect(method_name.obj.is_marked);
    try std.testing.expect(closure.obj.is_marked);
    try std.testing.expect(function.obj.is_marked);
}

test "class methods table is freed" {
    var heap = Heap.init(std.testing.allocator);

    const class_name = try heap.copyString("Brunch");
    const class = try heap.newClass(class_name);

    const method_name = try heap.copyString("eggs");
    const function = try heap.newFunction();
    const closure = try heap.newClosure(function);

    try class.methods.put(
        heap.allocator,
        method_name,
        ValueType.objVal(&closure.obj),
    );

    // Nothing is rooted, so everything should be collected.
    heap.collect();

    try std.testing.expect(heap.objects == null);

    heap.deinit();
}

test "bound method keeps receiver and closure alive" {
    var heap = Heap.init(std.testing.allocator);
    defer heap.deinit();

    const class_name = try heap.copyString("Brunch");
    const class = try heap.newClass(class_name);
    const instance = try heap.newInstance(class);

    const function = try heap.newFunction();
    const closure = try heap.newClosure(function);

    const bound = try heap.newBoundMethod(
        ValueType.objVal(&instance.obj),
        closure,
    );

    // Root the bound method.
    heap.markObject(&bound.obj);
    heap.traceReferences();

    try std.testing.expect(bound.obj.is_marked);
    try std.testing.expect(instance.obj.is_marked);
    try std.testing.expect(class.obj.is_marked);
    try std.testing.expect(closure.obj.is_marked);
    try std.testing.expect(function.obj.is_marked);
}

test "unrooted bound method is collected" {
    var heap = Heap.init(std.testing.allocator);

    const class_name = try heap.copyString("Brunch");
    const class = try heap.newClass(class_name);
    const instance = try heap.newInstance(class);

    const function = try heap.newFunction();
    const closure = try heap.newClosure(function);

    _ = try heap.newBoundMethod(
        ValueType.objVal(&instance.obj),
        closure,
    );

    heap.collect();

    try std.testing.expect(heap.objects == null);

    heap.deinit();
}
