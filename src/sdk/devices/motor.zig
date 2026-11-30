const testing = @import("test_assert");

pub const Motor = struct {
    port: u8,

    pub fn init(port: u8) Motor {
        return .{ .port = port };
    }
};

test "motor init stores the port" {
    const motor = Motor.init(7);
    try testing.expectEqual(@as(u8, 7), motor.port);
}
