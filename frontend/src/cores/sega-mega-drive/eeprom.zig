const State = enum { standby, wait_stop, slave_address, word_7, word_high, word_low, write_data, read_data };

pub const Kind = struct {
    address_bits: u32,
    size_mask: u32,
    page_mask: u32,
    sda_in: u32,
    sda_out: u32,
    scl: u32,
    sda_in_bit: u5,
    sda_out_bit: u5,
    scl_bit: u5,
};

pub const acclaim_24c02_old = Kind{ .address_bits = 8, .size_mask = 0xFF, .page_mask = 0xFF, .sda_in = 0x200001, .sda_out = 0x200001, .scl = 0x200001, .sda_in_bit = 0, .sda_out_bit = 1, .scl_bit = 1 };
pub const acclaim_24c02 = Kind{ .address_bits = 8, .size_mask = 0xFF, .page_mask = 0xFF, .sda_in = 0x200001, .sda_out = 0x200001, .scl = 0x200000, .sda_in_bit = 0, .sda_out_bit = 0, .scl_bit = 0 };
pub const acclaim_24c04 = Kind{ .address_bits = 8, .size_mask = 0x1FF, .page_mask = 0x1FF, .sda_in = 0x200001, .sda_out = 0x200001, .scl = 0x200000, .sda_in_bit = 0, .sda_out_bit = 0, .scl_bit = 0 };
pub const acclaim_24c16 = Kind{ .address_bits = 8, .size_mask = 0x7FF, .page_mask = 0x7FF, .sda_in = 0x200001, .sda_out = 0x200001, .scl = 0x200000, .sda_in_bit = 0, .sda_out_bit = 0, .scl_bit = 0 };
pub const acclaim_24c65 = Kind{ .address_bits = 16, .size_mask = 0x1FFF, .page_mask = 0x1FFF, .sda_in = 0x200001, .sda_out = 0x200001, .scl = 0x200000, .sda_in_bit = 0, .sda_out_bit = 0, .scl_bit = 0 };
pub const ea_24c01 = Kind{ .address_bits = 7, .size_mask = 0x7F, .page_mask = 0x7F, .sda_in = 0x200001, .sda_out = 0x200001, .scl = 0x200001, .sda_in_bit = 7, .sda_out_bit = 7, .scl_bit = 6 };
pub const sega_24c01 = Kind{ .address_bits = 7, .size_mask = 0x7F, .page_mask = 0x7F, .sda_in = 0x200001, .sda_out = 0x200001, .scl = 0x200001, .sda_in_bit = 0, .sda_out_bit = 0, .scl_bit = 1 };
pub const codemasters_24c08 = Kind{ .address_bits = 8, .size_mask = 0x3FF, .page_mask = 0x3FF, .sda_in = 0x300000, .sda_out = 0x380001, .scl = 0x300000, .sda_in_bit = 0, .sda_out_bit = 7, .scl_bit = 1 };
pub const codemasters_24c16 = Kind{ .address_bits = 8, .size_mask = 0x7FF, .page_mask = 0x7FF, .sda_in = 0x300000, .sda_out = 0x380001, .scl = 0x300000, .sda_in_bit = 0, .sda_out_bit = 7, .scl_bit = 1 };
pub const codemasters_24c65 = Kind{ .address_bits = 16, .size_mask = 0x1FFF, .page_mask = 0x1FFF, .sda_in = 0x300000, .sda_out = 0x380001, .scl = 0x300000, .sda_in_bit = 0, .sda_out_bit = 7, .scl_bit = 1 };

pub var kind: Kind = sega_24c01;
var memory: []u8 = &.{};

var sda: u32 = 1;
var scl: u32 = 1;
var old_sda: u32 = 1;
var old_scl: u32 = 1;
var cycles: u32 = 0;
var read_write: u32 = 0;
var slave_mask: u32 = 0;
var word_address: u32 = 0;
var state: State = .standby;

pub fn reset(chip: Kind, storage: []u8) void {
    kind = chip;
    memory = storage;
    sda = 1;
    old_sda = 1;
    scl = 1;
    old_scl = 1;
    state = .standby;
    cycles = 0;
    read_write = 0;
    slave_mask = 0;
    word_address = 0;
}

fn detect_start() void {
    if (old_scl != 0 and scl != 0 and old_sda != 0 and sda == 0) {
        cycles = 0;
        slave_mask = 0;
        if (kind.address_bits == 7) {
            word_address = 0;
            state = .word_7;
        } else {
            state = .slave_address;
        }
    }
}

fn detect_stop() void {
    if (old_scl != 0 and scl != 0 and old_sda == 0 and sda != 0) {
        state = .standby;
    }
}

fn bit(position: u32) u32 {
    return @as(u32, 1) << @as(u5, @intCast(position & 31));
}

fn set_address_bit(position: u32) void {
    if (old_sda != 0) {
        word_address = word_address | bit(position);
    } else {
        word_address = word_address & ~bit(position);
    }
}

fn line_value(line: u32, line_bit: u5, address: u32, data: u32, word: bool, previous: u32) u32 {
    if (word) {
        if (line == address) {
            return (data >> (8 + line_bit)) & 1;
        }
        if (line == (address | 1)) {
            return (data >> line_bit) & 1;
        }
    } else if (line == address) {
        return (data >> line_bit) & 1;
    }
    return previous;
}

pub fn write(address: u32, data: u32, word: bool) void {
    sda = line_value(kind.sda_in, kind.sda_in_bit, address, data, word, old_sda);
    scl = line_value(kind.scl, kind.scl_bit, address, data, word, old_scl);
    const rising = old_scl == 0 and scl != 0;
    const falling = old_scl != 0 and scl == 0;
    switch (state) {
        .standby => {
            detect_start();
            detect_stop();
        },
        .wait_stop => detect_stop(),
        .word_7 => {
            detect_start();
            detect_stop();
            if (rising and cycles == 0) {
                cycles = 1;
            }
            if (falling and cycles > 0) {
                if (cycles < 8) {
                    word_address = word_address | (old_sda << @as(u5, @intCast(7 - cycles)));
                } else if (cycles == 8) {
                    read_write = old_sda;
                } else {
                    cycles = 0;
                    word_address = word_address & kind.size_mask;
                    state = if (read_write != 0) .read_data else .write_data;
                }
                cycles = cycles + 1;
            }
        },
        .slave_address => {
            detect_start();
            detect_stop();
            if (rising and cycles == 0) {
                cycles = 1;
            }
            if (falling and cycles > 0) {
                if (cycles > 4 and cycles < 8) {
                    if (kind.address_bits == 16 or kind.size_mask < bit(15 - cycles)) {
                        slave_mask = slave_mask | (old_sda << @as(u5, @intCast(7 - cycles)));
                    } else {
                        set_address_bit(15 - cycles);
                    }
                } else if (cycles == 8) {
                    read_write = old_sda;
                } else if (cycles > 8) {
                    cycles = 0;
                    if (kind.address_bits == 16) {
                        state = if (read_write != 0) .read_data else .word_high;
                        slave_mask = 0;
                    } else {
                        state = if (read_write != 0) .read_data else .word_low;
                        slave_mask = (slave_mask << 8) & 0xFFFF;
                    }
                }
                cycles = cycles + 1;
            }
        },
        .word_high => {
            detect_start();
            detect_stop();
            if (falling) {
                if (cycles < 9) {
                    if (kind.size_mask + 1 < bit(17 - cycles)) {
                        slave_mask = slave_mask >> 1;
                    } else {
                        set_address_bit(16 - cycles);
                    }
                    cycles = cycles + 1;
                } else {
                    cycles = 1;
                    state = .word_low;
                }
            }
        },
        .word_low => {
            detect_start();
            detect_stop();
            if (falling) {
                if (cycles < 9) {
                    if (kind.size_mask + 1 < bit(9 - cycles)) {
                        slave_mask = slave_mask >> 1;
                    } else {
                        set_address_bit(8 - cycles);
                    }
                    cycles = cycles + 1;
                } else {
                    cycles = 1;
                    word_address = word_address & kind.size_mask;
                    state = .write_data;
                }
            }
        },
        .read_data => {
            detect_start();
            detect_stop();
            if (falling) {
                if (cycles < 9) {
                    cycles = cycles + 1;
                } else {
                    cycles = 1;
                    if (old_sda != 0) {
                        state = .wait_stop;
                    }
                }
            }
        },
        .write_data => {
            detect_start();
            detect_stop();
            if (falling) {
                if (cycles < 9) {
                    const at = (slave_mask | word_address) & kind.size_mask;
                    const mask: u8 = @truncate(bit(8 - cycles));
                    if (old_sda != 0) {
                        memory[at] = memory[at] | mask;
                    } else {
                        memory[at] = memory[at] & ~mask;
                    }
                    if (cycles == 8) {
                        word_address = (word_address & (0xFFFF - kind.page_mask)) | ((word_address + 1) & kind.page_mask);
                    }
                    cycles = cycles + 1;
                } else {
                    cycles = 1;
                }
            }
        },
    }
    old_scl = scl;
    old_sda = sda;
}

pub fn read(word: bool) u32 {
    var out = sda;
    switch (state) {
        .read_data => {
            if (cycles < 9) {
                const at = (slave_mask | word_address) & kind.size_mask;
                out = (@as(u32, memory[at]) >> @as(u5, @intCast((8 -% cycles) & 31))) & 1;
                if (cycles == 8) {
                    word_address = (word_address + 1) & kind.size_mask;
                }
            }
        },
        .slave_address, .word_7, .word_high, .word_low, .write_data => {
            if (cycles == 9) {
                out = 0;
            }
        },
        else => {},
    }
    if (word and (kind.sda_out & 1) == 0) {
        return out << (kind.sda_out_bit + 8);
    }
    return out << kind.sda_out_bit;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &kind,
        &sda,
        &scl,
        &old_sda,
        &old_scl,
        &cycles,
        &read_write,
        &slave_mask,
        &word_address,
        &state,
    });
}
