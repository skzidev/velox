const std = @import("std");
const assert = std.debug.assert;
const testing = @import("test_assert");
const test_allocator = @import("test_allocator");

const fiber = @import("./fiber.zig");
const Fiber = fiber.Fiber;

/// Task switching subroutine
extern fn _velox_task_switch(
    old: *fiber.CpuContext,
    new: *fiber.CpuContext,
) callconv(.{ .arm_aapcs = .{} }) void;

/// Task trampoline (jumps to r0 then calls the exit handler)
extern fn _velox_task_trampoline(start: *fiber.TaskStart) callconv(.{ .arm_aapcs = .{} }) noreturn;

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
                self.kill(&f);
                continue;
            }

            task.ctx.state = .ready;
            idx += 1;
        }
    }

    /// Spawn a task that runs func with priority
    pub fn spawn(
        self: Self,
        func: anytype,
        priority: u8,
        args: std.meta.ArgsTuple(@TypeOf(func)),
    ) !void {
        const ctx = try self.allocator.create(fiber.CpuContext);
        errdefer self.allocator.destroy(ctx);

        const Payload = fiber.TaskPayload(@TypeOf(func));
        const headerSize = @sizeOf(fiber.TaskStart);
        const payloadSize = @sizeOf(Payload);
        const payloadAlign = @max(@alignOf(Payload), 8);

        const stack = try self.allocator.alloc(u8, 4096 + headerSize + payloadSize + payloadAlign);
        errdefer self.allocator.free(stack);

        const top = @intFromPtr(stack.ptr + stack.len);
        const headerAddr = (top - headerSize) & ~@as(usize, @alignOf(fiber.TaskStart) - 1);
        const payloadAddr = (headerAddr - payloadSize) & ~@as(usize, payloadAlign - 1);

        const payload: *Payload = @ptrFromInt(payloadAddr);
        payload.* = .{
            .func = &func,
            .args = args,
        };

        const header: *fiber.TaskStart = @ptrFromInt(headerAddr);
        header.* = .{
            .run = Payload.run,
            .data = @ptrCast(payload),
        };

        ctx.r0 = @intCast(headerAddr);
        ctx.lr = @intCast(@intFromPtr(&_velox_task_trampoline));
        ctx.sp = @intCast(payloadAddr);
        ctx.state = .ready;

        _ = try self.add(.{
            .ctx = ctx,
            .priority = priority,
            .stack = stack,
        });
    }

    pub fn kill(self: Self, task: *const Fiber) void {
        self.allocator.free(task.stack);
        self.allocator.destroy(task.ctx);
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

fn testTask() void {}

test "scheduler keeps tasks sorted by descending priority" {
    var scheduler: Scheduler = .init(test_allocator.allocator());
    defer scheduler.deinit();

    for ([_]u8{ 1, 5, 3 }) |priority| {
        const ctx = try test_allocator.allocator().create(fiber.CpuContext);
        errdefer test_allocator.allocator().destroy(ctx);
        const stack = try test_allocator.allocator().alloc(u8, 4096);
        errdefer test_allocator.allocator().free(stack);
        @memset(std.mem.asBytes(ctx), 0);
        _ = try scheduler.add(.{
            .ctx = ctx,
            .priority = priority,
            .stack = stack,
        });
    }

    for ([_]u8{ 5, 3, 1 }, 0..) |priority, idx| {
        try testing.expectEqual(priority, scheduler.tasks.items[idx].priority);
    }
}

test "spawn initializes a zeroed ready task context" {
    var scheduler: Scheduler = .init(test_allocator.allocator());
    defer scheduler.deinit();

    try scheduler.spawn(testTask, 9, .{});
    try testing.expectEqual(@as(usize, 1), scheduler.tasks.items.len);

    const task = scheduler.tasks.items[0];
    try testing.expectEqual(@as(u8, 9), task.priority);
    try testing.expectEqual(@as(*const fn () void, testTask), task.task);
    try testing.expectEqual(@as(u32, @intCast(@intFromPtr(&_velox_task_trampoline))), task.ctx.lr);

    inline for (.{ "r1", "r2", "r3", "r4", "r5", "r6", "r7", "r8", "r9", "r10", "r11" }) |field| {
        try testing.expectEqual(@as(u32, 0), @field(task.ctx, field));
    }
    try testing.expectEqual(@as(u32, 0), task.ctx.fpscr);
    try testing.expectEqual(@as(u64, 0), task.ctx.d8);
    try testing.expectEqual(@as(u64, 0), task.ctx.d15);
    try testing.expectEqual(
        @as(u32, @intCast(@intFromPtr(task.stack.ptr + task.stack.len) & ~@as(usize, 7))),
        task.ctx.sp,
    );
    try testing.expectEqual(fiber.FiberState.ready, task.ctx.state);
}
