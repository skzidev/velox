const jmptbl = @import("jumptable");

const BUFFER_SIZE = 2048;
const SERIAL_CHANNEL: i32 = 1;

/// Writes a byte sequence to serial I/O.
/// May block while waiting for buffer space.
///
/// Unsafe to call from VEXos task context.
pub fn write(str: []const u8) error{InternalWriteError}!void {
    var offset: usize = 0;

    while (offset < str.len) {
        const remaining = str.len - offset;
        const chunk_len: usize = @min(BUFFER_SIZE, remaining);
        const chunk = str[offset..][0..chunk_len];

        if (jmptbl.vexSerialWriteFree(SERIAL_CHANNEL) < @as(i32, @intCast(chunk_len))) {
            flush();
        }

        const count = jmptbl.vexSerialWriteBuffer(
            SERIAL_CHANNEL,
            @ptrCast(@constCast(chunk.ptr)),
            @intCast(chunk.len),
        );
        if (count < 0) return error.InternalWriteError;
        if (count == 0) {
            _ = jmptbl.vexTasksRun();
            continue;
        }

        offset += @intCast(count);
    }
}

/// Write a string, then flush the ringbuffer.
/// Will block while waiting for the buffer to flush.
///
/// Unsafe to call from a VEXos task context.
pub fn writeFlush(str: []const u8) !void {
    try write(str);
    flush();
}

/// Flushes serial I/O by waiting for the VEXos serial buffer to drain.
///
/// Unsafe to call from VEXos task context.
pub fn flush() void {
    while (jmptbl.vexSerialWriteFree(SERIAL_CHANNEL) < BUFFER_SIZE) {
        _ = jmptbl.vexTasksRun();
    }
}
