const std = @import("std");

const BootOptions = struct {
    code_root: *std.Build.Module,
    umm: *std.Build.Module,
    jumptable: *std.Build.Module,
    sdk: *std.Build.Module,
    serial: *std.Build.Module,
    multitask: *std.Build.Module,
    test_assert: *std.Build.Module,
    manifest: *std.Build.Step.Options,
};

fn createBootModule(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    opts: BootOptions,
) *std.Build.Module {
    const boot = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/boot/root.zig"),
    });
    boot.addImport("umm", opts.umm);
    boot.addImport("code_root", opts.code_root);
    boot.addImport("jumptable", opts.jumptable);
    boot.addImport("sdk", opts.sdk);
    boot.addImport("serial", opts.serial);
    boot.addImport("multitask", opts.multitask);
    boot.addImport("test_assert", opts.test_assert);
    boot.addOptions("manifest", opts.manifest);

    boot.addAssemblyFile(b.path("src/boot/entry.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/fault.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/fiq.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/svc.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/irq.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/vbar.s"));

    return boot;
}

pub fn build(b: *std.Build) !void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .arm,
        .os_tag = .freestanding,
        .abi = .eabihf,
        .cpu_model = .{
            .explicit = &std.Target.arm.cpu.cortex_a9,
        },
    });
    const optimize = b.standardOptimizeOption(.{});

    const jumptable = b.dependency("velox_jumptable", .{}).module("velox_jumptable");

    const test_assert_mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("runner/test_assert.zig"),
    });

    const test_allocator_mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("runner/test_allocator.zig"),
    });

    const umm = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/umm/lib.zig"),
        .imports = &.{
            .{ .name = "test_assert", .module = test_assert_mod },
            .{ .name = "test_allocator", .module = test_allocator_mod },
        },
    });

    const user = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("mock/user_code.zig"),
    });

    const multitask = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/multitask/root.zig"),
        .imports = &.{
            .{ .name = "test_assert", .module = test_assert_mod },
            .{ .name = "test_allocator", .module = test_allocator_mod },
        },
    });
    multitask.addAssemblyFile(b.path("src/multitask/switching.s"));

    const sdk = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/sdk/root.zig"),
        .imports = &.{
            .{ .name = "test_assert", .module = test_assert_mod },
        },
    });

    const manifest_opts = b.addOptions();
    manifest_opts.addOption([]const u8, "version", @import("build.zig.zon").version);

    const serial_mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/boot/io/serial.zig"),
        .imports = &.{
            .{ .name = "jumptable", .module = jumptable },
        },
    });

    user.addImport("velox", sdk);
    sdk.addImport("jumptable", jumptable);
    sdk.addImport("multitask", multitask);
    sdk.addImport("serial", serial_mod);

    const boot = createBootModule(b, target, optimize, .{
        .code_root = user,
        .umm = umm,
        .jumptable = jumptable,
        .sdk = sdk,
        .serial = serial_mod,
        .multitask = multitask,
        .test_assert = test_assert_mod,
        .manifest = manifest_opts,
    });

    const exe = b.addExecutable(.{
        .root_module = boot,
        .name = "velox",
    });
    exe.setLinkerScript(b.path("linker.ld"));
    exe.entry = .{ .symbol_name = "_velox_boot" };

    b.installArtifact(exe);
    b.default_step.dependOn(&exe.step);

    const tests_mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("test_root.zig"),
        .imports = &.{
            .{ .name = "jumptable", .module = jumptable },
            .{ .name = "serial", .module = serial_mod },
            .{ .name = "test_assert", .module = test_assert_mod },
            .{ .name = "test_allocator", .module = test_allocator_mod },
        },
    });
    tests_mod.addOptions("manifest", manifest_opts);
    tests_mod.addAssemblyFile(b.path("src/boot/entry.s"));
    tests_mod.addAssemblyFile(b.path("src/boot/vectors/fault.s"));
    tests_mod.addAssemblyFile(b.path("src/boot/vectors/fiq.s"));
    tests_mod.addAssemblyFile(b.path("src/boot/vectors/svc.s"));
    tests_mod.addAssemblyFile(b.path("src/boot/vectors/irq.s"));
    tests_mod.addAssemblyFile(b.path("src/boot/vectors/vbar.s"));
    tests_mod.addAssemblyFile(b.path("src/multitask/switching.s"));

    const tests = b.addTest(.{
        .name = "velox-test",
        .root_module = tests_mod,
        .test_runner = .{
            .path = b.path("runner/shim.zig"),
            .mode = .simple,
        },
    });
    tests.setLinkerScript(b.path("linker.ld"));
    tests.entry = .{ .symbol_name = "_velox_boot" };

    const install_tests = b.addInstallArtifact(tests, .{});
    const test_step = b.step("test", "Build the on-hardware test runner");
    test_step.dependOn(&tests.step);
    test_step.dependOn(&install_tests.step);

    const upload = b.step("upload", "Upload to the brain (requires cargo-v5)");
    const slot = b.option(u8, "slot", "V5 program slot (1-8)") orelse 8;
    const runCargoV5 = b.addSystemCommand(&.{
        "cargo",
        "v5",
        "upload",
        "--name",
        "Velox",
        "-d",
        "Made with Velox",
        "--upload-strategy",
        "monolith",
        "--slot",
        b.fmt("{d}", .{slot}),
        "--file",
    });
    runCargoV5.addFileArg(exe.getEmittedBin());
    upload.dependOn(&runCargoV5.step);
}
