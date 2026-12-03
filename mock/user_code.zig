const std = @import("std");
const velox = @import("velox");

const Robot = struct {
    leftMotor: velox.Motor = .init(8, .red),
    rightMotor: velox.Motor = velox.Motor.init(10, .green),
    master: velox.Controller = .init(.master),
};

var robot: Robot = .{};

fn auton() void {}

fn teleop() void {}

pub fn main() void {
    var comp = velox.Competition{
        .autonomous = auton,
        .teleop = teleop,
    };

    comp.run();
}
