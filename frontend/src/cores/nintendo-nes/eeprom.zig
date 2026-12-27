const cart = @import("cart.zig");

const Phase = enum { stopped, slave, address, store, load, refused };

var phase: Phase = .stopped;
var model: u8 = 2;
var previous_sda = false;
var previous_scl = false;
var buffer: u32 = 0;
var bit: u32 = 0;
var output = true;
var read_write = false;
var location: u32 = 0;

pub fn size() usize {
    return if (model == 2) 256 else 128;
}

pub fn power(which: u8) void {
    model = which;
    previous_sda = false;
    previous_scl = false;
    buffer = 0;
    bit = 0;
    phase = .stopped;
    output = true;
    read_write = false;
    location = 0;
}

pub fn data() bool {
    return previous_sda and output;
}

fn acknowledge() void {
    const mask: u32 = @intCast(size() - 1);
    switch (phase) {
        .slave => {
            read_write = buffer & 1 != 0;
            if (buffer & 0xfe == 0xa0) {
                output = false;
            } else {
                phase = .stopped;
                output = true;
            }
        },
        .address => {
            if (model == 2) {
                location = buffer & mask;
            } else {
                location = (buffer >> 1) & mask;
                read_write = buffer & 1 != 0;
            }
            output = false;
        },
        .store => {
            cart.wram[location] = @truncate(buffer);
            location = (location & ~@as(u32, 3)) | ((location + 1) & 3);
            output = false;
        },
        .load => {
            location = (location + 1) & mask;
            output = true;
        },
        else => {},
    }
}

fn next_byte() void {
    bit = 0;
    buffer = 0;
    output = true;
    if (phase == .slave) {
        phase = if (read_write) .load else .address;
    } else if (phase == .address) {
        if (model == 2) {
            phase = .store;
        } else {
            phase = if (read_write) .load else .store;
        }
    }
    if (phase == .load) {
        buffer = cart.wram[location];
    }
}

fn clock_edge(scl: bool, sda: bool) void {
    if (scl and !previous_scl) {
        if (bit < 8) {
            if (phase != .load) {
                buffer = buffer | (@as(u32, @intFromBool(sda)) << @intCast(7 - bit));
            }
        } else if (bit == 8 and phase == .load and sda) {
            phase = .refused;
            output = true;
        }
        bit = bit + 1;
    }
    if (!scl and previous_scl) {
        if (bit == 8) {
            acknowledge();
        } else if (bit >= 9) {
            next_byte();
        }
        if (bit < 8 and phase == .load) {
            output = (buffer >> @intCast(7 - bit)) & 1 != 0;
        }
    }
}

pub fn bus(scl: bool, sda: bool) void {
    const listening = output or phase == .stopped or phase == .refused;
    if (listening and scl and previous_scl and previous_sda != sda) {
        if (!sda) {
            phase = if (model == 1) .address else .slave;
            bit = 0;
            buffer = 0;
        } else {
            phase = .stopped;
        }
        output = true;
    } else if (phase != .stopped and phase != .refused) {
        clock_edge(scl, sda);
    }
    previous_sda = sda;
    previous_scl = scl;
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &phase,
        &model,
        &previous_sda,
        &previous_scl,
        &buffer,
        &bit,
        &output,
        &read_write,
        &location,
    });
}
