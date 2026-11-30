const std = @import("std");
const panics = @import("../panic.zig");
const assert = std.debug.assert;
const testing = @import("test_assert");

pub const FaultCause = enum(u32) {
    undefined_instruction = 0,
    prefetch_abort = 1,
    data_abort = 2,
};

// ARM fault struct; layout must match fault.s stack frame.
// fault.s pushes r0-r12, then {cause,cpsr,lr_adjusted}, then user {sp,lr}.
pub const Fault = extern struct {
    pub const saved_r11_index = 1;

    link_register: u32,
    stack_pointer: u32,
    cause: FaultCause,
    cpsr: u32,
    program_counter: u32,
    registers: [13]u32,
};

comptime {
    assert(@offsetOf(Fault, "link_register") == 0);
    assert(@offsetOf(Fault, "stack_pointer") == 4);
    assert(@offsetOf(Fault, "cause") == 8);
    assert(@offsetOf(Fault, "cpsr") == 12);
    assert(@offsetOf(Fault, "program_counter") == 16);
    assert(@offsetOf(Fault, "registers") == 20);
    assert(@sizeOf(Fault) == 72);
}

/// Handles CPU faults (finds the cause and passes it into a normal Zig panic)
export fn _velox_fault_handler(fault: *Fault) noreturn {
    const cause: []const u8 = switch (fault.cause) {
        .undefined_instruction => "undefined instruction",
        .prefetch_abort => "prefetch abort",
        .data_abort => "data abort",
    };

    var buf: [256]u8 = undefined;
    const msg = std.fmt.bufPrint(
        &buf,
        "{s} at pc=0x{x:0>8} lr=0x{x:0>8} sp=0x{x:0>8} cpsr=0x{x:0>8}",
        .{
            cause,
            fault.program_counter,
            fault.link_register,
            fault.stack_pointer,
            fault.cpsr,
        },
    ) catch cause;

    panics.faultPanic(fault, msg);
}

test "fault layout matches the assembly frame" {
    try testing.expectEqual(@as(usize, 0), @offsetOf(Fault, "link_register"));
    try testing.expectEqual(@as(usize, 4), @offsetOf(Fault, "stack_pointer"));
    try testing.expectEqual(@as(usize, 8), @offsetOf(Fault, "cause"));
    try testing.expectEqual(@as(usize, 12), @offsetOf(Fault, "cpsr"));
    try testing.expectEqual(@as(usize, 16), @offsetOf(Fault, "program_counter"));
    try testing.expectEqual(@as(usize, 20), @offsetOf(Fault, "registers"));
    try testing.expectEqual(@as(usize, 72), @sizeOf(Fault));
    try testing.expectEqual(@as(usize, 1), Fault.saved_r11_index);
}

test "fault causes match the vector handlers" {
    try testing.expectEqual(@as(u32, 0), @backingInt(FaultCause.undefined_instruction));
    try testing.expectEqual(@as(u32, 1), @backingInt(FaultCause.prefetch_abort));
    try testing.expectEqual(@as(u32, 2), @backingInt(FaultCause.data_abort));
}
