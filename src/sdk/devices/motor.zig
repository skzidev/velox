const jmptbl = @import("jumptable");
const types = @import("../util/types.zig");
const std = @import("std");
const testing = @import("test_assert");

//
// This device should be usable as following:
//
// const motor: velox.Motor = .init(2, .red);
// motor.spin(100);
//

/// A struct representing the VEX V5 Smart Motor (Both 5.5W and 11W)
pub const Motor = struct {
    /// The port number of this motor
    port: u8,
    /// Gearset of this motor.
    gearset: Cartridge,
    /// Internal *V5Device_T.
    ///
    /// This can be used with VEXos jumptable functions.
    rawHandle: types.V5Device,
    /// The status of this motor
    status: MotorStatus,

    // Motor status struct derived from the motor status bitfield
    pub const MotorStatus = struct {
        const zeroVelocityFlag = 0x02;
        const zeroPositionFlag = 0x04;
        const busyConnectionFlag = 0x01;
        // currently unused. If status & flagless == 1, no operational flags are set.
        const flagless = 0x00;

        /// If set, VEXos cannot currently communicate with the motor (temporarily) because the port is busy
        busy: bool,
        /// If set, the motor's current velocity is 0.
        stopped: bool,
        /// If set, the motor is currently at its starting position
        startingPos: bool,
        /// The motor which this MotorStatus struct belongs to
        parent: *Motor,

        /// Ask the motor for its latest status
        pub fn refresh(self: *MotorStatus) void {
            const status = jmptbl.vexDeviceMotorFlagsGet(self.parent.rawHandle);
            self.busy = status & busyConnectionFlag == 1;
            self.stopped = status & zeroVelocityFlag == 1;
            self.startingPos = status & zeroPositionFlag == 1;
        }
    };

    /// An enum representing the V5 motor cartridges and gear configurations.
    pub const Cartridge = enum {
        /// 36:1 Gear Ratio
        red,
        /// 18:1 Gear Ratio
        green,
        /// 6:1 Gear Ratio
        blue,

        /// Convert this gear cartridge to a V5MotorGearset enum which is usable in VEXos jumptable functions
        pub fn toV5MotorGearset(self: Cartridge) jmptbl.V5MotorGearset {
            return switch (self) {
                .red => jmptbl.V5MotorGearset.kMotorGearSet_36,
                .green => jmptbl.V5MotorGearset.kMotorGearSet_18,
                .blue => jmptbl.V5MotorGearset.kMotorGearSet_06,
            };
        }
    };

    /// Create a new motor on the port with the specified cartridge
    pub fn init(comptime port: u8, gearset: Cartridge) Motor {
        if (comptime (port > 21 or port < 1)) @compileError("The brain has only 21 smart ports (indexed 1-21).");
        const handle = jmptbl.vexDeviceGetByIndex(port - 1);

        jmptbl.vexDeviceMotorGearingSet(handle, gearset.toV5MotorGearset());

        return .{
            .port = port,
            .gearset = gearset,
            .rawHandle = handle,
        };
    }

    /// Command `v` volts from the motor
    pub fn command(self: *const Motor, v: i32) void {
        const voltage = std.math.clamp(v, -127, 127);
        jmptbl.vexDeviceMotorVoltageSet(self.rawHandle, voltage);
    }

    /// Command the motor to spin at `v` rpm
    pub fn spin(self: *const Motor, v: i32) void {
        jmptbl.vexDeviceMotorVelocitySet(self.rawHandle, v);
    }

    /// Stop the motor (setting its velocity to 0)
    pub fn brake(self: *const Motor) void {
        jmptbl.vexDeviceMotorVelocitySet(self.rawHandle, 0);
    }
};

test "motor init stores the port" {
    const motor = Motor.init(7);
    try testing.expectEqual(@as(u8, 7), motor.port);
}
