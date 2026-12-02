const std = @import("std");

pub const ValueType = enum(u8) {
    VAL_BOOL,
    VAL_NIL,
    VAL_NUMBER,
};

pub const Value = struct {
    value_type: ValueType,
    as: union {
        boolean: bool,
        number: f64,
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

/// `Value` to `bool`
pub fn asBool(value: Value) bool {
    return value.as.boolean;
}

/// `Value` to `f64`
pub fn asNumber(value: Value) f64 {
    return value.as.number;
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

pub fn valuesEqual(a: Value, b: Value) bool {
    if (a.value_type != b.value_type) return false;
    switch (a.value_type) {
        .VAL_BOOL => return asBool(a) == asBool(b),
        .VAL_NIL => return true,
        .VAL_NUMBER => return asNumber(a) == asNumber(b),
    }
    // default value
    return false;
}

pub fn printValue(writer: *std.Io.Writer, value: Value) !void {
    switch (value.value_type) {
        .VAL_BOOL => try writer.print("{s}", .{if (value.as.boolean == true) "true" else "false"}),
        .VAL_NIL => try writer.print("nil", .{}),
        .VAL_NUMBER => try writer.print("{d}", .{asNumber(value)}),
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
