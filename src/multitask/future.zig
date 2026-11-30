const fiber = @import("fiber.zig");

pub const FutureState = enum {
    /// the future is ready to be polled
    ready,
    /// the future is not yet ready to be polled
    suspended,
    /// the future has been fulfilled
    finished,
};

pub const Future = struct {
    state: FutureState,
    blocking: ?*fiber.Fiber,
    callback: *const fn (*Future) void,
};
