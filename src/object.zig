const std = @import("std");

const ChunkType = @import("chunk.zig");
const Value = @import("value.zig").Value;

pub const ObjType = enum {
    OBJ_BOUND_METHOD,
    OBJ_CLASS,
    OBJ_CLOSURE,
    OBJ_FUNCTION,
    OBJ_INSTANCE,
    OBJ_NATIVE,
    OBJ_STRING,
    OBJ_UPVALUE,
};

pub const Obj = struct {
    obj_type: ObjType,
    is_marked: bool,
    next: ?*Obj,
};

pub const ObjString = struct {
    obj: Obj,
    chars: []const u8,
};

pub const ObjUpvalue = struct {
    obj: Obj,
    state: State,
    /// open list, sorted by stack index
    next: ?*ObjUpvalue,

    pub const State = union(enum) {
        /// index into VM's stack
        open: usize,
        closed: Value,
    };
};

pub const ObjFunction = struct {
    obj: Obj,
    arity: u8,
    upvalue_count: u16,
    chunk: ChunkType.Chunk,
    name: ?*ObjString, // can be null for top-level script
};

pub const ObjClosure = struct {
    obj: Obj,
    function: *ObjFunction,
    /// owned slice; the upvalue objects themselves are owned by the heap list
    upvalues: []?*ObjUpvalue,
};

pub const NativeFn = *const fn (io: std.Io, args: []const Value) Value;

pub const ObjNative = struct {
    obj: Obj,
    arity: u8,
    function: NativeFn,
};

pub const ObjClass = struct {
    obj: Obj,
    name: *ObjString,
    methods: std.AutoHashMapUnmanaged(*ObjString, Value),
};

pub const ObjInstance = struct {
    obj: Obj,
    class: *ObjClass,
    fields: std.AutoHashMapUnmanaged(*ObjString, Value),
};

pub const ObjBoundMethod = struct {
    obj: Obj,
    receiver: Value,
    method: *ObjClosure,
};
