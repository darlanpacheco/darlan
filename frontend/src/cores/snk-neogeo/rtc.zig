const TICKS_PER_SECOND: u32 = 12000000;

var seconds: u32 = 0;
var minutes: u32 = 0;
var hours: u32 = 0;
var day: u32 = 1;
var month: u32 = 1;
var year: u32 = 0;
var weekday: u32 = 0;
var mode: u32 = 0;
var tp_mode: u32 = 0;
var registers: [2]u32 = .{ 0, 0 };
var command: u32 = 0;
var count: u32 = 0;
var tp_count: u32 = 0;
var interval: u32 = TICKS_PER_SECOND / 64;
var tp: u32 = 0;
var previous_clock: bool = false;
var previous_strobe: bool = false;
var last_ticks: i64 = 0;

pub fn init(epoch_seconds: i64, ticks: i64) void {
    const total: i64 = if (epoch_seconds < 0) 0 else epoch_seconds;
    const days: i64 = @divTrunc(total, 86400);
    const remainder: i64 = total - days * 86400;
    hours = @intCast(@divTrunc(remainder, 3600));
    minutes = @intCast(@divTrunc(@mod(remainder, 3600), 60));
    seconds = @intCast(@mod(remainder, 60));
    weekday = @intCast(@mod(days + 4, 7));
    const shifted = days + 719468;
    const era = @divTrunc(shifted, 146097);
    const day_of_era = shifted - era * 146097;
    const year_of_era = @divTrunc(day_of_era - @divTrunc(day_of_era, 1460) + @divTrunc(day_of_era, 36524) - @divTrunc(day_of_era, 146096), 365);
    const day_of_year = day_of_era - (365 * year_of_era + @divTrunc(year_of_era, 4) - @divTrunc(year_of_era, 100));
    const month_index = @divTrunc(5 * day_of_year + 2, 153);
    day = @intCast(day_of_year - @divTrunc(153 * month_index + 2, 5) + 1);
    var civil_month = month_index + 3;
    var civil_year = year_of_era + era * 400;
    if (civil_month > 12) {
        civil_month = civil_month - 12;
        civil_year = civil_year + 1;
    }
    month = @intCast(civil_month);
    year = @intCast(@mod(civil_year, 100));
    registers = .{ 0, 0 };
    command = 0;
    mode = 0;
    tp_mode = 0;
    count = 0;
    tp_count = 0;
    interval = TICKS_PER_SECOND / 64;
    previous_clock = false;
    previous_strobe = false;
    tp = 0;
    last_ticks = ticks;
}

pub fn update(ticks: i64) void {
    const elapsed: u32 = @intCast(ticks - last_ticks);
    last_ticks = ticks;
    if (tp_mode != 2) {
        tp_count = tp_count +% elapsed;
        if (tp_mode == 1) {
            if (tp_count >= interval) {
                tp_mode = 0;
                tp_count = tp_count % interval;
                tp = @intFromBool(tp_count >= (interval >> 1));
            }
        } else {
            if (tp_count >= interval) {
                tp_count = tp_count % interval;
            }
            tp = @intFromBool(tp_count >= (interval >> 1));
        }
    }
    count = count +% elapsed;
    if (count >= TICKS_PER_SECOND) {
        count = count % interval;
        seconds = seconds + 1;
        if (seconds >= 60) {
            seconds = 0;
            minutes = minutes + 1;
            if (minutes >= 60) {
                minutes = 0;
                hours = hours + 1;
                if (hours >= 24) {
                    hours = 0;
                    weekday = weekday + 1;
                    if (weekday >= 7) {
                        weekday = 0;
                    }
                    var lengths = [13]u32{ 0, 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
                    if ((year & 3) == 0) {
                        lengths[2] = 29;
                    }
                    day = day + 1;
                    if (day > lengths[month]) {
                        day = 1;
                        month = month + 1;
                        if (month > 12) {
                            month = 1;
                            year = year + 1;
                            if (year >= 100) {
                                year = 0;
                            }
                        }
                    }
                }
            }
        }
    }
}

pub fn write(ticks: i64, clock: bool, strobe: bool, data: bool) void {
    update(ticks);
    if (strobe and !previous_strobe) {
        switch (command & 0x0F) {
            0x00 => {
                mode = 0;
                tp_mode = 0;
                interval = TICKS_PER_SECOND / 64;
                tp_count = tp_count % interval;
            },
            0x01 => mode = 1,
            0x02 => {
                mode = 2;
                seconds = (registers[0] & 0x0F) + ((registers[0] >> 4) & 0x0F) * 10;
                minutes = ((registers[0] >> 8) & 0x0F) + ((registers[0] >> 12) & 0x0F) * 10;
                hours = ((registers[0] >> 16) & 0x0F) + ((registers[0] >> 20) & 0x0F) * 10;
                day = ((registers[0] >> 24) & 0x0F) + ((registers[0] >> 28) & 0x0F) * 10;
                weekday = registers[1] & 0x0F;
                month = (registers[1] >> 4) & 0x0F;
                year = ((registers[1] >> 8) & 0x0F) + ((registers[1] >> 12) & 0x0F) * 10;
            },
            0x03 => {
                mode = 0;
                registers[0] = (seconds % 10) | ((seconds / 10) << 4) | ((minutes % 10) << 8) | ((minutes / 10) << 12) | ((hours % 10) << 16) | ((hours / 10) << 20) | ((day % 10) << 24) | ((day / 10) << 28);
                registers[1] = weekday | (month << 4) | ((year % 10) << 8) | ((year / 10) << 12);
            },
            0x04, 0x05, 0x06, 0x07 => {
                const rates = [4]u32{ 64, 256, 2048, 4096 };
                tp_mode = 0;
                interval = TICKS_PER_SECOND / rates[command & 3];
                tp_count = tp_count % interval;
            },
            0x08, 0x09, 0x0A, 0x0B => {
                const seconds_table = [4]u32{ 1, 10, 30, 60 };
                tp_mode = 0;
                interval = seconds_table[command & 3] * TICKS_PER_SECOND;
                tp_count = 0;
            },
            0x0C => {
                tp_mode = 1;
                tp = 1;
            },
            0x0D => tp_mode = 0,
            0x0E => tp_mode = 2,
            else => {},
        }
    }
    if (!strobe and clock and !previous_clock) {
        if (mode == 1) {
            registers[0] = registers[0] >> 1;
            if ((registers[1] & 1) != 0) {
                registers[0] = registers[0] | 0x80000000;
            }
            registers[1] = (registers[1] >> 1) & 0x7FFF;
            if ((command & 1) != 0) {
                registers[1] = registers[1] | 0x8000;
            }
        }
        command = (command >> 1) & 7;
        if (data) {
            command = command | 8;
        }
    }
    previous_clock = clock;
    previous_strobe = strobe;
}

pub fn read(ticks: i64) u32 {
    update(ticks);
    var out: u32 = 0;
    if (mode == 0) {
        out = @intFromBool(count >= (TICKS_PER_SECOND >> 1));
    } else {
        out = registers[0] & 1;
    }
    return (out << 1) | tp;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &seconds,
        &minutes,
        &hours,
        &day,
        &month,
        &year,
        &weekday,
        &mode,
        &tp_mode,
        &registers,
        &command,
        &count,
        &tp_count,
        &interval,
        &tp,
        &previous_clock,
        &previous_strobe,
        &last_ticks,
    });
}
