const std = @import("std");
const jmptbl = @import("jumptable");

const fiber = @import("./fiber.zig");
const Fiber = fiber.Fiber;

/// Task switching subroutine
extern fn _velox_task_switch(
    old: *fiber.CpuContext,
    new: *fiber.CpuContext,
) callconv(.{ .arm_aapcs = .{} }) void;

/// Task trampoline (jumps to r0 and calls the exit handler)
extern fn _velox_task_trampoline() callconv(.{ .arm_aapcs = .{} }) noreturn;

// SAFETY: this is only accessed in the assembly, after it has already been defined
export var velox_current_ctx: *fiber.CpuContext = undefined;

pub fn yield() void {
    const cur = velox_current_ctx;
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
        for (self.tasks.items) |task| {
            self.allocator.free(task.stack);
            self.allocator.destroy(task.ctx);
        }
    }

    pub fn tick(self: Self) void {
        for (self.tasks.items, 0..) |task, idx| {
            if (task.ctx.state != .ready) continue;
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
        }
        velox_current_ctx = undefined;
    }

    /// Spawn a task that runs func with priority
    pub fn spawn(
        self: Self,
        func: *const fn () void,
        priority: u8,
    ) !void {
        const task = Fiber{
            .ctx = try self.allocator.create(fiber.CpuContext),
            .priority = priority,
            .stack = try self.allocator.alloc(u8, 4096),
            .task = func,
        };
        task.ctx.sp = @intFromPtr(task.stack.ptr + task.stack.len) & ~@as(usize, 7);
        task.ctx.lr = @intFromPtr(&_velox_task_trampoline);

        // set all gprs to 0
        const T = @typeInfo(fiber.CpuContext).@"struct";
        inline for (T.field_names) |name| {
            // not gpr
            if (name.len > 0 and name[0] != 'r') continue;
            @field(task.ctx, name) = 0;
        }

        task.ctx.r0 = @intFromPtr(func);
        task.ctx.state = .ready;

        _ = try self.add(task);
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
