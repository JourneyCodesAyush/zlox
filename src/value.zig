const std = @import("std");
const ObjectType = @import("object.zig");

pub const ValueType = enum(u8) {
    VAL_BOOL,
    VAL_NIL,
    VAL_NUMBER,
    VAL_OBJ,
};

pub const Value = struct {
    value_type: ValueType,
    as: union {
        boolean: bool,
        number: f64,
        object: *ObjectType.Obj,
    },
};

/// Convert zig's `bool` value to Lox's `Value`
pub fn boolVal(value: bool) Value {
    return .{ .value_type = .VAL_BOOL, .as = .{ .boolean = value } };
}

/// Lox's nil `Value`
pub const nil_val: Value = .{ .value_type = .VAL_NIL, .as = .{ .number = 0 } };

/// Convert zig's `f64` value to Lox's `Value`
pub fn numberVal(value: f64) Value {
    return .{
        .value_type = .VAL_NUMBER,
        .as = .{ .number = value },
    };
}

/// Convert `Obj` pointer to Lox's `Value`
pub fn objVal(value: *ObjectType.Obj) Value {
    return .{
        .value_type = .VAL_OBJ,
        .as = .{
            .object = value,
        },
    };
}

/// `Value` to `bool`
pub fn asBool(value: Value) bool {
    return value.as.boolean;
}

/// `Value` to `f64`
pub fn asNumber(value: Value) f64 {
    return value.as.number;
}

/// `Value` to `Obj`
pub fn asObj(value: Value) *ObjectType.Obj {
    return value.as.object;
}

/// Check if `Value` is bool
pub fn isBool(value: Value) bool {
    return value.value_type == .VAL_BOOL;
}

/// Check if `Value` is `nil`
pub fn isNil(value: Value) bool {
    return value.value_type == .VAL_NIL;
}

/// Check if `Value` is a number
pub fn isNumber(value: Value) bool {
    return value.value_type == .VAL_NUMBER;
}

/// Check if `Value` is an object
pub fn isObj(value: Value) bool {
    return value.value_type == .VAL_OBJ;
}

/// Return the `obj_type` of `Obj`
pub fn objType(value: Value) ObjectType.ObjType {
    return asObj(value).obj_type;
}

// Check if `Value` is a string
pub fn isString(value: Value) bool {
    return isObjType(value, .OBJ_STRING);
}

fn isObjType(value: Value, obj_type: ObjectType.ObjType) bool {
    return isObj(value) and objType(value) == obj_type;
}

pub fn asString(value: Value) *ObjectType.ObjString {
    return @fieldParentPtr("obj", asObj(value));
}

pub fn valuesEqual(a: Value, b: Value) bool {
    if (a.value_type != b.value_type) return false;
    switch (a.value_type) {
        .VAL_BOOL => return asBool(a) == asBool(b),
        .VAL_NIL => return true,
        .VAL_NUMBER => return asNumber(a) == asNumber(b),
        .VAL_OBJ => {
            const aString = asString(a);
            const bString = asString(b);

            return aString.chars.len == bString.chars.len and
                std.mem.eql(u8, aString.chars, bString.chars);
        },
    }
    // default value
    return false;
}

pub fn printValue(writer: *std.Io.Writer, value: Value) !void {
    switch (value.value_type) {
        .VAL_BOOL => try writer.print("{s}", .{if (value.as.boolean == true) "true" else "false"}),
        .VAL_NIL => try writer.print("nil", .{}),
        .VAL_NUMBER => try writer.print("{d}", .{asNumber(value)}),
        .VAL_OBJ => try printObject(writer, value),
    }
}

fn printObject(writer: *std.Io.Writer, value: Value) !void {
    switch (asObj(value).obj_type) {
        .OBJ_STRING => try writer.print("{s}", .{asString(value).chars}),
    }
}

pub const ValueArray = struct {
    values: std.ArrayList(Value),

    pub fn init() ValueArray {
        return .{
            .values = .empty,
        };
    }

    /// Release all the memory held by the chunk
    pub fn deinit(self: *ValueArray, gpa: std.mem.Allocator) void {
        self.values.deinit(gpa);
    }

    pub fn write(self: *ValueArray, gpa: std.mem.Allocator, value: Value) !void {
        try self.values.append(gpa, value);
    }
};
