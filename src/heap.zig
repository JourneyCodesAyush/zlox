const std = @import("std");
const ObjectType = @import("object.zig");

pub const Heap = struct {
    allocator: std.mem.Allocator,
    strings: std.StringHashMapUnmanaged(*ObjectType.ObjString) = .empty,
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

    fn freeObject(self: *Heap, obj: *ObjectType.Obj) void {
        switch (obj.obj_type) {
            .OBJ_STRING => {
                const s: *ObjectType.ObjString = @fieldParentPtr("obj", obj);

                self.allocator.free(s.chars);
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
    errdefer std.testing.allocator.free(buf);
    const b = try heap.takeString(buf);
    try std.testing.expectEqualStrings("world", b.chars);
}

test "copyString frees its buffer when the object allocation fails" {
    var failing = std.testing.FailingAllocator.init(
        std.testing.allocator,
        .{ .fail_index = 1 }, // 0 = the dupe succeeds, 1 = create() fails
    );
    var heap = Heap.init(failing.allocator());
    defer heap.deinit();

    try std.testing.expectError(error.OutOfMemory, heap.copyString("hello"));
}
