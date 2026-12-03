pub const ObjType = enum {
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
