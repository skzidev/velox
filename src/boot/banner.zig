const builtin = @import("builtin");
const std = @import("std");

fn optimizationModeToString(comptime O: std.builtin.OptimizeMode) []const u8 {
    return switch (O) {
        .debug => "Debug",
        .fast => "ReleaseFast",
        .small => "ReleaseSmall",
        .safe => "ReleaseSafe",
    };
}

/// Program banner
pub const banner = std.fmt.comptimePrint(
    \\
    \\                            /|        | Velox v{s}
    \\  ______        ___________/_/        | Zig v{s}
    \\ \\    \\      |     //     //        | Compilation target: {s}
    \\   \\    \\    |___//     //          | Runtime safety: {s}
    \\     \\    \\    //     //            | Build Mode: {s}
    \\       \\    \\//     //_____         |
    \\         \\         //       |        |
    \\           \\_____//_________|        |
    \\                / /                   |
    \\                |/                    | Copyright (c) 2026 59218C, licensed under MIT.
    \\
, .{
    @import("manifest").version,
    builtin.zig_version_string,
    builtin.cpu.model.name,
    if (builtin.mode == .debug or builtin.mode == .safe) "enabled" else "disabled",
    optimizationModeToString(builtin.mode),
});

const testing = @import("test_assert");

test "optimizationModeToString names every mode" {
    try testing.expectEqualStrings("Debug", optimizationModeToString(.debug));
    try testing.expectEqualStrings("ReleaseFast", optimizationModeToString(.fast));
    try testing.expectEqualStrings("ReleaseSmall", optimizationModeToString(.small));
    try testing.expectEqualStrings("ReleaseSafe", optimizationModeToString(.safe));
}

test "banner contains build metadata" {
    try testing.expect(std.mem.indexOf(u8, banner, "Velox v") != null);
    try testing.expect(std.mem.indexOf(u8, banner, "Zig v") != null);
    try testing.expect(std.mem.indexOf(u8, banner, "Compilation target:") != null);
    try testing.expect(std.mem.indexOf(u8, banner, "Runtime safety:") != null);
    try testing.expect(std.mem.indexOf(u8, banner, "Build Mode:") != null);
}
