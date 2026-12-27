const audio = @import("cdaudio.zig");
const disc = @import("disc.zig");
const events = @import("events.zig");
const irq = @import("irq.zig");
const spu = @import("spu.zig");

const SECOND = 33868800;
const DATA_READY = 1;
const COMPLETE = 2;
const ACKNOWLEDGE = 3;
const DATA_END = 4;
const DISC_ERROR = 5;

const Drive = enum { standby, paused, stopped, seeking, seeking_logical, seeking_header, playing, reading };

const minimum_arguments = [32]u8{ 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0 };
const maximum_arguments = [32]u8{ 0, 0, 3, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 1, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0 };

var selector: u32 = 0;
var arguments: [16]u8 = @splat(0);
var argument_write: u32 = 0;
var argument_read: u32 = 0;
var argument_latch: u8 = 0;
var received: [32]u8 = @splat(0);
var received_count: u32 = 0;
var results: [16]u8 = @splat(0);
var result_count: u32 = 0;
var result_write: u32 = 0;
var result_read: u32 = 0;
var data: [4096]u8 = @splat(0);
var data_read: u32 = 0;
var data_count: u32 = 0;
var sector_data: [2340]u8 = @splat(0);
var sector_size: u32 = 0;
var pipe: [2][2352]u8 = @splat(@splat(0));
var pipe_position: u32 = 0;
var pipe_count: u32 = 0;
var subchannel: [12]u8 = @splat(0);
var header: [12]u8 = @splat(0);
var header_valid = false;
var flags: u8 = 0;
var enabled: u8 = 0;
var ready_counter: i32 = 0;
var filter_file: u8 = 0;
var filter_channel: u8 = 0;
var pending: u8 = 0;
var pending_phase: i32 = 0;
var pending_counter: i32 = 0;
var spu_counter: i32 = 768;
var mode: u8 = 0x20;
var drive: Drive = .stopped;
var after_seek: Drive = .stopped;
var forward = false;
var backward = false;
var play_track: i32 = 0;
var sector_counter: i32 = 0;
var hold_position = false;
var current: i32 = 0;
var sectors_read: u32 = 0;
var async_irq: u8 = 0;
var async_results: [8]u8 = @splat(0);
var async_count: u32 = 0;
var seek_target: i32 = 0;
var seek_retries: u32 = 0;
var seek_finished: i32 = 0;
var command_location: i32 = 0;
var location_dirty = true;
var disc_changed = true;
var startup_delay: i32 = 0;
var report_frame: u8 = 0;
var report_delay: i32 = 0;
var pending_volume: [2][2]u8 = @splat(@splat(0));
var random_state: u32 = 123456789;
var last_timestamp: i32 = 0;

pub fn power() void {
    spu.power();
    pipe = @splat(@splat(0));
    sector_data = @splat(0);
    random_state = 123456789;
    soft_reset();
    hold_position = false;
    startup_delay = if (disc.present) SECOND else 0;
    spu_counter = spu.update(0);
    last_timestamp = 0;
}

fn soft_reset() void {
    audio.clear();
    report_frame = 0;
    report_delay = 0;
    pending_volume = .{ .{ 0x80, 0 }, .{ 0, 0x80 } };
    audio.volume = pending_volume;
    audio.muted = false;
    selector = 0;
    arguments = @splat(0);
    argument_write = 0;
    argument_read = 0;
    argument_latch = 0;
    received = @splat(0);
    received_count = 0;
    begin_results();
    ready_counter = 0;
    flags = 0;
    enabled = 0;
    update_irq();
    data_read = 0;
    data_count = 0;
    sector_size = 0;
    pipe_position = 0;
    pipe_count = 0;
    sectors_read = 0;
    subchannel = @splat(0);
    header = @splat(0);
    filter_file = 0;
    filter_channel = 0;
    pending = 0;
    pending_phase = 0;
    pending_counter = 0;
    mode = 0x20;
    header_valid = false;
    seek_finished = -1;
    drive = .stopped;
    clear_async();
    after_seek = .stopped;
    seek_retries = 0;
    forward = false;
    backward = false;
    play_track = 0;
    sector_counter = 0;
    current = 0;
    seek_target = 0;
    command_location = 0;
    location_dirty = true;
    disc_changed = true;
}

pub fn reset_time() void {
    last_timestamp = 0;
}

fn random(limit: u32) i32 {
    random_state = random_state ^ (random_state << 13);
    random_state = random_state ^ (random_state >> 17);
    random_state = random_state ^ (random_state << 5);
    return @intCast(random_state % (limit + 1));
}

fn update_irq() void {
    irq.set(irq.CD, flags & (enabled & 0x1f) != 0);
}

fn write_irq(value: u8) void {
    ready_counter = 2000;
    flags = (flags & 0x10) | value;
    update_irq();
}

fn begin_results() void {
    result_count = 0;
    result_write = 0;
    result_read = 0;
    results = @splat(0);
}

fn result(value: u8) void {
    results[result_write] = value;
    result_write = (result_write + 1) & 0xf;
    result_count = (result_count + 1) & 0x1f;
}

fn read_result() u8 {
    const value = results[result_read];
    result_read = (result_read + 1) & 0xf;
    result_count = (result_count -% 1) & 0x1f;
    return value;
}

fn seeking() bool {
    return drive == .seeking or drive == .seeking_logical or drive == .seeking_header;
}

fn status(failed: bool) u8 {
    var value: u8 = 0;
    if (drive == .playing) {
        value = value | 0x80;
    }
    if (drive == .reading) {
        value = value | 0x20;
    }
    if (seeking()) {
        value = value | 0x40;
    }
    if (!disc.present or disc_changed) {
        value = value | 0x10;
    }
    if (drive != .stopped) {
        value = value | 0x02;
    }
    if (failed) {
        value = value | 0x01;
    }
    disc_changed = false;
    return value;
}

fn acknowledge() void {
    result(status(false));
    write_irq(ACKNOWLEDGE);
}

fn complete() void {
    result(status(false));
    write_irq(COMPLETE);
}

fn fail(code: u8) void {
    result(status(true));
    result(code);
    write_irq(DISC_ERROR);
}

fn disc_ready() bool {
    if (!disc.present or startup_delay > 0) {
        fail(0x80);
        return false;
    }
    return true;
}

fn clear_async() void {
    async_count = 0;
    async_irq = 0;
}

fn check_async() void {
    if (async_irq != 0 and ready_counter <= 0) {
        begin_results();
        for (async_results[0..async_count]) |value| {
            result(value);
        }
        write_irq(async_irq);
        clear_async();
    }
}

fn set_async(kind: u8, values: []const u8) void {
    clear_async();
    async_count = @intCast(values.len);
    @memcpy(async_results[0..values.len], values);
    async_irq = kind;
    check_async();
}

fn flush_pipe() void {
    pipe_position = 0;
    pipe_count = 0;
    sectors_read = 0;
}

fn sector_time() i32 {
    return @divTrunc(SECOND, @as(i32, if (mode & 0x80 != 0) 150 else 75));
}

fn seek_time(initial: i32, target: i32, motor: bool, pause_state: bool) i32 {
    var from = initial;
    var time: i64 = 0;
    if (!motor) {
        from = 0;
        time = SECOND;
    }
    const distance: i64 = @abs(from - target);
    time = time + @max(@divTrunc(distance * SECOND * 1000, 72 * 60 * 75 * 1000), 20000);
    if (distance >= 2250) {
        time = time + SECOND * 300 / 1000;
    } else if (pause_state) {
        time = time + @as(i64, 1237952) * @as(i64, if (mode & 0x80 != 0) 1 else 2);
    } else if (distance >= 3 and distance < 12) {
        time = time + sector_time() * 4;
    }
    time = time + random(25000);
    return @intCast(@min(time, 0x7fffffff));
}

fn seek_from_here() i32 {
    return seek_time(current, seek_target, drive != .stopped, drive == .paused);
}

fn pre_seek(target: i32) void {
    var scratch: [2352]u8 = undefined;
    current = target;
    seek_retries = 128;
    disc.read(target, &scratch, &subchannel);
}

fn report() void {
    var peak: u32 = 0;
    const right: u32 = subchannel[8] & 0x01;
    for (0..588) |i| {
        const at = i * 4 + right * 2;
        const sample: i16 = @bitCast(@as(u16, pipe_new[at]) | (@as(u16, pipe_new[at + 1]) << 8));
        peak = @max(peak, @min(@abs(@as(i32, sample)), 32767));
    }
    peak = peak | (right << 15);
    var values = [8]u8{ status(false), subchannel[1], subchannel[2], subchannel[7], subchannel[8], subchannel[9], @truncate(peak), @truncate(peak >> 8) };
    if (subchannel[9] & 0x10 != 0) {
        values[3] = subchannel[3];
        values[4] = subchannel[4] | 0x80;
        values[5] = subchannel[5];
    }
    set_async(DATA_READY, &values);
}

var pipe_new: [2352]u8 = @splat(0);

fn seek_missed() void {
    if (seek_retries == 0) {
        hold_position = false;
        drive = .standby;
        seek_finished = -1;
    } else {
        seek_retries = seek_retries - 1;
    }
}

fn seek_done() void {
    drive = after_seek;
    seek_finished = 1;
    report_delay = 24000000;
}

fn deliver(sector: *const [2352]u8) void {
    if (subchannel[0] & 0x40 != 0) {
        if (drive == .seeking_header or drive == .reading or (hold_position and (drive == .paused or drive == .standby))) {
            @memcpy(&header, sector[12..24]);
            header_valid = true;
            if (drive == .seeking_header) {
                if (position_of(&header) == seek_target) {
                    seek_done();
                } else {
                    seek_missed();
                }
            }
        }
        if (drive != .reading) {
            return;
        }
        if (mode & 0x40 != 0 and sector[15] == 0x2 and sector[18] & 0x64 == 0x64) {
            const wanted = sector[18] & 0x04 != 0 and (mode & 0x08 == 0 or (sector[16] == filter_file and sector[17] == filter_channel));
            if (wanted and !audio.busy()) {
                audio.xa(sector);
            }
            return;
        }
        var offset: u32 = if (mode & 0x20 != 0) 0 else 12;
        var size: u32 = if (mode & 0x20 != 0) 2340 else 2048;
        if (mode & 0x10 != 0) {
            offset = 12;
            size = 2328;
        }
        @memcpy(sector_data[0..size], sector[12 + offset ..][0..size]);
        sector_size = size;
        set_async(DATA_READY, &.{status(false)});
        return;
    }
    if (drive == .seeking_header) {
        if (mode & 0x01 != 0) {
            seek_done();
        } else {
            seek_missed();
        }
    }
    if ((drive == .reading and mode & 0x01 != 0) or drive == .playing) {
        if (!audio.busy()) {
            audio.cdda(sector, subchannel[0] & 0x40 != 0, if (mode & 0x80 != 0) 2 else 1);
        }
    }
}

fn from_bcd(value: u8) i32 {
    return @as(i32, value >> 4) * 10 + (value & 0xf);
}

fn position_of(bytes: []const u8) i32 {
    return from_bcd(bytes[0]) * 60 * 75 + from_bcd(bytes[1]) * 75 + from_bcd(bytes[2]) - 150;
}

fn play_sector() void {
    if (current >= disc.leadout + 300 and current >= 75 * 60 * 75 - 150) {
        seek_finished = -1;
        drive = .stopped;
        flush_pipe();
        return;
    }
    disc.read(current, &pipe_new, &subchannel);
    if (subchannel[1] == 0xaa and (drive == .playing or (drive == .reading and subchannel[0] & 0x40 == 0 and mode & 0x01 != 0))) {
        header_valid = false;
        seek_target = current;
        drive = .paused;
        flush_pipe();
        set_async(DATA_END, &.{status(false)});
        return;
    }
    if (drive == .playing) {
        if (mode & 0x02 != 0) {
            if (play_track == -1) {
                play_track = subchannel[1];
            }
            if (subchannel[1] != play_track) {
                set_async(DATA_END, &.{status(false)});
                seek_target = current;
                drive = .paused;
                flush_pipe();
                sector_counter = 0;
                return;
            }
        }
        if (mode & 0x04 != 0 and report_delay <= 0 and ((subchannel[9] >> 4) != report_frame or forward or backward)) {
            report();
            report_frame = subchannel[9] >> 4;
        }
    }
    if (pipe_count >= 2) {
        pipe_count = pipe_count - 1;
        deliver(&pipe[pipe_position]);
    }
    @memcpy(&pipe[pipe_position], &pipe_new);
    pipe_position = pipe_position ^ 1;
    pipe_count = pipe_count + 1;
    sector_counter = sector_counter + sector_time();
    if (drive == .playing and forward) {
        current = current + 12;
    } else if (drive == .playing and backward) {
        current = @max(current - 12, 0);
    } else {
        current = current + 1;
    }
    if (drive == .paused or drive == .standby) {
        if (current >= seek_target + @as(i32, if (hold_position) 2 else 0)) {
            current = @max(-150, current - 9);
        }
    } else {
        sectors_read = sectors_read +% 1;
    }
}

fn drive_event() void {
    if (drive == .seeking) {
        current = seek_target;
        hold_position = false;
        seek_done();
        if (drive == .paused or drive == .standby) {
            current = @max(-150, current - 9);
        }
        sector_counter = sector_time();
    } else if (drive == .seeking_logical) {
        current = seek_target;
        hold_position = true;
        drive = .seeking_header;
    }
    if (drive == .paused or drive == .standby or drive == .reading or drive == .playing or drive == .seeking_header) {
        play_sector();
    }
}

fn command_event() void {
    var delay: i32 = 0;
    if (pending_phase == -1) {
        if (argument_read != argument_write) {
            next_argument();
            pending_phase = 0;
            delay = 1815;
        } else {
            pending_phase = 1;
            delay = 8500;
        }
    } else if (pending_phase == 0) {
        if (received_count < 32) {
            received[received_count] = argument_latch;
            received_count = received_count + 1;
        }
        if (argument_read != argument_write) {
            next_argument();
            delay = 1815;
        } else {
            pending_phase = 1;
            delay = 8500;
        }
    } else if (pending_phase >= 2) {
        begin_results();
        delay = second_part();
    } else {
        begin_results();
        if (pending == 0 or pending >= 0x1f or pending == 0x17 or pending == 0x18) {
            fail(0x40);
        } else if (received_count < minimum_arguments[pending] or received_count > maximum_arguments[pending]) {
            fail(0x20);
        } else {
            delay = execute(received_count);
            pending_phase = 2;
        }
        received_count = 0;
    }
    if (delay == 0) {
        pending_counter = 0;
    } else {
        pending_counter = pending_counter + delay;
    }
}

fn next_argument() void {
    argument_latch = arguments[argument_read & 0xf];
    argument_read = (argument_read + 1) & 0x1f;
}

fn second_part() i32 {
    switch (pending) {
        0x07, 0x08 => {
            sector_counter = 0;
            complete();
        },
        0x09, 0x12, 0x1e => complete(),
        0x0a, 0x15, 0x16 => return seek_part(),
        0x1a => identify(),
        else => {},
    }
    return 0;
}

fn seek_part() i32 {
    if (seeking()) {
        return @max(sector_counter, 256);
    }
    if (seek_finished != 0) {
        begin_results();
        if (seek_finished < 0) {
            result(status(false) | 0x04);
            result(0x04);
            write_irq(DISC_ERROR);
        } else {
            complete();
        }
    }
    return 0;
}

fn identify() void {
    if (disc.playstation) {
        result(status(false));
        result(0x00);
        result(0x20);
        result(0x00);
        for (disc.region) |value| {
            result(value);
        }
        write_irq(COMPLETE);
    } else {
        result(status(false) | 0x08);
        result(0x90);
        result(0x00);
        result(0x00);
        result(0xff);
        result(0x00);
        result(0x00);
        result(0x00);
        write_irq(DISC_ERROR);
    }
}

fn start_seek(target: Drive, then: Drive) void {
    pre_seek(seek_target);
    seek_finished = 0;
    drive = target;
    after_seek = then;
}

fn play(count: u32) void {
    if (!disc_ready()) {
        return;
    }
    clear_async();
    acknowledge();
    forward = false;
    backward = false;
    if (count != 0 and received[0] != 0) {
        const track: u32 = @intCast(@max(1, @min(from_bcd(received[0]), @as(i32, @intCast(disc.last_track)))));
        audio.clear();
        flush_pipe();
        play_track = @intCast(track);
        seek_target = disc.tracks[track].lba;
    } else if (location_dirty or drive != .playing) {
        audio.clear();
        flush_pipe();
        seek_target = if (location_dirty) command_location else current;
        play_track = -1;
    } else {
        location_dirty = false;
        return;
    }
    sector_counter = seek_from_here();
    header_valid = false;
    start_seek(.seeking, .playing);
    location_dirty = false;
}

fn read_data_command() void {
    if (!disc_ready()) {
        return;
    }
    if (!disc.playstation) {
        fail(0x40);
        return;
    }
    acknowledge();
    if ((drive == .seeking_logical or drive == .seeking_header) and seek_target == command_location and after_seek == .reading) {
        location_dirty = false;
        return;
    }
    if (location_dirty or drive != .reading) {
        clear_async();
        audio.clear();
        sector_size = 0;
        flush_pipe();
        if (location_dirty) {
            seek_target = command_location;
        } else if (drive != .paused and drive != .standby) {
            seek_target = current;
        }
        sector_counter = sector_time() +| seek_from_here();
        header_valid = false;
        start_seek(.seeking_logical, .reading);
    }
    location_dirty = false;
}

fn set_location() void {
    const m = received[0];
    const s = received[1];
    const f = received[2];
    if ((m & 0xf) > 9 or m > 0x99 or (s & 0xf) > 9 or s > 0x59 or (f & 0xf) > 9 or f > 0x74) {
        fail(0x10);
        return;
    }
    command_location = position_of(received[0..3]);
    location_dirty = true;
    acknowledge();
}

fn reset_command() i32 {
    acknowledge();
    audio.muted = false;
    mode = 0x20;
    command_location = 0;
    if (!disc.present or startup_delay > 0) {
        seek_finished = 1;
        return 70000;
    }
    if ((drive == .seeking_logical or drive == .seeking) and after_seek == .paused and seek_target == 0) {
        return 256;
    }
    audio.clear();
    sector_size = 0;
    flush_pipe();
    seek_target = 0;
    sector_counter = @max(random(3250000), seek_from_here());
    start_seek(if (hold_position) .seeking_logical else .seeking, .paused);
    clear_async();
    return 4100000;
}

fn pause() i32 {
    if (!disc_ready()) {
        return 0;
    }
    acknowledge();
    if (drive == .paused or drive == .stopped) {
        return 5000;
    }
    current = current - @as(i32, @intCast(@min(4, sectors_read)));
    flush_pipe();
    clear_async();
    seek_target = current;
    drive = .paused;
    sector_counter = sector_time();
    const delay = (1124584 + @divTrunc(@as(i64, current) * 42596, 75 * 60)) * @as(i64, if (mode & 0x80 != 0) 1 else 2);
    return @intCast(delay + random(100000));
}

fn track_position() void {
    if (!disc_ready()) {
        return;
    }
    var track: u32 = 100;
    const value = received[0];
    if (value != 0) {
        const number = from_bcd(value);
        if ((value & 0xf) > 9 or value > 0x99 or number < 1 or number > disc.last_track) {
            fail(0x10);
            return;
        }
        track = @intCast(number);
    }
    const frames = disc.tracks[track].lba + 150;
    result(status(false));
    result(disc.bcd(@divTrunc(frames, 75 * 60)));
    result(disc.bcd(@mod(@divTrunc(frames, 75), 60)));
    write_irq(ACKNOWLEDGE);
}

fn answer(values: []const u8) void {
    for (values) |value| {
        result(value);
    }
}

fn test_command() void {
    switch (received[0]) {
        0x00...0x03, 0x10...0x1a, 0x04 => acknowledge(),
        0x05 => {
            answer(&.{ 0, 0 });
            write_irq(ACKNOWLEDGE);
        },
        0x20 => {
            answer(&.{ 0x97, 0x01, 0x10, 0xc2 });
            write_irq(ACKNOWLEDGE);
        },
        0x21 => {
            answer(&.{0x01});
            write_irq(ACKNOWLEDGE);
        },
        0x22 => {
            answer("for U/C");
            write_irq(ACKNOWLEDGE);
        },
        0x23, 0x24 => {
            answer("CXD2545Q");
            write_irq(ACKNOWLEDGE);
        },
        0x25 => {
            answer("CXD1815Q");
            write_irq(ACKNOWLEDGE);
        },
        0x51 => answer(&.{ 0x01, 0x00, 0x00 }),
        0x75 => answer(&.{ 0x00, 0xc0, 0x00, 0x00 }),
        else => fail(0x10),
    }
}

fn execute(count: u32) i32 {
    switch (pending) {
        0x01 => acknowledge(),
        0x02 => set_location(),
        0x03 => play(count),
        0x04, 0x05 => {
            if (disc_ready()) {
                acknowledge();
                forward = pending == 0x04;
                backward = pending == 0x05;
            }
        },
        0x06, 0x1b => read_data_command(),
        0x07 => {
            if (disc_ready()) {
                if (drive != .stopped) {
                    fail(0x20);
                } else {
                    acknowledge();
                    audio.clear();
                    clear_async();
                    flush_pipe();
                    seek_target = current;
                    hold_position = false;
                    drive = .standby;
                    return SECOND / 10;
                }
            }
        },
        0x08 => {
            if (disc_ready()) {
                acknowledge();
                if (drive == .stopped) {
                    return 5000;
                }
                audio.clear();
                clear_async();
                flush_pipe();
                drive = .stopped;
                header_valid = false;
                return 33868;
            }
        },
        0x09 => return pause(),
        0x0a => return reset_command(),
        0x0b, 0x0c => {
            audio.muted = pending == 0x0b;
            acknowledge();
        },
        0x0d => {
            filter_file = received[0];
            filter_channel = received[1];
            acknowledge();
        },
        0x0e => {
            mode = received[0];
            acknowledge();
        },
        0x0f => {
            answer(&.{ status(false), mode, 0, filter_file, filter_channel });
            write_irq(ACKNOWLEDGE);
        },
        0x10 => {
            if (disc_ready()) {
                if (!header_valid) {
                    fail(0x80);
                } else {
                    answer(header[0..8]);
                    write_irq(ACKNOWLEDGE);
                }
            }
        },
        0x11 => {
            if (disc_ready()) {
                answer(&.{ subchannel[1], subchannel[2], subchannel[3], subchannel[4], subchannel[5], subchannel[7], subchannel[8], subchannel[9] });
                write_irq(ACKNOWLEDGE);
            }
        },
        0x12 => {
            acknowledge();
            return 44100 * 768 / 1000;
        },
        0x13 => {
            if (disc_ready()) {
                answer(&.{ status(false), 0x01, disc.bcd(@intCast(disc.last_track)) });
                write_irq(ACKNOWLEDGE);
            }
        },
        0x14 => track_position(),
        0x15, 0x16 => {
            if (disc_ready()) {
                acknowledge();
                seek_target = command_location;
                flush_pipe();
                sector_counter = seek_from_here();
                if (pending == 0x16) {
                    header_valid = false;
                }
                start_seek(if (pending == 0x15) .seeking_logical else .seeking, .standby);
                clear_async();
                return sector_counter;
            }
        },
        0x19 => test_command(),
        0x1a => {
            if (disc_ready()) {
                acknowledge();
                return 33868;
            }
        },
        0x1d => acknowledge(),
        0x1e => {
            header_valid = false;
            acknowledge();
            if (!disc_ready()) {
                return 26000;
            }
            const time = 30000000 + seek_time(current, 0, drive != .stopped, drive == .paused);
            seek_target = 0;
            hold_position = false;
            drive = .paused;
            clear_async();
            return time;
        },
        else => {},
    }
    return 0;
}

fn next_event() i32 {
    var next = spu_counter;
    if (sector_counter > 0) {
        next = @min(next, sector_counter);
    }
    if (pending_counter > 0) {
        next = @min(next, pending_counter);
    }
    if (flags & 0xf == 0 and ready_counter > 0) {
        next = @min(next, ready_counter);
    }
    if (startup_delay > 0) {
        next = @min(next, startup_delay);
    }
    return @max(next, 1);
}

pub fn update(timestamp: i32) i32 {
    var clocks = timestamp - last_timestamp;
    for (0..1 << 16) |_| {
        if (clocks <= 0) {
            break;
        }
        const chunk = @min(clocks, next_event());
        if (startup_delay > 0) {
            startup_delay = startup_delay - chunk;
            if (startup_delay <= 0) {
                seek_target = current;
                hold_position = false;
                drive = .paused;
                sector_counter = sector_time();
            }
        }
        if (flags & 0xf == 0 and ready_counter > 0) {
            ready_counter = ready_counter - chunk;
        }
        check_async();
        if (sector_counter > 0) {
            sector_counter = sector_counter - chunk;
            if (report_delay > 0) {
                report_delay = report_delay - chunk;
            }
            if (sector_counter <= 0) {
                drive_event();
            }
        }
        if (pending_counter > 0) {
            pending_counter = pending_counter - chunk;
            if (pending_counter <= 0) {
                if (ready_counter > 0) {
                    pending_counter = ready_counter;
                } else {
                    command_event();
                }
            }
        }
        spu_counter = spu.update(chunk);
        clocks = clocks - chunk;
    }
    last_timestamp = timestamp;
    return timestamp + next_event();
}

fn load_data() void {
    const size = if (sector_size == 0) 2340 else sector_size;
    @memcpy(data[0..size], sector_data[0..size]);
    if (sector_size == 0) {
        @memset(data[size..], 0);
        data_count = data.len;
    } else {
        data_count = size;
    }
    data_read = 0;
    sector_size = 0;
}

fn data_byte() u8 {
    if (data_count == 0) {
        return 0;
    }
    const value = data[data_read];
    data_read = (data_read + 1) & 0xfff;
    data_count = data_count - 1;
    return value;
}

pub fn write(timestamp: i32, address: u32, value: u32) void {
    const byte: u8 = @truncate(value);
    if (address & 0x3 == 0) {
        selector = byte & 0x3;
        return;
    }
    const register = selector * 3 + ((address & 0x3) - 1);
    _ = update(timestamp);
    switch (register) {
        0x00 => {
            pending_counter = 10500 + random(3000) + 1815;
            pending = byte;
            pending_phase = -1;
            received_count = 0;
        },
        0x01 => {
            arguments[argument_write & 0xf] = byte;
            argument_write = (argument_write + 1) & 0x1f;
        },
        0x02 => {
            if (byte & 0x80 != 0) {
                if (data_count == 0) {
                    load_data();
                }
            } else if (byte & 0x40 != 0) {
                for (0..4) |_| {
                    _ = data_byte();
                }
            } else {
                data_count = 0;
                data_read = 0;
            }
            if (byte & 0x20 != 0) {
                flags = flags | 0x10;
                update_irq();
            }
        },
        0x04 => {
            enabled = byte;
            update_irq();
        },
        0x05 => {
            flags = flags & ~byte;
            update_irq();
            if (byte & 0x80 != 0) {
                soft_reset();
            }
            if (byte & 0x40 != 0) {
                argument_write = 0;
                argument_read = 0;
            }
        },
        0x07 => pending_volume[0][0] = byte,
        0x08 => pending_volume[0][1] = byte,
        0x09 => pending_volume[1][1] = byte,
        0x0a => pending_volume[1][0] = byte,
        0x0b => {
            if (byte & 0x20 != 0) {
                audio.volume = pending_volume;
            }
        },
        else => {},
    }
    events.set(events.CDC, timestamp + next_event());
}

pub fn read(timestamp: i32, address: u32) u32 {
    _ = timestamp;
    switch (address & 0x3) {
        0 => {
            var value = selector;
            if (argument_write == argument_read) {
                value = value | 0x08;
            }
            if ((argument_write -% argument_read) & 0x10 == 0) {
                value = value | 0x10;
            }
            if (result_count != 0) {
                value = value | 0x20;
            }
            if (data_count != 0) {
                value = value | 0x40;
            }
            if (pending_counter > 0 and pending_phase <= 1) {
                value = value | 0x80;
            }
            return value;
        },
        1 => return read_result(),
        2 => return data_byte(),
        else => return if (selector & 0x1 != 0) 0xe0 | @as(u32, flags) else 0xff,
    }
}

pub fn dma_read() u32 {
    var value: u32 = 0;
    for (0..4) |i| {
        value = value | (@as(u32, data_byte()) << @intCast(i * 8));
    }
    return value;
}

pub fn audio_sample() [2]i32 {
    return audio.next();
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &selector,
        &arguments,
        &argument_write,
        &argument_read,
        &argument_latch,
        &received,
        &received_count,
        &results,
        &result_count,
        &result_write,
        &result_read,
        &data,
        &data_read,
        &data_count,
        &sector_data,
        &sector_size,
        &pipe,
        &pipe_position,
        &pipe_count,
        &subchannel,
        &header,
        &header_valid,
        &flags,
        &enabled,
        &ready_counter,
        &filter_file,
        &filter_channel,
        &pending,
        &pending_phase,
        &pending_counter,
        &spu_counter,
        &mode,
        &drive,
        &after_seek,
        &forward,
        &backward,
        &play_track,
        &sector_counter,
        &hold_position,
        &current,
        &sectors_read,
        &async_irq,
        &async_results,
        &async_count,
        &seek_target,
        &seek_retries,
        &seek_finished,
        &command_location,
        &location_dirty,
        &disc_changed,
        &startup_delay,
        &report_frame,
        &report_delay,
        &pending_volume,
        &random_state,
        &last_timestamp,
        &pipe_new,
    });
}
