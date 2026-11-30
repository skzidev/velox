const std = @import("std");
const assert = std.debug.assert;
const testing = @import("test_assert");

/// CPU register context struct.
pub const CpuContext = extern struct {
    r0: u32,
    r1: u32,
    r2: u32,
    r3: u32,
    r4: u32,
    r5: u32,
    r6: u32,
    r7: u32,
    r8: u32,
    r9: u32,
    r10: u32,
    r11: u32,

    lr: u32,
    sp: u32,

    fpscr: u32,
    _: u32,

    d8: u64,
    d9: u64,
    d10: u64,
    d11: u64,
    d12: u64,
    d13: u64,
    d14: u64,
    d15: u64,

    mainCtx: *CpuContext,
    state: FiberState,
};

// ensure that the context switching subroutine and CPUContext struct agree
comptime {
    assert(@offsetOf(CpuContext, "lr") == 48);
    assert(@offsetOf(CpuContext, "sp") == 52);
    assert(@offsetOf(CpuContext, "fpscr") == 56);
    assert(@offsetOf(CpuContext, "d8") == 64);
    assert(@offsetOf(CpuContext, "d15") == 120);
    assert(@offsetOf(CpuContext, "mainCtx") == 128);
    assert(@offsetOf(CpuContext, "state") == 132);
    assert(@sizeOf(CpuContext) == 136);
    assert(@backingInt(FiberState.finished) == 3);
}

/// Fiber state enum.
pub const FiberState = enum(u32) {
    ready,
    running,
    blocked,
    finished,
};

/// Fiber struct
pub const Fiber = struct {
    ctx: *CpuContext,
    priority: u8,
    stack: []u8,
};

pub fn TaskPayload(comptime F: type) type {
    return struct {
        func: *const F,
        args: std.meta.ArgsTuple(F),

        pub fn run(start: *TaskStart) callconv(.{ .arm_aapcs = .{} }) void {
            const self: *@This() = @ptrCast(@alignCast(start.data));
            _ = @call(.auto, self.func, self.args);
        }
    };
}

pub const TaskStart = extern struct {
    run: *const fn (*TaskStart) callconv(.{ .arm_aapcs = .{} }) void,
    data: *anyopaque,
};

test "fiber ABI layout matches switching assembly" {
    try testing.expectEqual(@as(usize, 48), @offsetOf(CpuContext, "lr"));
    try testing.expectEqual(@as(usize, 52), @offsetOf(CpuContext, "sp"));
    try testing.expectEqual(@as(usize, 56), @offsetOf(CpuContext, "fpscr"));
    try testing.expectEqual(@as(usize, 64), @offsetOf(CpuContext, "d8"));
    try testing.expectEqual(@as(usize, 120), @offsetOf(CpuContext, "d15"));
    try testing.expectEqual(@as(usize, 128), @offsetOf(CpuContext, "mainCtx"));
    try testing.expectEqual(@as(usize, 132), @offsetOf(CpuContext, "state"));
    try testing.expectEqual(@as(usize, 136), @sizeOf(CpuContext));
}

test "fiber states match switching assembly" {
    try testing.expectEqual(@as(u32, 0), @backingInt(FiberState.ready));
    try testing.expectEqual(@as(u32, 1), @backingInt(FiberState.running));
    try testing.expectEqual(@as(u32, 2), @backingInt(FiberState.blocked));
    try testing.expectEqual(@as(u32, 3), @backingInt(FiberState.finished));
}
