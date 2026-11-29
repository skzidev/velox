const std = @import("std");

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

    // user code
    const user = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("mock/user_code.zig"),
    });

    const sdk = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/sdk/root.zig"),
    });

    const multitask = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/multitask/root.zig"),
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

    // boot code
    const boot = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .root_source_file = b.path("src/boot/root.zig"),
    });
    boot.addAnonymousImport("umm", .{ .root_source_file = b.path("src/umm/lib.zig") });
    boot.addImport("code_root", user);
    boot.addImport("jumptable", jumptable);
    boot.addImport("sdk", sdk);
    boot.addImport("serial", serial_mod);
    boot.addImport("multitask", multitask);
    boot.addOptions("manifest", manifest_opts);

    user.addImport("velox", sdk);

    sdk.addImport("jumptable", jumptable);

    // add asm
    boot.addAssemblyFile(b.path("src/boot/entry.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/fault.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/fiq.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/svc.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/irq.s"));
    boot.addAssemblyFile(b.path("src/boot/vectors/vbar.s"));

    multitask.addAssemblyFile(b.path("src/multitask/switching.s"));

    // create executable
    const exe = b.addExecutable(.{
        .root_module = boot,
        .name = "velox",
    });

    exe.setLinkerScript(b.path("linker.ld"));
    exe.entry = .{ .symbol_name = "_velox_boot" };

    b.installArtifact(exe);
    b.default_step.dependOn(&exe.step);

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
