const std = @import("std");
const jmptbl = @import("jumptable");
const serial = @import("serial");
const runner = @import("runner/runner.zig");
const test_allocator = @import("test_allocator");

pub const std_options = std.Options{
    .networking = false,
    .page_size_max = 4096,
    .page_size_min = 4096,
};

pub const os = struct {
    pub const heap = struct {
        pub const page_allocator = test_allocator.allocator();
    };
};

pub fn panic(msg: []const u8, _: ?*std.builtin.StackTrace, _: ?usize) noreturn {
    serial.write("test panic: ") catch {};
    serial.write(msg) catch {};
    serial.write("\n") catch {};
    serial.flush();
    while (true) {
        _ = jmptbl.vexTasksRun();
    }
}

export fn velox_startup() noreturn {
    jmptbl.vexPrivateApiEnable();
    runner.main();
    while (true) {
        _ = jmptbl.vexTasksRun();
    }
}

comptime {
    _ = @import("src/umm/lib.zig");
    _ = @import("src/multitask/root.zig");
    _ = @import("src/boot/heap.zig");
    _ = @import("src/boot/banner.zig");
    _ = @import("src/boot/panic.zig");
    _ = @import("src/boot/vectors/fault.zig");
    _ = @import("src/sdk/root.zig");
    _ = @import("src/sdk/devices/motor.zig");
}
