const std = @import("std");
const testing = @import("test_assert");

pub fn slice(start: [*]u8, end_addr: usize) []u8 {
    return start[0..(end_addr - @intFromPtr(start))];
}

test "heap slices use a half-open address range" {
    var buf: [64]u8 = undefined;
    const start: [*]u8 = &buf;
    const heap = slice(start, @intFromPtr(&buf) + 32);

    try testing.expectEqual(@as(usize, 32), heap.len);
    try testing.expectEqual(@intFromPtr(&buf), @intFromPtr(heap.ptr));
}
