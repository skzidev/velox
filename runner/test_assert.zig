const std = @import("std");

pub fn expect(condition: bool) !void {
    if (!condition) return error.TestExpectedTrue;
}

pub fn expectEqual(expected: anytype, actual: anytype) !void {
    if (expected != actual) return error.TestExpectedEqual;
}

pub fn expectEqualStrings(expected: []const u8, actual: []const u8) !void {
    if (!std.mem.eql(u8, expected, actual)) return error.TestExpectedEqual;
}

pub fn expectError(expected: anyerror, actual: anytype) !void {
    if (@typeInfo(@TypeOf(actual)) != .error_union)
        @compileError("expected an error union");

    if (actual) |_| {
        return error.TestExpectedError;
    } else |err| {
        if (err != expected) return error.TestUnexpectedError;
    }
}
