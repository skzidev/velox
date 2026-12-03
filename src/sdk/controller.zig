const jmptbl = @import("jumptable");

// This device should be usable as following:
//
// const master: velox.Controller = .init(.master);
// const axisValue = master.axis(3);
// const buttonValue = master.button(.up);
// const button2 = master.button(.x);
//

/// A struct representing a VEX V5 controller
pub const Controller = struct {
    role: ControllerRole,

    /// Controller roles (master or partner controller)
    pub const ControllerRole = enum {
        master,
        partner,

        fn toV5Id(self: ControllerRole) jmptbl.V5_ControllerId {
            return switch (self) {
                .master => .kControllerMaster,
                .partner => .kControllerPartner,
            };
        }
    };

    /// Buttons available on a VEX V5 controller.
    pub const Button = enum {
        l1,
        l2,
        r1,
        r2,
        up,
        down,
        left,
        right,
        x,
        b,
        y,
        a,

        fn toV5Index(self: Button) jmptbl.V5_ControllerIndex {
            return switch (self) {
                .l1 => .Button5U,
                .l2 => .Button5D,
                .r1 => .Button6U,
                .r2 => .Button6D,
                .up => .Button7U,
                .down => .Button7D,
                .left => .Button7L,
                .right => .Button7R,
                .x => .Button8U,
                .b => .Button8D,
                .y => .Button8L,
                .a => .Button8R,
            };
        }
    };

    /// Creates a controller for the given role.
    pub fn init(role: ControllerRole) Controller {
        return .{
            .role = role,
        };
    }

    /// Returns true when the controller is connected (tethered or over VEXnet).
    pub fn isConnected(self: *const Controller) bool {
        return jmptbl.vexControllerConnectionStatusGet(self.role.toV5Id()) != .kV5ControllerOffline;
    }

    /// Returns the value of a joystick axis (-127 to 127).
    ///
    /// Axis numbers follow the VEX convention:
    /// - 1: Right X
    /// - 2: Right Y
    /// - 3: Left Y
    /// - 4: Left X
    pub fn axis(self: *const Controller, axis_num: u8) i32 {
        const index: jmptbl.V5_ControllerIndex = switch (axis_num) {
            1 => .AnaRightX,
            2 => .AnaRightY,
            3 => .AnaLeftY,
            4 => .AnaLeftX,
            else => return 0,
        };
        return jmptbl.vexControllerGet(self.role.toV5Id(), index);
    }

    /// Returns true if the given button is currently pressed.
    pub fn button(self: *const Controller, btn: Button) bool {
        return jmptbl.vexControllerGet(self.role.toV5Id(), btn.toV5Index()) != 0;
    }
};
