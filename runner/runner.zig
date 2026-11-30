const builtin = @import("builtin");
const std = @import("std");
const serial = @import("serial");
const test_allocator = @import("test_allocator");
const banner = @import("../src/boot/banner.zig").banner;

const green = "\x1b[32m";
const red = "\x1b[31m";
const yellow = "\x1b[33m";
const reset = "\x1b[0m";

fn writeAll(str: []const u8) void {
    serial.write(str) catch {};
}

pub fn main() void {
    if (!builtin.is_test) {
        writeAll("runner must be built in test mode\n");
        serial.flush();
        return;
    }

    writeAll(banner);
    writeAll("\nVelox on-hardware test runner\n");

    var buf: [128]u8 = undefined;
    const header = std.fmt.bufPrint(&buf, "running {d} tests\n", .{builtin.test_functions.len}) catch "running tests\n";
    writeAll(header);

    var passed: usize = 0;
    var failed: usize = 0;
    var skipped: usize = 0;

    for (builtin.test_functions) |test_fn| {
        writeAll("\"");
        writeAll(test_fn.name);
        writeAll("\"...");

        test_allocator.reset();
        const result = test_fn.func();
        const leaks = test_allocator.leaks();

        var test_failed = false;
        if (leaks != 0) {
            writeAll(yellow);
            writeAll("LEAK");
            writeAll(reset);
            writeAll("\n");
            test_failed = true;
        }

        if (result) |_| {
            if (!test_failed) {
                writeAll(green);
                writeAll("PASS");
                writeAll(reset);
                writeAll("\n");
            }
        } else |err| switch (err) {
            error.SkipZigTest => {
                writeAll(yellow);
                writeAll("SKIP");
                writeAll(reset);
                writeAll("\n");
                skipped += 1;
                continue;
            },
            else => {
                writeAll(red);
                writeAll("FAIL ");
                writeAll(@errorName(err));
                writeAll(reset);
                writeAll("\n");
                test_failed = true;
            },
        }

        if (test_failed) {
            failed += 1;
        } else {
            passed += 1;
        }
    }

    const summary = std.fmt.bufPrint(
        &buf,
        "{d} passed, {d} failed, {d} skipped\n",
        .{ passed, failed, skipped },
    ) catch "test run complete\n";
    writeAll(summary);
    serial.flush();
}
