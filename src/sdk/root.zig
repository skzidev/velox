const jmptbl = @import("jumptable");
const std = @import("std");
pub const serial = @import("serial");
const scheduler = @import("multitask");

pub const Motor = @import("./devices/motor.zig").Motor;
pub const Imu = @import("./devices/imu.zig").Imu;

pub const Competition = struct {
    autonomous: *const fn () void,
    teleop: *const fn () void,

    const disabledMask = 0x01;
    const autonMask = 0x02;
    const connectedMask = 0x04;
    const fieldCtrlMask = 0x08;

    pub fn getState() State {
        const state = jmptbl.vexCompetitionStatus();
        if (state & disabledMask != 0) return .disabled;
        if (state & connectedMask == 0) return .disconnected;
        if (state & autonMask != 0) return .auton;
        if (state & autonMask == 0) return .teleop;
        @panic("could not parse competition status");
    }

    pub const State = enum {
        disconnected,
        disabled,
        auton,
        teleop,
    };

    pub fn run(self: *Competition) void {
        _ = self;
        while (Competition.getState() != .teleop and Competition.getState() != .auton) {
            scheduler.yield();
        }
    }
};

pub const Io = @import("./Io.zig").Io;

pub const Controller = @import("./controller.zig").Controller;
