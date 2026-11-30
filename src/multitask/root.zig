const std = @import("std");
const assert = std.debug.assert;

const fiber = @import("./fiber.zig");
const Fiber = fiber.Fiber;

/// Task switching subroutine
extern fn _velox_task_switch(
    old: *fiber.CpuContext,
    new: *fiber.CpuContext,
) callconv(.{ .arm_aapcs = .{} }) void;

/// Task trampoline (jumps to r0 and calls the exit handler)
extern fn _velox_task_trampoline() callconv(.{ .arm_aapcs = .{} }) noreturn;

export var velox_current_ctx: ?*fiber.CpuContext = null;

var scheduler_active = false;

comptime {
    assert(@sizeOf(usize) == 4);
    assert(@sizeOf(?*fiber.CpuContext) == 4);
}

fn currentMode() u32 {
    const cpsr: u32 = asm volatile ("mrs %[out], cpsr"
        : [out] "=r" (-> u32),
    );
    return cpsr & 0x1f;
}

fn requireTaskMode() void {
    if (currentMode() != 0x1f)
        @panic("scheduler API called outside system mode");
}

/// Yield to the scheduler
pub fn yield() void {
    requireTaskMode();
    const cur = velox_current_ctx orelse @panic("yield outside of task context");
    _velox_task_switch(cur, cur.mainCtx);
}

fn cmpFiberPriorities(context: Fiber, item: Fiber) std.math.Order {
    return std.math.order(item.priority, context.priority);
}

/// Cooperative fiber scheduler.
pub const Scheduler = struct {
    rootCtx: fiber.CpuContext,
    tasks: std.ArrayList(Fiber),
    allocator: std.mem.Allocator,

    const Self = *Scheduler;

    pub fn init(gpa: std.mem.Allocator) Scheduler {
        return .{
            .tasks = .empty,
            // SAFETY: this value is assigned to whenever a task is switched to
            .rootCtx = undefined,
            .allocator = gpa,
        };
    }

    pub fn deinit(self: Self) void {
        defer self.tasks.deinit(self.allocator);
        for (self.tasks.items) |task| {
            self.allocator.free(task.stack);
            self.allocator.destroy(task.ctx);
        }
    }

    pub fn tick(self: Self) void {
        requireTaskMode();
        if (scheduler_active)
            @panic("scheduler re-entered");

        scheduler_active = true;
        defer {
            scheduler_active = false;
            velox_current_ctx = null;
        }

        var idx: usize = 0;
        while (idx < self.tasks.items.len) {
            const task = self.tasks.items[idx];
            if (task.ctx.state != .ready) {
                idx += 1;
                continue;
            }

            velox_current_ctx = task.ctx;
            task.ctx.mainCtx = &self.rootCtx;
            task.ctx.state = .running;

            _velox_task_switch(&self.rootCtx, task.ctx);

            if (task.ctx.state == .finished) {
                const f = self.tasks.swapRemove(idx);
                self.allocator.destroy(f.ctx);
                self.allocator.free(f.stack);
                continue;
            }

            task.ctx.state = .ready;
            idx += 1;
        }
    }

    /// Spawn a task that runs func with priority
    pub fn spawn(
        self: Self,
        func: *const fn () void,
        priority: u8,
    ) !void {
        const ctx = try self.allocator.create(fiber.CpuContext);
        errdefer self.allocator.destroy(ctx);

        const stack = try self.allocator.alloc(u8, 4096);
        errdefer self.allocator.free(stack);

        @memset(std.mem.asBytes(ctx), 0);
        ctx.r0 = @intCast(@intFromPtr(func));
        ctx.lr = @intCast(@intFromPtr(&_velox_task_trampoline));
        ctx.sp = @intCast(@intFromPtr(stack.ptr + stack.len) & ~@as(usize, 7));
        ctx.state = .ready;

        _ = try self.add(.{
            .ctx = ctx,
            .priority = priority,
            .stack = stack,
            .task = func,
        });
    }

    fn add(self: Self, task: Fiber) !usize {
        const idx = std.sort.lowerBound(
            Fiber,
            self.tasks.items,
            task,
            cmpFiberPriorities,
        );
        try self.tasks.insert(self.allocator, idx, task);
        return idx;
    }
};
