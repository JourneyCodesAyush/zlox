const ChunkType = @import("chunk.zig");

pub const ObjType = enum {
    OBJ_FUNCTION,
    OBJ_STRING,
};

pub const Obj = struct {
    obj_type: ObjType,
    next: ?*Obj,
};

pub const ObjString = struct {
    obj: Obj,
    chars: []const u8,
};

pub const ObjFunction = struct {
    obj: Obj,
    arity: u8,
    chunk: ChunkType.Chunk,
    name: ?*ObjString, // can be null for top-level script
};
