const umm = @import("umm");
const std = @import("std");
const jmptbl = @import("jumptable");
const codeRoot = @import("code_root");
const serial = @import("serial");
const scheduling = @import("multitask");
const heap = @import("heap.zig");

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

/// Startup function which initializes the backing allocator, VBAR vectors, and does the incredibly important task of printing the banner.
export fn velox_startup() noreturn {
    // The BSS clearing routine requires SIMD code for faster execution.
    if (!fpuIsEnabled()) {
        @panic("FPU/NEON is not enabled");
    }

    // setup backing allocator
    const heapSlice = heap.slice(@ptrCast(&_heap_start), @intFromPtr(&_heap_end));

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

    if (!@hasDecl(codeRoot, "main")) {
        @compileError("code root must have a main function");
    }

    var scheduler: scheduling.Scheduler = .init(global_alloc.allocator());
    scheduler.spawn(codeRoot.main, 1, .{}) catch {
        @panic("Failed to start main user task");
    };

    while (true) {
        scheduler.tick();
        const value = jmptbl.vexTasksRun();
        @panic(global_alloc.allocator().print("vexTasksRun output: {d}\n", .{value}) catch "Unable to capture vexTasksRun output");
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
