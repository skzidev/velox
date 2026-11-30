const std = @import("std");
const serial = @import("serial");
const jmptbl = @import("jumptable");
const faults = @import("vectors/fault.zig");
const testing = @import("test_assert");

extern var __user_ram_start: u8;
extern var __user_ram_end: u8;

fn isValidFrameAddress(fp: usize, ram_start: usize, ram_end: usize) bool {
    const frame_size = 2 * @sizeOf(usize);
    if (ram_start > ram_end or ram_end - ram_start < frame_size) return false;
    return fp >= ram_start and fp <= ram_end - frame_size and (fp & 0x3) == 0;
}

/// Print the stack trace at a specified address until it leaves user memory space.
fn printStackTrace(frameAddr: usize) void {
    const ram_start = @intFromPtr(&__user_ram_start);
    const ram_end = @intFromPtr(&__user_ram_end);

    var fp = frameAddr;
    var count: usize = 0;
    while (fp != 0 and count < 32) : (count += 1) {
        if (!isValidFrameAddress(fp, ram_start, ram_end)) break;

        const frame: *const [2]usize = @ptrFromInt(fp);
        const saved_fp = frame[0];
        const saved_lr = frame[1];

        var line_buf: [64]u8 = undefined;
        const line = std.fmt.bufPrint(&line_buf, "    0x{x:0>8} (frame {d})\n", .{
            saved_lr,
            count,
        }) catch "    0x???????? (unknown frame)\n";
        serial.write(line) catch {};

        if (saved_fp <= fp) break;
        fp = saved_fp;
    }
}

/// Zig panic handler implementation, since normal panics will cause CPU faults on the Brain.
pub fn panicHook(
    msg: []const u8,
    _: ?*std.builtin.StackTrace,
    _: ?usize,
) noreturn {
    var header_buf: [256]u8 = undefined;
    const message = std.fmt.bufPrint(&header_buf, "panic: '{s}'\nStack trace:\n", .{msg}) catch "panic: 'Unprintable exception'\nStack trace:\n";
    serial.write(message) catch {};

    printStackTrace(@frameAddress());

    serial.flush();

    while (true) {
        _ = jmptbl.vexTasksRun();
    }
}

// Fault handler implementation.
pub fn faultPanic(fault: *const faults.Fault, msg: []const u8) noreturn {
    var header_buf: [256]u8 = undefined;
    const message = std.fmt.bufPrint(&header_buf, "fault: '{s}'\nStack Trace:\n", .{msg}) catch "fault: unidentifiable CPU fault\nStack Trace:\n";
    serial.write(message) catch {};

    printStackTrace(fault.registers[faults.Fault.saved_r11_index]);

    serial.write("Register Dump:\n") catch {};

    for (fault.registers, 0..) |register, idx| {
        var line_buf: [32]u8 = undefined;
        const line = std.fmt.bufPrint(&line_buf, "  r{d}=0x{x:0>8}\n", .{ idx, register }) catch "  r?=0x????????\n";
        serial.write(line) catch {};
    }

    serial.flush();

    while (true) {
        _ = jmptbl.vexTasksRun();
    }
}

test "frame addresses must be aligned and inside user RAM" {
    const start: usize = 0x1000;
    const end: usize = 0x2000;
    const frame_size = 2 * @sizeOf(usize);

    try testing.expect(isValidFrameAddress(start, start, end));
    try testing.expect(isValidFrameAddress(end - frame_size, start, end));
    try testing.expect(!isValidFrameAddress(start - 4, start, end));
    try testing.expect(!isValidFrameAddress(end - frame_size + 4, start, end));
    try testing.expect(!isValidFrameAddress(start + 1, start, end));
    try testing.expect(!isValidFrameAddress(end, start, end));
    try testing.expect(!isValidFrameAddress(start, end, start));
    try testing.expect(!isValidFrameAddress(start, start, start + frame_size - 1));
}
