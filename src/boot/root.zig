const umm = @import("umm");
const std = @import("std");
const jmptbl = @import("jumptable");
const codeRoot = @import("code_root");
const serial = @import("serial");
const scheduling = @import("multitask");

// linker-defined addresses and variables
extern var _heap_start: u8;
extern var _heap_end: u8;
extern var _vector_table: u8;

/// Checks if the FPU is enabled and NEON is enabled.
fn fpuIsEnabled() bool {
    const cpacr: u32 = asm volatile ("mrc p15, 0, %[out], c1, c0, 2"
        : [out] "=r" (-> u32),
    );

    if ((cpacr & 0x00F00000) != 0x00F00000) {
        return false;
    }

    const fpexc: u32 = asm volatile ("vmrs %[out], fpexc"
        : [out] "=r" (-> u32),
    );

    return (fpexc & 0x40000000) != 0;
}

fn mainTask() void {
    serial.write("Hello, world!\n") catch {};
    while (true) {
        scheduling.yield();
    }
}

fn otherlogTask() void {
    serial.write("Hello again, world!\n") catch {};
    while (true) {
        scheduling.yield();
    }
}

/// Startup function which initializes the backing allocator, VBAR vectors, and does the incredibly important task of printing the banner.
export fn velox_startup() noreturn {
    // The BSS clearing routine requires SIMD code for faster execution.
    if (!fpuIsEnabled()) {
        @panic("FPU/NEON is not enabled");
    }

    // setup backing allocator
    const heapStart = @intFromPtr(&_heap_start);
    const heapEnd = @intFromPtr(&_heap_end);
    const heapSlice = @as([*]u8, @ptrCast(&_heap_start))[0..(heapEnd - heapStart)];

    global_alloc = AllocatorType.init(heapSlice) catch {
        @panic("Could not initialize heap allocator");
    };

    // setup vbar
    asm volatile ("dsb" ::: .{ .memory = true });
    const vbar_addr: u32 = @intFromPtr(&_vector_table);
    asm volatile ("mcr p15, 0, %[addr], c12, c0, 0"
        :
        : [addr] "r" (vbar_addr),
        : .{ .memory = true });
    asm volatile ("isb" ::: .{ .memory = true });

    jmptbl.vexPrivateApiEnable();
    serial.writeFlush(@import("banner.zig").banner) catch {};

    var scheduler: scheduling.Scheduler = .init(global_alloc.allocator());
    scheduler.spawn(&mainTask, 2) catch {
        @panic("Failed to start main task");
    };
    scheduler.spawn(&otherlogTask, 1) catch {
        @panic("Failed to start secondary task");
    };

    while (true) {
        scheduler.tick();
        _ = jmptbl.vexTasksRun();
    }
}

comptime {
    _ = @import("vectors/fault.zig");
}

pub const std_options = std.Options{
    .networking = false,
    .page_size_max = 4096,
    .page_size_min = 4096,
};

const AllocatorType = umm.UmmAllocator(.{});
// SAFETY: this is initialized after bss is cleared
var global_alloc: AllocatorType = undefined;

pub const os = struct {
    pub const heap = struct {
        pub const page_allocator = global_alloc.allocator();
    };
};

pub const panic = &(@import("panic.zig").panicHook);
