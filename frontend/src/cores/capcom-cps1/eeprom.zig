pub const SIZE: usize = 128;

const READ_COMMAND = [4]u8{ 0, 1, 1, 0 };
const WRITE_COMMAND = [4]u8{ 0, 1, 0, 1 };
const ERASE_COMMAND = [4]u8{ 0, 1, 1, 1 };

pub var data: [SIZE]u8 = @splat(0xFF);
pub var dirty: bool = false;
var address_bits: usize = 7;
var word_bits: usize = 8;

var serial: [40]u8 = @splat(0);
var serial_count: usize = 0;
var data_bits: u32 = 0;
var clock_count: u32 = 0;
var latch: bool = false;
var selected: bool = false;
var clock_line: bool = false;
var sending: bool = false;

pub fn reset(wide: bool) void {
    address_bits = 7;
    word_bits = 8;
    if (wide) {
        address_bits = 6;
        word_bits = 16;
    }
    serial_count = 0;
    sending = false;
    latch = false;
    selected = false;
    clock_line = false;
    data_bits = 0;
    clock_count = 0;
}

pub fn load(bytes: []const u8) void {
    @memset(&data, 0xFF);
    var count = bytes.len;
    if (count > SIZE) {
        count = SIZE;
    }
    @memcpy(data[0..count], bytes[0..count]);
    dirty = false;
}

pub fn take_dirty() bool {
    const result = dirty;
    dirty = false;
    return result;
}

fn prefix_matches(command: *const [4]u8, length: usize) bool {
    if (length != 4) {
        return false;
    }
    for (0..4) |index| {
        if (serial[index] != command[index]) {
            return false;
        }
    }
    return true;
}

fn value_of(start: usize, count: usize) u32 {
    var result: u32 = 0;
    for (0..count) |index| {
        result = (result << 1) | serial[start + index];
    }
    return result;
}

fn load_word(address: u32) u32 {
    if (word_bits == 8) {
        return data[address];
    }
    return data[address * 2] | (@as(u32, data[address * 2 + 1]) << 8);
}

fn store_word(address: u32, value: u32) void {
    if (word_bits == 8) {
        data[address] = @intCast(value & 0xFF);
        return;
    }
    data[address * 2] = @intCast(value & 0xFF);
    data[address * 2 + 1] = @intCast((value >> 8) & 0xFF);
}

fn write_bit(bit: bool) void {
    if (serial_count >= serial.len - 1) {
        return;
    }
    serial[serial_count] = @intFromBool(bit);
    serial_count = serial_count + 1;
    if (serial_count > address_bits and prefix_matches(&READ_COMMAND, serial_count - address_bits)) {
        const address = value_of(serial_count - address_bits, address_bits);
        data_bits = load_word(address);
        clock_count = 0;
        sending = true;
        serial_count = 0;
    } else if (serial_count > address_bits and prefix_matches(&ERASE_COMMAND, serial_count - address_bits)) {
        const address = value_of(serial_count - address_bits, address_bits);
        store_word(address, 0xFFFF);
        dirty = true;
        serial_count = 0;
    } else if (serial_count > address_bits + word_bits and prefix_matches(&WRITE_COMMAND, serial_count - address_bits - word_bits)) {
        const address = value_of(serial_count - word_bits - address_bits, address_bits);
        store_word(address, value_of(serial_count - word_bits, word_bits));
        dirty = true;
        serial_count = 0;
    }
}

pub fn read() u32 {
    if (sending) {
        return (data_bits >> @as(u5, @intCast(word_bits))) & 1;
    }
    return 1;
}

pub fn write(clock: bool, chip_select: bool, bit: bool) void {
    latch = bit;
    selected = chip_select;
    if (!selected) {
        serial_count = 0;
        sending = false;
    }
    if (!clock_line and clock) {
        if (selected) {
            if (sending) {
                data_bits = (data_bits << 1) | 1;
                clock_count = clock_count + 1;
            } else {
                write_bit(latch);
            }
        }
    }
    clock_line = clock;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &data,
        &dirty,
        &address_bits,
        &word_bits,
        &serial,
        &serial_count,
        &data_bits,
        &clock_count,
        &latch,
        &selected,
        &clock_line,
        &sending,
    });
}
