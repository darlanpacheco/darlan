pub const Controller = struct {
    connected: bool = false,
    buttons: [2]u8 = @splat(0),
    axes: [2][2]u8 = @splat(@splat(128)),
    analog: bool = false,
    locked: bool = false,
    configuring: bool = false,
    selected: bool = false,
    phase: u32 = 0,
    bit: u32 = 0,
    received: u32 = 0,
    command: u32 = 0,
    reply: [8]u8 = @splat(0),
    position: u32 = 0,
    count: u32 = 0,
    rumble: [6]u8 = @splat(0xff),

    pub fn power(c: *Controller) void {
        const connected = c.connected;
        c.* = .{ .connected = connected };
    }

    pub fn select(c: *Controller, state: bool) void {
        if (!c.selected and state) {
            c.phase = 0;
            c.bit = 0;
            c.position = 0;
            c.count = 0;
        }
        c.selected = state;
    }

    fn one(c: *Controller, value: u8) void {
        c.reply[0] = value;
        c.position = 0;
        c.count = 1;
    }

    fn five(c: *Controller, values: [5]u8) void {
        @memcpy(c.reply[0..5], &values);
        c.position = 0;
        c.count = 5;
    }

    fn report(c: *Controller, at: usize, sticks: bool) void {
        c.reply[at] = ~c.buttons[0];
        c.reply[at + 1] = ~c.buttons[1];
        var count: u32 = @intCast(at + 2);
        if (sticks) {
            c.reply[at + 2] = c.axes[1][0];
            c.reply[at + 3] = c.axes[1][1];
            c.reply[at + 4] = c.axes[0][0];
            c.reply[at + 5] = c.axes[0][1];
            count = count + 4;
        }
        c.position = 0;
        c.count = count;
    }

    pub fn clock(c: *Controller, line: u32, delay: *i32) u32 {
        var result: u32 = 1;
        delay.* = 0;
        if (!c.selected or !c.connected) {
            return 1;
        }
        if (c.count != 0) {
            result = (c.reply[c.position] >> @intCast(c.bit)) & 1;
        }
        c.received = (c.received & ~(@as(u32, 1) << @intCast(c.bit))) | (line << @intCast(c.bit));
        c.bit = (c.bit + 1) & 0x7;
        if (c.bit == 0) {
            if (c.count != 0) {
                c.position = c.position + 1;
                c.count = c.count - 1;
            }
            c.step();
            if (c.count != 0) {
                delay.* = 0x40;
            }
        }
        return result;
    }

    fn stop(c: *Controller) void {
        c.phase = 0xffff;
    }

    fn step(c: *Controller) void {
        const value = c.received & 0xff;
        switch (c.phase) {
            0 => {
                if (value != 0x01) {
                    c.stop();
                    return;
                }
                c.one(if (c.configuring) 0xf3 else if (c.analog) 0x73 else 0x41);
                c.phase = if (c.configuring) 101 else 1;
            },
            1 => {
                c.command = value;
                if (value == 0x42) {
                    c.one(0x5a);
                    c.phase = 0x4200;
                } else if (value == 0x43) {
                    c.reply[0] = 0x5a;
                    c.report(1, c.analog);
                    c.phase = 2;
                } else {
                    c.stop();
                }
            },
            2 => {
                if (c.command == 0x43 and c.position == 2 and value == 0x01) {
                    c.configuring = true;
                    c.stop();
                }
            },
            101 => {
                if (value >= 0x40 and value <= 0x4f) {
                    c.command = value;
                    c.one(0x5a);
                    c.phase = value << 8;
                } else {
                    c.count = 0;
                    c.stop();
                }
            },
            0x4200 => {
                c.report(0, c.analog or c.configuring);
                c.phase = 0x4201;
            },
            0xffff => {},
            else => {
                if (c.phase >= 0x4000) {
                    c.configure(@intCast(value));
                }
            },
        }
    }

    fn configure(c: *Controller, value: u8) void {
        const command = c.phase >> 8;
        const index = c.phase & 0xff;
        if (command == 0x4d) {
            if (index == 0) {
                if (value != 0) {
                    c.stop();
                    return;
                }
                c.one(c.rumble[0]);
            } else {
                if (index < 6) {
                    c.one(c.rumble[index]);
                }
                if (index <= 6) {
                    c.rumble[index - 1] = value;
                }
            }
            c.phase = if (index < 6) c.phase + 1 else 0xffff;
            return;
        }
        if (index == 0) {
            if (command != 0x42 and value != 0) {
                c.stop();
                return;
            }
            c.one(if (command == 0x45) 0x01 else 0x00);
            c.phase = c.phase + 1;
            return;
        }
        if (command == 0x44 and index == 2) {
            if (value == 0x02) {
                c.locked = false;
            } else if (value == 0x03) {
                c.locked = true;
            }
            c.stop();
            return;
        }
        var answer: [5]u8 = @splat(0);
        switch (command) {
            0x43 => {
                if (value == 0) {
                    c.configuring = false;
                }
            },
            0x44 => {
                c.five(answer);
                c.phase = c.phase + 1;
                if (value <= 1) {
                    c.analog = value == 1;
                }
                return;
            },
            0x45 => answer = .{ 0x02, @intFromBool(c.analog), 0x02, 0x01, 0x00 },
            0x46 => {
                if (value == 0) {
                    answer = .{ 0x00, 0x01, 0x02, 0x00, 0x0a };
                } else if (value == 1) {
                    answer = .{ 0x00, 0x01, 0x01, 0x01, 0x14 };
                }
            },
            0x47 => {
                if (value == 0) {
                    answer = .{ 0x00, 0x02, 0x00, 0x01, 0x00 };
                }
            },
            0x48 => {
                if (value <= 1) {
                    answer = .{ 0x00, 0x00, 0x00, 0x01, 0x00 };
                }
            },
            0x4c => {
                if (value == 0) {
                    answer = .{ 0x00, 0x00, 0x04, 0x00, 0x00 };
                } else if (value == 1) {
                    answer = .{ 0x00, 0x00, 0x07, 0x00, 0x00 };
                }
            },
            else => {},
        }
        c.five(answer);
        c.stop();
    }
};
