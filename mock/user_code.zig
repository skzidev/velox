const std = @import("std");
const velox = @import("velox");

fn auton() void {}

fn teleop() void {}

pub fn main() void {
    var comp = velox.Competition{
        .autonomous = auton,
        .teleop = teleop,
    };

    comp.run();
}
