const joybus = @import("joybus.zig");

pub const PORT_COUNT: usize = 4;

const STATUS_PAK_PRESENT: u8 = 0x01;
const STATUS_PAK_CHANGED: u8 = 0x02;
const PAK_CHUNK_SIZE: usize = 0x20;

pub var input: [PORT_COUNT][4]u8 = @splat(@splat(0));
pub var connected: [PORT_COUNT]bool = .{ true, false, false, false };

var status: [PORT_COUNT]u8 = @splat(0);

fn reset(port: usize) void {
    status[port] = STATUS_PAK_CHANGED;
}

fn pak_crc(data: []const u8) u8 {
    var crc: u8 = 0;

    for (0..PAK_CHUNK_SIZE + 1) |index| {
        var mask: u8 = 0x80;

        for (0..8) |_| {
            var xor_tap: u8 = 0;

            if ((crc & 0x80) != 0) {
                xor_tap = 0x85;
            }

            crc = crc << 1;

            if (index != PAK_CHUNK_SIZE and (data[index] & mask) != 0) {
                crc = crc | 1;
            }

            crc = crc ^ xor_tap;
            mask = mask >> 1;
        }
    }

    return crc;
}

pub fn poweron() void {
    for (0..PORT_COUNT) |port| {
        reset(port);
    }
}

pub fn process(port: usize, buf: []u8) void {
    if (!connected[port]) {
        buf[1] = buf[1] | joybus.NO_RESPONSE;
        return;
    }

    const command = buf[2];
    const rx = joybus.rx_offset(buf);

    switch (command) {
        joybus.CMD_RESET, joybus.CMD_STATUS => {
            if (command == joybus.CMD_RESET) {
                reset(port);
            }

            if (joybus.format_ok(buf, 1, 3)) {
                const device_type = joybus.TYPE_JOY_ABS_COUNTERS | joybus.TYPE_JOY_PORT;
                buf[rx] = @truncate(device_type);
                buf[rx + 1] = @truncate(device_type >> 8);
                buf[rx + 2] = status[port];
            }
        },
        joybus.CMD_CONTROLLER_READ => {
            if (joybus.format_ok(buf, 1, 4)) {
                @memcpy(buf[rx .. rx + 4], &input[port]);
            }
        },
        joybus.CMD_PAK_READ => {
            if (joybus.format_ok(buf, 3, 33)) {
                buf[rx + PAK_CHUNK_SIZE] = ~pak_crc(buf[rx .. rx + PAK_CHUNK_SIZE]);
            }
        },
        joybus.CMD_PAK_WRITE => {
            if (joybus.format_ok(buf, 35, 1)) {
                buf[rx] = ~pak_crc(buf[5 .. 5 + PAK_CHUNK_SIZE]);
            }
        },
        else => {},
    }
}
