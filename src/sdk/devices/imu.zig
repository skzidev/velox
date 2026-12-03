const jmptbl = @import("jumptable");
const std = @import("std");
const scheduling = @import("multitask");

const calibratingFlag = 1;

pub const Imu = struct {
    handle: ?*anyopaque,

    pub fn calibrate(self: *const Imu) void {
        jmptbl.vexDeviceImuReset(self.handle);
        while (!(jmptbl.vexDeviceImuStatusGet(self.handle) & calibratingFlag == 1))
            scheduling.yield();
    }
};
