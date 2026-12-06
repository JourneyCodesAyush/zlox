const std = @import("std");

const ValueType = @import("value.zig");

/// Real time seconds
///
/// TODO: Add an error set for native functions to throw runtime errors
pub fn clock(io: std.Io, args: []const ValueType.Value) ValueType.Value {
    _ = args;

    const nanoseconds = std.Io.Clock.Timestamp.now(io, .real).raw.toNanoseconds();
    const ns: f64 = @floatFromInt(nanoseconds);
    return ValueType.numberVal(ns / 1_000_000_000.0);
}
