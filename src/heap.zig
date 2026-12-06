const std = @import("std");
const ObjectType = @import("object.zig");
const ChunkType = @import("chunk.zig");
const ValueType = @import("value.zig");

pub const Heap = struct {
    allocator: std.mem.Allocator,
    strings: std.StringHashMapUnmanaged(*ObjectType.ObjString) = .empty,
    globals: std.StringHashMapUnmanaged(ValueType.Value) = .empty,
    objects: ?*ObjectType.Obj = null,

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
    }

    fn allocateObject(self: *Heap, comptime T: type, obj_type: ObjectType.ObjType) !*T {
        comptime {
            if (!@hasField(T, "obj")) @compileError(@typeName(T) ++ " needs an `obj: Obj` field");
        }
        const ptr = try self.allocator.create(T);
        ptr.obj = .{ .obj_type = obj_type, .next = self.objects };
        self.objects = &ptr.obj;
        return ptr;
    }

    pub fn newFunction(self: *Heap) !*ObjectType.ObjFunction {
        const function = try self.allocateObject(ObjectType.ObjFunction, .OBJ_FUNCTION);

        function.arity = 0;
        function.name = null;
        function.chunk = ChunkType.Chunk.init();

        return function;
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

        return s;
    }

    pub fn defineGlobal(
        self: *Heap,
        name: *ObjectType.ObjString,
        value: ValueType.Value,
    ) !void {
        try self.globals.put(self.allocator, name.chars, value);
    }

    pub fn getGlobal(self: *Heap, name: *ObjectType.ObjString) ?ValueType.Value {
        return self.globals.get(name.chars);
    }

    pub fn setGlobal(self: *Heap, name: *ObjectType.ObjString, value: ValueType.Value) !bool {
        if (!self.globals.contains(name.chars)) {
            return false;
        }

        try self.globals.put(self.allocator, name.chars, value);

        return true;
    }

    fn freeObject(self: *Heap, obj: *ObjectType.Obj) void {
        switch (obj.obj_type) {
            .OBJ_STRING => {
                const s: *ObjectType.ObjString = @fieldParentPtr("obj", obj);

                self.allocator.free(s.chars);
                self.allocator.destroy(s);
            },
            .OBJ_FUNCTION => {
                const s: *ObjectType.ObjFunction = @fieldParentPtr("obj", obj);
                s.chunk.deinit(self.allocator);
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
