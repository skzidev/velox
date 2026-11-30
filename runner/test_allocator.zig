const std = @import("std");

const Allocator = std.mem.Allocator;

const State = struct {
    fba: std.heap.FixedBufferAllocator,
    outstanding: usize,
};

var buffer: [1024 * 64]u8 align(16) = undefined;
var state = State{
    .fba = std.heap.FixedBufferAllocator.init(&buffer),
    .outstanding = 0,
};

pub fn allocator() Allocator {
    return .{
        .ptr = &state,
        .vtable = &.{
            .alloc = alloc,
            .resize = resize,
            .remap = remap,
            .free = free,
        },
    };
}

pub fn leaks() usize {
    return state.outstanding;
}

pub fn reset() void {
    state.fba.reset();
    state.outstanding = 0;
}

fn fbaAllocator(self: *State) Allocator {
    return self.fba.allocator();
}

fn alloc(ctx: *anyopaque, n: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
    const self: *State = @ptrCast(@alignCast(ctx));
    const fba = fbaAllocator(self);
    const memory = fba.vtable.alloc(fba.ptr, n, alignment, ra) orelse return null;
    self.outstanding += 1;
    return memory;
}

fn resize(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, ra: usize) bool {
    const self: *State = @ptrCast(@alignCast(ctx));
    const fba = fbaAllocator(self);
    return fba.vtable.resize(fba.ptr, buf, alignment, new_len, ra);
}

fn remap(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, ra: usize) ?[*]u8 {
    const self: *State = @ptrCast(@alignCast(ctx));
    const fba = fbaAllocator(self);
    return fba.vtable.remap(fba.ptr, buf, alignment, new_len, ra);
}

fn free(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, ra: usize) void {
    const self: *State = @ptrCast(@alignCast(ctx));
    const fba = fbaAllocator(self);
    fba.vtable.free(fba.ptr, buf, alignment, ra);
    if (self.outstanding != 0) self.outstanding -= 1;
}
