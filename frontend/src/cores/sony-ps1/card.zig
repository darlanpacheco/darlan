pub const SIZE = 0x20000;

pub var data: [SIZE]u8 = @splat(0);
pub var changed = false;

var fresh = true;
var selected = false;
var phase: i32 = 0;
var bit: u32 = 0;
var received: u32 = 0;
var command: u32 = 0;
var address: u32 = 0;
var checksum: u32 = 0;
var written_checksum: u32 = 0;
var reply: u32 = 0;
var pending = false;
var buffer: [128]u8 = @splat(0);

pub fn format() void {
    data = @splat(0);
    data[0x00] = 0x4d;
    data[0x01] = 0x43;
    data[0x7f] = 0x0e;
    for (1..16) |i| {
        const at = i * 0x80;
        data[at] = 0xa0;
        data[at + 0x08] = 0xff;
        data[at + 0x09] = 0xff;
        data[at + 0x7f] = 0xa0;
    }
    for (16..36) |i| {
        const at = i * 0x80;
        @memset(data[at..][0..4], 0xff);
        data[at + 0x08] = 0xff;
        data[at + 0x09] = 0xff;
    }
}

pub fn power() void {
    fresh = true;
    selected = false;
    phase = 0;
    bit = 0;
    received = 0;
    command = 0;
    address = 0;
    checksum = 0;
    written_checksum = 0;
    reply = 0;
    pending = false;
    buffer = @splat(0);
}

pub fn select(state: bool) void {
    if (!selected and state) {
        phase = 0;
        bit = 0;
        pending = false;
    }
    selected = state;
}

fn send(value: u32) void {
    reply = value & 0xff;
    pending = true;
}

fn next(value: u32) void {
    send(value);
    phase = phase + 1;
}

fn finish(value: u32) void {
    send(value);
    phase = -1;
}

pub fn clock(line: u32, delay: *i32) u32 {
    var result: u32 = 1;
    delay.* = 0;
    if (!selected) {
        return 1;
    }
    if (pending) {
        result = (reply >> @intCast(bit)) & 1;
    }
    received = (received & ~(@as(u32, 1) << @intCast(bit))) | (line << @intCast(bit));
    bit = (bit + 1) & 0x7;
    if (bit == 0) {
        pending = false;
        step();
        if (pending) {
            delay.* = 0x100;
        }
    }
    return result;
}

fn step() void {
    const value = received & 0xff;
    switch (phase) {
        0 => {
            if (value != 0x81) {
                phase = -1;
            } else {
                next(if (fresh) 0x08 else 0x00);
            }
        },
        1 => {
            command = value;
            if (command == 'R' or command == 'W') {
                next(0x5a);
            } else {
                phase = -1;
            }
        },
        2 => next(0x5d),
        3 => {
            send(0x00);
            phase = if (command == 'R') 1000 else 2000;
        },
        1000 => {
            address = value << 8;
            next(value);
        },
        1001 => {
            address = address | value;
            next('\\');
        },
        1002 => {
            if (address >= SIZE >> 7) {
                address = 0xffff;
            }
            checksum = 0;
            next(']');
        },
        1003 => {
            checksum = checksum ^ (address >> 8);
            next(address >> 8);
        },
        1004 => {
            checksum = checksum ^ (address & 0xff);
            send(address);
            phase = if (address == 0xffff) -1 else 1024;
        },
        1024...1151 => {
            const byte = data[(address << 7) + @as(u32, @intCast(phase - 1024))];
            checksum = checksum ^ byte;
            next(byte);
        },
        1152 => next(checksum),
        1153 => finish('G'),
        2000 => {
            checksum = value;
            address = value << 8;
            next(value);
        },
        2001 => {
            checksum = checksum ^ value;
            address = address | value;
            send(value);
            phase = 2048;
        },
        2048...2175 => {
            checksum = checksum ^ value;
            buffer[@intCast(phase - 2048)] = @intCast(value);
            next(value);
        },
        2176 => {
            written_checksum = value;
            next('\\');
        },
        2177 => next(']'),
        2178 => store(),
        else => {},
    }
}

fn store() void {
    if (checksum != written_checksum) {
        finish('N');
        return;
    }
    if (address >= SIZE >> 7) {
        finish(0xff);
        return;
    }
    fresh = false;
    const target = data[address << 7 ..][0..128];
    for (target, buffer) |*byte, value| {
        if (byte.* != value) {
            byte.* = value;
            changed = true;
        }
    }
    finish('G');
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &data,
        &changed,
        &fresh,
        &selected,
        &phase,
        &bit,
        &received,
        &command,
        &address,
        &checksum,
        &written_checksum,
        &reply,
        &pending,
        &buffer,
    });
}
