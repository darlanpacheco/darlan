const std = @import("std");
const memory = @import("memory.zig");

pub const DEVICE_RTC: u32 = 1;
pub const DEVICE_GPIO: u32 = DEVICE_RTC;

pub const REGISTER_DATA: u32 = 0xC4;
pub const REGISTER_DIRECTION: u32 = 0xC6;
pub const REGISTER_CONTROL: u32 = 0xC8;

const RTC_RESET: u32 = 0;
const RTC_DATETIME: u32 = 2;
const RTC_FORCE_IRQ: u32 = 3;
const RTC_CONTROL: u32 = 4;
const RTC_TIME: u32 = 6;

const rtc_bytes = [8]i32{ 0, 0, 7, 0, 1, 0, 3, 0 };

pub var devices: u32 = 0;
pub var clock_seconds: i64 = 0;

var read_write: u32 = 0;
var write_latch: u32 = 0;
var pin_state: u32 = 0;
var direction: u32 = 0;

var rtc_bytes_remaining: i32 = 0;
var rtc_bits_read: u32 = 0;
var rtc_bits: u32 = 0;
var rtc_command_active: bool = false;
var rtc_sck_edge: bool = true;
var rtc_sio_output: u32 = 1;
var rtc_command: u32 = 0;
var rtc_control: u32 = 0x40;
var rtc_time: [7]u8 = @splat(0);

pub fn is_register(address: u32) bool {
    return address == REGISTER_DATA or address == REGISTER_DIRECTION or address == REGISTER_CONTROL;
}

pub fn clear() void {
    devices = 0;
}

pub fn start_rtc() void {
    devices = devices | DEVICE_RTC;
    rtc_bytes_remaining = 0;
    rtc_bits_read = 0;
    rtc_bits = 0;
    rtc_command_active = false;
    rtc_sck_edge = true;
    rtc_sio_output = 1;
    rtc_command = 0;
    rtc_control = 0x40;
    rtc_time = @splat(0);
}

pub fn reset() void {
    read_write = 0;
    write_latch = 0;
    pin_state = 0;
    direction = 0;
}

fn store_rom(offset: u32, value: u32) void {
    if (memory.rom.len > REGISTER_CONTROL + 1) {
        memory.write_16(memory.rom, offset, value);
    }
}

pub fn write(address: u32, value: u32) void {
    if (address == REGISTER_DATA) {
        write_latch = value & 0xF;
        pin_state = pin_state & ~direction;
        pin_state = pin_state | (write_latch & direction);
        read_pins();
    } else if (address == REGISTER_DIRECTION) {
        direction = value & 0xF;
        pin_state = pin_state & ~direction;
        pin_state = pin_state | (write_latch & direction);
        read_pins();
    } else if (address == REGISTER_CONTROL) {
        read_write = value & 1;
    }

    if (read_write != 0) {
        store_rom(REGISTER_DATA, pin_state);
        store_rom(REGISTER_DIRECTION, direction);
        store_rom(REGISTER_CONTROL, read_write);
    } else {
        store_rom(REGISTER_DATA, 0);
        store_rom(REGISTER_DIRECTION, 0);
        store_rom(REGISTER_CONTROL, 0);
    }
}

fn read_pins() void {
    if (devices & DEVICE_RTC != 0) {
        rtc_read_pins();
    }
}

fn output_pins(pins: u32) void {
    pin_state = pin_state & direction;
    pin_state = pin_state | (pins & ~direction & 0xF);

    if (read_write != 0) {
        store_rom(REGISTER_DATA, pin_state);
    }
}

fn get_command(command: u32) u32 {
    return (command >> 4) & 7;
}

fn is_reading(command: u32) bool {
    return command & 0x80 != 0;
}

fn rtc_read_pins() void {
    output_pins(pin_state & 2);

    if (pin_state & 4 == 0) {
        rtc_bits_read = 0;
        rtc_bytes_remaining = 0;
        rtc_command_active = false;
        rtc_command = 0;
        rtc_sck_edge = true;
        rtc_sio_output = 1;
        output_pins(2);
        return;
    }

    const bit_mask = @as(u32, 1) << @intCast(rtc_bits_read & 31);

    if (!rtc_command_active) {
        output_pins(2);
        if (pin_state & 1 == 0) {
            rtc_bits = rtc_bits & ~bit_mask;
            rtc_bits = rtc_bits | (((pin_state & 2) >> 1) << @intCast(rtc_bits_read & 31));
        }
        if (!rtc_sck_edge and pin_state & 1 != 0) {
            rtc_bits_read = rtc_bits_read + 1;
            if (rtc_bits_read == 8) {
                rtc_begin_command();
            }
        }
    } else if (!is_reading(rtc_command)) {
        output_pins(2);
        if (pin_state & 1 == 0) {
            rtc_bits = rtc_bits & ~bit_mask;
            rtc_bits = rtc_bits | (((pin_state & 2) >> 1) << @intCast(rtc_bits_read & 31));
        }
        if (!rtc_sck_edge and pin_state & 1 != 0) {
            if (((rtc_bits >> @intCast(rtc_bits_read & 31)) & 1) ^ ((pin_state & 2) >> 1) != 0) {
                rtc_bits = rtc_bits & ~bit_mask;
            }
            rtc_bits_read = rtc_bits_read + 1;
            if (rtc_bits_read == 8) {
                rtc_process_byte();
            }
        }
    } else {
        if (rtc_sck_edge and pin_state & 1 == 0) {
            rtc_sio_output = rtc_output();
            rtc_bits_read = rtc_bits_read + 1;
            if (rtc_bits_read == 8) {
                rtc_bytes_remaining = rtc_bytes_remaining - 1;
                if (rtc_bytes_remaining <= 0) {
                    rtc_bytes_remaining = rtc_bytes[get_command(rtc_command)];
                }
                rtc_bits_read = 0;
            }
        }
        output_pins(rtc_sio_output << 1);
    }

    rtc_sck_edge = pin_state & 1 != 0;
}

fn rtc_begin_command() void {
    const command = rtc_bits;

    if (command & 0xF == 0x06) {
        rtc_command = command;
        rtc_bytes_remaining = rtc_bytes[get_command(command)];
        rtc_command_active = true;

        const kind = get_command(command);
        if (kind == RTC_RESET) {
            rtc_control = 0;
        } else if (kind == RTC_DATETIME or kind == RTC_TIME) {
            rtc_update_clock();
        }
    }

    rtc_bits = 0;
    rtc_bits_read = 0;
}

fn rtc_process_byte() void {
    if (get_command(rtc_command) == RTC_CONTROL) {
        rtc_control = rtc_bits;
    }

    rtc_bits = 0;
    rtc_bits_read = 0;
    rtc_bytes_remaining = rtc_bytes_remaining - 1;
    if (rtc_bytes_remaining <= 0) {
        rtc_bytes_remaining = rtc_bytes[get_command(rtc_command)];
    }
}

fn rtc_output() u32 {
    var output_byte: u32 = 0xFF;
    const kind = get_command(rtc_command);

    if (kind == RTC_CONTROL) {
        output_byte = rtc_control;
    } else if (kind == RTC_DATETIME or kind == RTC_TIME) {
        const index = 7 - rtc_bytes_remaining;
        if (index >= 0 and index < 7) {
            output_byte = rtc_time[@intCast(index)];
        }
    }

    return (output_byte >> @intCast(rtc_bits_read & 7)) & 1;
}

fn to_bcd(value: u32) u8 {
    return @intCast((value % 10) + (((value / 10) % 10) << 4));
}

fn rtc_update_clock() void {
    var seconds = clock_seconds;
    if (seconds < 0) {
        seconds = 0;
    }

    const epoch_seconds: std.time.epoch.EpochSeconds = .{ .secs = @intCast(seconds) };
    const epoch_day = epoch_seconds.getEpochDay();
    const year_day = epoch_day.calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day_seconds = epoch_seconds.getDaySeconds();

    const hours: u32 = day_seconds.getHoursIntoDay();
    const weekday: u32 = @intCast(@mod(epoch_day.day + 4, 7));
    const year: u32 = year_day.year;

    rtc_time[0] = to_bcd(@mod(year, 100));
    rtc_time[1] = to_bcd(month_day.month.numeric());
    rtc_time[2] = to_bcd(@as(u32, month_day.day_index) + 1);
    rtc_time[3] = to_bcd(weekday);

    if (rtc_control & 0x40 != 0) {
        rtc_time[4] = to_bcd(hours);
    } else {
        rtc_time[4] = to_bcd(hours % 12);
    }

    rtc_time[5] = to_bcd(day_seconds.getMinutesIntoHour());
    rtc_time[6] = to_bcd(day_seconds.getSecondsIntoMinute());
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &devices,
        &clock_seconds,
        &read_write,
        &write_latch,
        &pin_state,
        &direction,
        &rtc_bytes_remaining,
        &rtc_bits_read,
        &rtc_bits,
        &rtc_command_active,
        &rtc_sck_edge,
        &rtc_sio_output,
        &rtc_command,
        &rtc_control,
        &rtc_time,
    });
}
