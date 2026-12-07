const std = @import("std");
const kernel = @import("kernel.zig");
const services = @import("services.zig");
const util = @import("service_util.zig");
const set_sys = @import("set_sys.zig");
const Event = @import("service_event.zig").Event;

const Ctx = services.Ctx;

const MODULE: u32 = 116;
const RESULT_PERMISSION_DENIED: u32 = MODULE | (1 << 9);
const RESULT_CLOCK_MISMATCH: u32 = MODULE | (102 << 9);
const RESULT_CLOCK_UNINITIALIZED: u32 = MODULE | (103 << 9);
const RESULT_TIME_NOT_FOUND: u32 = MODULE | (200 << 9);
const RESULT_OVERFLOW: u32 = MODULE | (201 << 9);
const RESULT_TIME_ZONE_PARSE_FAILED: u32 = MODULE | (903 << 9);
const RESULT_TIME_ZONE_NOT_FOUND: u32 = MODULE | (989 << 9);
const RESULT_NOT_IMPLEMENTED: u32 = MODULE | (990 << 9);

const ONE_SECOND_NS: i64 = 1000000000;
const KIND_USER: u32 = 0;
const KIND_NETWORK: u32 = 1;
const KIND_LOCAL: u32 = 2;
const KIND_EPHEMERAL: u32 = 3;

const Uuid = [16]u8;

const TimePoint = struct {
    time_point: i64 = 0,
    id: Uuid = @splat(0),
};

const Context = struct {
    offset: i64 = 0,
    steady: TimePoint = .{},
};

fn uuid_equal(a: Uuid, b: Uuid) bool {
    for (0..16) |i| {
        if (a[i] != b[i]) {
            return false;
        }
    }
    return true;
}

fn context_equal(a: Context, b: Context) bool {
    return a.offset == b.offset and a.steady.time_point == b.steady.time_point and uuid_equal(a.steady.id, b.steady.id);
}

fn put64(bytes: []u8, offset: usize, value: i64) void {
    const raw: u64 = @bitCast(value);
    for (0..8) |i| {
        bytes[offset + i] = @truncate(raw >> @as(u6, @intCast(i * 8)));
    }
}

fn get64(bytes: []const u8, offset: usize) i64 {
    var raw: u64 = 0;
    for (0..8) |i| {
        raw = raw | (@as(u64, bytes[offset + i]) << @as(u6, @intCast(i * 8)));
    }
    return @bitCast(raw);
}

fn put_point(bytes: []u8, offset: usize, point: TimePoint) void {
    put64(bytes, offset, point.time_point);
    for (0..16) |i| {
        bytes[offset + 8 + i] = point.id[i];
    }
}

fn get_point(bytes: []const u8, offset: usize) TimePoint {
    var point: TimePoint = .{};
    point.time_point = get64(bytes, offset);
    for (0..16) |i| {
        point.id[i] = bytes[offset + 8 + i];
    }
    return point;
}

fn put_context(bytes: []u8, offset: usize, context: Context) void {
    put64(bytes, offset, context.offset);
    put_point(bytes, offset + 8, context.steady);
}

fn get_context(bytes: []const u8, offset: usize) Context {
    return .{ .offset = get64(bytes, offset), .steady = get_point(bytes, offset + 8) };
}

fn ticks_ns() i64 {
    return @intCast(kernel.now_ns());
}

fn wall_seconds() i64 {
    var ts: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.REALTIME, &ts);
    return @intCast(ts.sec);
}

const SteadyCore = struct {
    initialized: bool = false,
    reset_detected: bool = false,
    id: Uuid = @splat(0),
    rtc_offset: i64 = 0,
    internal_offset: i64 = 0,
    test_offset: i64 = 0,
    cached: i64 = 0,
    adj_rtc_offset: i64 = 0,
    adj_diff_scale: i64 = 0,
    adj_shift: i64 = 0,
    adj_lower: i64 = 0,
    adj_upper: i64 = 0,
    adj_id: Uuid = @splat(0),
};

var steady: SteadyCore = .{};

fn steady_raw_impl() i64 {
    const current = steady.rtc_offset + ticks_ns();
    const point = @max(current, steady.cached);
    steady.cached = point;
    return point;
}

fn steady_raw_time() i64 {
    return steady_raw_impl() + steady.test_offset + steady.internal_offset;
}

fn steady_time_point() TimePoint {
    var point: TimePoint = .{};
    point.time_point = @divTrunc(steady_raw_impl(), ONE_SECOND_NS);
    point.id = steady.id;
    point.time_point = point.time_point + @divTrunc(steady.test_offset, ONE_SECOND_NS);
    point.time_point = point.time_point + @divTrunc(steady.internal_offset, ONE_SECOND_NS);
    return point;
}

const SystemCore = struct {
    initialized: bool = false,
    context: Context = .{},
    writer_in_use: bool = false,
    writer_context: Context = .{},
    automatic_correction: bool = false,
    correction_point: TimePoint = .{},
    sufficient_accuracy: i64 = 0,
};

var cores: [4]SystemCore = @splat(.{});
var events: [4]Event = @splat(.{});
var correction_event: Event = .{};
var time_zone_event: Event = .{};
var shared_index: u32 = 0xFFFFFFFF;
var shared_base: u64 = 0;
var booted: bool = false;

var tz_initialized: bool = false;
var tz_name: [0x24]u8 = @splat(0);
var tz_point: TimePoint = .{};
var tz_count: u32 = 1;
var tz_rule_version: [0x10]u8 = @splat(0);

const SHARED_STEADY: u64 = 0x0;
const SHARED_LOCAL: u64 = 0x38;
const SHARED_NETWORK: u64 = 0x80;
const SHARED_AUTO: u64 = 0xC8;
const SHARED_ADJUST: u64 = 0xD0;

fn shared_write_atomic(base: u64, value_size: u64, bytes: []const u8) void {
    const value_offset: u64 = if (value_size == 1) 4 else 8;
    if (shared_base == 0) {
        return;
    }
    const address = shared_base + base;
    const counter: u32 = @intCast(kernel.memory.read(address, 4));
    const next = counter +% 1;
    _ = kernel.memory.write_bytes(address + value_offset + (next % 2) * value_size, bytes[0..@intCast(value_size)]);
    kernel.memory.write(address, 4, next);
}

fn shared_read_steady() TimePoint {
    var bytes: [0x18]u8 = @splat(0);
    if (shared_base != 0) {
        const address = shared_base + SHARED_STEADY;
        const counter: u32 = @intCast(kernel.memory.read(address, 4));
        _ = kernel.memory.read_bytes(address + 8 + (counter % 2) * 0x18, &bytes);
    }
    return get_point(&bytes, 0);
}

fn shared_set_steady(point: TimePoint) void {
    var bytes: [0x18]u8 = @splat(0);
    put_point(&bytes, 0, point);
    shared_write_atomic(SHARED_STEADY, 0x18, &bytes);
}

fn shared_set_context(base: u64, context: Context) void {
    var bytes: [0x20]u8 = @splat(0);
    put_context(&bytes, 0, context);
    shared_write_atomic(base, 0x20, &bytes);
}

fn shared_set_auto(value: bool) void {
    var bytes: [1]u8 = .{if (value) 1 else 0};
    shared_write_atomic(SHARED_AUTO, 1, &bytes);
}

fn shared_set_adjustment() void {
    var bytes: [0x38]u8 = @splat(0);
    put64(&bytes, 0, steady.adj_rtc_offset);
    put64(&bytes, 8, steady.adj_diff_scale);
    put64(&bytes, 16, steady.adj_shift);
    put64(&bytes, 24, steady.adj_lower);
    put64(&bytes, 32, steady.adj_upper);
    for (0..16) |i| {
        bytes[40 + i] = steady.adj_id[i];
    }
    shared_write_atomic(SHARED_ADJUST, 0x38, &bytes);
}

fn core_check_clock_source_matches(kind: u32) bool {
    const point = steady_time_point();
    return uuid_equal(core_context(kind).steady.id, point.id);
}

fn core_context(kind: u32) Context {
    if (kind == KIND_USER) {
        return user_context();
    }
    return cores[kind].context;
}

fn user_context() Context {
    if (!cores[KIND_USER].automatic_correction) {
        return cores[KIND_LOCAL].context;
    }
    if (!core_check_clock_source_matches(KIND_NETWORK)) {
        return cores[KIND_LOCAL].context;
    }
    const network = cores[KIND_NETWORK].context;
    set_context_and_write(KIND_LOCAL, network);
    return cores[KIND_LOCAL].context;
}

fn set_context_and_write(kind: u32, context: Context) void {
    cores[kind].context = context;
    switch (kind) {
        KIND_LOCAL => {
            write_context(kind, context, SHARED_LOCAL);
            _ = persist_context(set_sys.OFF_USER_CLOCK_CONTEXT, context);
        },
        KIND_NETWORK => {
            write_context(kind, context, SHARED_NETWORK);
            _ = persist_context(set_sys.OFF_NETWORK_CLOCK_CONTEXT, context);
        },
        KIND_EPHEMERAL => write_context(kind, context, 0),
        else => {},
    }
}

fn persist_context(offset: usize, context: Context) bool {
    var bytes: [0x20]u8 = @splat(0);
    put_context(&bytes, 0, context);
    const target = set_sys.slot(offset, 0x20);
    for (0..0x20) |i| {
        target[i] = bytes[i];
    }
    return true;
}

fn write_context(kind: u32, context: Context, shared_offset: u64) void {
    const core = &cores[kind];
    if (core.writer_in_use) {
        if (context_equal(context, core.writer_context)) {
            return;
        }
        core.writer_context = context;
    } else {
        core.writer_context = context;
        core.writer_in_use = true;
    }
    if (shared_offset != 0) {
        shared_set_context(shared_offset, context);
    }
    events[kind].signal();
}

fn core_current_time(kind: u32) struct { result: u32, time: i64 } {
    const point = steady_time_point();
    const context = core_context(kind);
    if (!uuid_equal(context.steady.id, point.id)) {
        return .{ .result = RESULT_CLOCK_MISMATCH, .time = 0 };
    }
    return .{ .result = 0, .time = context.offset + point.time_point };
}

fn core_set_current_time(kind: u32, time: i64) u32 {
    if (kind == KIND_USER) {
        return RESULT_NOT_IMPLEMENTED;
    }
    const point = steady_time_point();
    set_context_and_write(kind, .{ .offset = time - point.time_point, .steady = point });
    return 0;
}

fn random_uuid() Uuid {
    var id: Uuid = undefined;
    var state: u64 = @as(u64, @bitCast(wall_seconds())) ^ 0x9E3779B97F4A7C15;
    for (0..16) |i| {
        state = state *% 6364136223846793005 +% 1442695040888963407;
        id[i] = @truncate(state >> 56);
    }
    id[0] = id[0] | 1;
    return id;
}

fn boot() void {
    if (booted) {
        return;
    }
    booted = true;
    const handle = if (kernel.shared_create(0x1000)) |found| found else @panic("time shared memory error");
    const entry = if (kernel.handle_get(handle)) |found| found else @panic("time shared memory error");
    shared_index = entry.index;
    shared_base = kernel.shared[shared_index].base;

    const ext_id = set_sys.slot(set_sys.OFF_CLOCK_SOURCE_ID, 16);
    var external: Uuid = undefined;
    for (0..16) |i| {
        external[i] = ext_id[i];
    }
    const internal_offset_s = get64(set_sys.slot(set_sys.OFF_EXTERNAL_OFFSET, 8), 0);
    const rtc_s = wall_seconds();
    const boot_time = rtc_s * ONE_SECOND_NS - ticks_ns();
    var source: Uuid = undefined;
    var zero: Uuid = @splat(0);
    if (!uuid_equal(external, zero)) {
        source = external;
    } else {
        source = random_uuid();
    }
    if (!uuid_equal(source, external)) {
        for (0..16) |i| {
            ext_id[i] = source[i];
        }
    }
    zero = @splat(0);
    steady = .{ .initialized = true, .id = source, .rtc_offset = boot_time, .internal_offset = internal_offset_s * ONE_SECOND_NS, .test_offset = 0 };
    const raw = steady_raw_time();
    const base_time = raw - ticks_ns();
    shared_set_steady(.{ .time_point = base_time, .id = source });
    steady.adj_rtc_offset = ticks_ns();
    steady.adj_diff_scale = 0;
    steady.adj_shift = 0;
    steady.adj_lower = base_time;
    steady.adj_upper = base_time;
    steady.adj_id = source;
    shared_set_adjustment();

    const stored_user = get_context(set_sys.slot(set_sys.OFF_USER_CLOCK_CONTEXT, 0x20), 0);
    var epoch_time: i64 = days_from_civil(2023, 1, 1) * 86400;
    if (context_equal(stored_user, .{})) {
        epoch_time = rtc_s;
    }
    const point = steady_time_point();
    cores[KIND_LOCAL].initialized = true;
    if (uuid_equal(stored_user.steady.id, point.id)) {
        set_context_and_write(KIND_LOCAL, stored_user);
    } else {
        _ = core_set_current_time(KIND_LOCAL, epoch_time);
    }

    cores[KIND_NETWORK].context = cores[KIND_LOCAL].context;
    set_context_and_write(KIND_NETWORK, cores[KIND_LOCAL].context);
    cores[KIND_NETWORK].sufficient_accuracy = 43200 * 60 * ONE_SECOND_NS;
    cores[KIND_NETWORK].initialized = true;

    const auto_flag = set_sys.slot(set_sys.OFF_AUTO_CORRECTION, 1)[0] != 0;
    cores[KIND_USER].correction_point = get_point(set_sys.slot(set_sys.OFF_CORRECTION_UPDATED, 0x18), 0);
    set_automatic_correction(auto_flag);
    correction_event.signal();
    cores[KIND_USER].initialized = true;
    shared_set_auto(auto_flag);

    cores[KIND_EPHEMERAL].initialized = true;

    const name = set_sys.slot(set_sys.OFF_LOCATION_NAME, 0x24);
    for (0..0x24) |i| {
        tz_name[i] = name[i];
    }
    tz_point = get_point(set_sys.slot(set_sys.OFF_LOCATION_UPDATED, 0x18), 0);
    const version = "2024a";
    for (0..version.len) |i| {
        tz_rule_version[i] = version[i];
    }
    tz_initialized = true;
}

fn set_automatic_correction(value: bool) void {
    if (cores[KIND_USER].automatic_correction == value) {
        return;
    }
    if (!core_check_clock_source_matches(KIND_NETWORK)) {
        return;
    }
    set_context_and_write(KIND_LOCAL, cores[KIND_NETWORK].context);
    cores[KIND_USER].automatic_correction = value;
}

fn days_from_civil(year_in: i64, month: i64, day: i64) i64 {
    const year = if (month <= 2) year_in - 1 else year_in;
    const era = @divFloor(year, 400);
    const yoe = year - era * 400;
    const mp = if (month > 2) month - 3 else month + 9;
    const doy = @divFloor(153 * mp + 2, 5) + day - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

const Calendar = struct {
    year: i64 = 0,
    month: i64 = 0,
    day: i64 = 0,
    hour: i64 = 0,
    minute: i64 = 0,
    second: i64 = 0,
    day_of_week: i64 = 0,
    day_of_year: i64 = 0,
};

fn calendar_from_time(time: i64) Calendar {
    const days = @divFloor(time, 86400);
    const seconds = time - days * 86400;
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const day = doy - @divFloor(153 * mp + 2, 5) + 1;
    const month = if (mp < 10) mp + 3 else mp - 9;
    const year = yoe + era * 400 + (if (month <= 2) @as(i64, 1) else @as(i64, 0));
    return .{
        .year = year,
        .month = month,
        .day = day,
        .hour = @divFloor(seconds, 3600),
        .minute = @divFloor(@mod(seconds, 3600), 60),
        .second = @mod(seconds, 60),
        .day_of_week = @mod(days + 4, 7),
        .day_of_year = days - days_from_civil(year, 1, 1),
    };
}

fn put_calendar(bytes: []u8, offset: usize, calendar: Calendar) void {
    const year: u16 = @bitCast(@as(i16, @truncate(calendar.year)));
    bytes[offset] = @truncate(year);
    bytes[offset + 1] = @truncate(year >> 8);
    bytes[offset + 2] = @intCast(calendar.month);
    bytes[offset + 3] = @intCast(calendar.day);
    bytes[offset + 4] = @intCast(calendar.hour);
    bytes[offset + 5] = @intCast(calendar.minute);
    bytes[offset + 6] = @intCast(calendar.second);
}

fn put_additional(bytes: []u8, offset: usize, calendar: Calendar) void {
    put32(bytes, offset, @intCast(calendar.day_of_week));
    put32(bytes, offset + 4, @intCast(calendar.day_of_year));
    bytes[offset + 8] = 'U';
    bytes[offset + 9] = 'T';
    bytes[offset + 10] = 'C';
    put32(bytes, offset + 16, 0);
    put32(bytes, offset + 20, 0);
}

fn put32(bytes: []u8, offset: usize, value: u32) void {
    for (0..4) |i| {
        bytes[offset + i] = @truncate(value >> @as(u5, @intCast(i * 8)));
    }
}

fn to_calendar(time: i64, calendar_out: *[8]u8, additional_out: *[0x18]u8) u32 {
    const calendar = calendar_from_time(time);
    if (calendar.year < -32768 or calendar.year > 32767) {
        return RESULT_OVERFLOW;
    }
    put_calendar(calendar_out, 0, calendar);
    put_additional(additional_out, 0, calendar);
    return 0;
}

fn tz_is_utc(name: []const u8) bool {
    return name[0] == 'U' and name[1] == 'T' and name[2] == 'C' and name[3] == 0;
}

const SetupInfo = struct { local: bool, user: bool, network: bool, location: bool, steady: bool, uninit: bool };

fn setup_for(service: u32) SetupInfo {
    switch (service) {
        services.TIME + 1 => return .{ .local = true, .user = true, .network = false, .location = true, .steady = false, .uninit = false },
        services.TIME_R => return .{ .local = false, .user = false, .network = false, .location = false, .steady = true, .uninit = false },
        services.TIME + 2 => return .{ .local = false, .user = false, .network = true, .location = false, .steady = false, .uninit = false },
        else => return .{ .local = false, .user = false, .network = false, .location = false, .steady = false, .uninit = false },
    }
}

fn is_glue(service: u32) bool {
    return service != services.TIME + 2;
}

fn clock_data(kind: u32, can_write: bool, uninit: bool) u32 {
    return kind | (if (can_write) @as(u32, 0x10) else 0) | (if (uninit) @as(u32, 0x20) else 0);
}

fn open_clock(ctx: *Ctx, kind: u32, can_write: bool, uninit: bool) void {
    services.open_object(ctx, services.SYSTEM_CLOCK, clock_data(kind, can_write, uninit));
}

fn snapshot_impl(out: *[0xD0]u8, user: Context, network: Context, kind: u8) u32 {
    put_context(out, 0, user);
    put_context(out, 0x20, network);
    const point = steady_time_point();
    put_point(out, 0x90, point);
    out[0xCC] = if (cores[KIND_USER].automatic_correction) 1 else 0;
    if (!tz_initialized) {
        return RESULT_CLOCK_UNINITIALIZED;
    }
    for (0..0x24) |i| {
        out[0xA8 + i] = tz_name[i];
    }
    if (!uuid_equal(point.id, user.steady.id)) {
        return RESULT_CLOCK_MISMATCH;
    }
    const user_time = user.offset + point.time_point;
    put64(out, 0x40, user_time);
    var calendar: [8]u8 = undefined;
    var additional: [0x18]u8 = undefined;
    var result = to_calendar(user_time, &calendar, &additional);
    if (result != 0) {
        return result;
    }
    for (0..8) |i| {
        out[0x50 + i] = calendar[i];
    }
    for (0..0x18) |i| {
        out[0x60 + i] = additional[i];
    }
    var network_time: i64 = 0;
    if (uuid_equal(point.id, network.steady.id)) {
        network_time = network.offset + point.time_point;
    }
    put64(out, 0x48, network_time);
    result = to_calendar(network_time, &calendar, &additional);
    if (result != 0) {
        return result;
    }
    for (0..8) |i| {
        out[0x58 + i] = calendar[i];
    }
    for (0..0x18) |i| {
        out[0x78 + i] = additional[i];
    }
    out[0xCD] = kind;
    out[0xCE] = 0;
    out[0xCF] = 0;
    return 0;
}

fn write_snapshot(ctx: *Ctx, snapshot: *const [0xD0]u8) void {
    if (util.out_buffer(ctx)) |target| {
        const count: usize = @intCast(@min(target.size, 0xD0));
        _ = kernel.memory.write_bytes(target.address, snapshot[0..count]);
    }
}

fn in_snapshot(ctx: *Ctx, index: usize, out: *[0xD0]u8) bool {
    var descriptor: ?@import("ipc.zig").Descriptor = null;
    if (ctx.request.x_count > index) {
        descriptor = ctx.request.x[index];
    } else if (ctx.request.a_count > index) {
        descriptor = ctx.request.a[index];
    }
    const found = if (descriptor) |value| value else return false;
    if (found.size < 0xD0) {
        return false;
    }
    _ = kernel.memory.read_bytes(found.address, out);
    return true;
}

fn span_between_points(a: TimePoint, b: TimePoint, out: *i64) u32 {
    if (!uuid_equal(a.id, b.id)) {
        return MODULE | (901 << 9);
    }
    const sum = @addWithOverflow(a.time_point, std.math.maxInt(i64));
    const low = @addWithOverflow(a.time_point, std.math.minInt(i64));
    if (!(a.time_point >= 0 or (sum[1] != 0 or b.time_point <= sum[0]))) {
        return RESULT_OVERFLOW;
    }
    if (!(a.time_point < 0 or (low[1] != 0 or b.time_point >= low[0]))) {
        return RESULT_OVERFLOW;
    }
    out.* = b.time_point -% a.time_point;
    return 0;
}

pub fn static_service(ctx: *Ctx) void {
    boot();
    const setup = setup_for(ctx.service);
    const glue = is_glue(ctx.service);
    switch (ctx.request.command) {
        0 => open_clock(ctx, KIND_USER, setup.user, setup.uninit),
        1 => open_clock(ctx, KIND_NETWORK, setup.network, setup.uninit),
        2 => services.open_object(ctx, services.STEADY_CLOCK, (if (setup.steady) @as(u32, 1) else 0) | (if (setup.uninit) @as(u32, 2) else 0)),
        3 => services.open_object(ctx, services.TIME_ZONE, (if (setup.location) @as(u32, 1) else 0) | (if (glue) @as(u32, 2) else 0)),
        4 => open_clock(ctx, KIND_LOCAL, setup.local, setup.uninit),
        5 => open_clock(ctx, KIND_EPHEMERAL, setup.network, setup.uninit),
        20 => ctx.response.add_copy(kernel.handle_add(.shared_memory, shared_index)),
        50 => {
            if (!setup.steady) {
                ctx.response.result = RESULT_PERMISSION_DENIED;
                return;
            }
            if (!glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            const offset_ns: i64 = @bitCast(ctx.request.u64_at(ctx.request.param(0)));
            put64(set_sys.slot(set_sys.OFF_EXTERNAL_OFFSET, 8), 0, @divTrunc(offset_ns, ONE_SECOND_NS));
        },
        51 => {
            if (!glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            ctx.response.push64(@bitCast(wall_seconds()));
        },
        100 => {
            if (!cores[KIND_USER].initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            util.push_bool(ctx, cores[KIND_USER].automatic_correction);
        },
        101 => {
            if (!cores[KIND_USER].initialized or !steady.initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            if (!setup.user) {
                ctx.response.result = RESULT_PERMISSION_DENIED;
                return;
            }
            const value = ctx.request.raw[ctx.request.param(0)] != 0;
            set_automatic_correction(value);
            shared_set_auto(value);
            const point = steady_time_point();
            cores[KIND_USER].correction_point = point;
            set_sys.slot(set_sys.OFF_AUTO_CORRECTION, 1)[0] = if (value) 1 else 0;
            put_point(set_sys.slot(set_sys.OFF_CORRECTION_UPDATED, 0x18), 0, point);
            correction_event.signal();
        },
        102 => {
            if (!glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            ctx.response.push32(2023);
        },
        200 => {
            var sufficient = false;
            const core = &cores[KIND_NETWORK];
            if (core.initialized) {
                var span: i64 = 0;
                const point = steady_time_point();
                if (span_between_points(core.context.steady, point, &span) == 0) {
                    sufficient = span * ONE_SECOND_NS < core.sufficient_accuracy;
                }
            }
            util.push_bool(ctx, sufficient);
        },
        201 => {
            if (!cores[KIND_USER].initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            var bytes: [0x18]u8 = @splat(0);
            put_point(&bytes, 0, cores[KIND_USER].correction_point);
            ctx.response.push_bytes(&bytes);
        },
        300 => {
            if (!steady.initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            const context = get_context(ctx.request.raw[ctx.request.param(0)..][0..0x20], 0);
            const point = steady_time_point();
            if (!uuid_equal(point.id, context.steady.id)) {
                ctx.response.result = RESULT_CLOCK_MISMATCH;
                return;
            }
            ctx.response.push64(@bitCast((context.offset + point.time_point) - @divTrunc(ticks_ns(), ONE_SECOND_NS)));
        },
        400 => {
            const kind = ctx.request.raw[ctx.request.param(0)];
            var snapshot: [0xD0]u8 = @splat(0);
            const result = snapshot_impl(&snapshot, user_context(), cores[KIND_NETWORK].context, kind);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            write_snapshot(ctx, &snapshot);
        },
        401 => {
            const kind = ctx.request.raw[ctx.request.param(0)];
            const base = ctx.request.param(8);
            const user = get_context(ctx.request.raw[base..][0..0x20], 0);
            const network = get_context(ctx.request.raw[base + 0x20 ..][0..0x20], 0);
            var snapshot: [0xD0]u8 = @splat(0);
            const result = snapshot_impl(&snapshot, user, network, kind);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            write_snapshot(ctx, &snapshot);
        },
        500 => {
            var a: [0xD0]u8 = undefined;
            var b: [0xD0]u8 = undefined;
            if (!in_snapshot(ctx, 0, &a) or !in_snapshot(ctx, 1, &b)) {
                ctx.response.result = MODULE | (901 << 9);
                return;
            }
            const a_user = get_context(&a, 0);
            const b_user = get_context(&b, 0);
            const diff_s = b_user.offset - a_user.offset;
            if (context_equal(a_user, b_user) or !uuid_equal(a_user.steady.id, b_user.steady.id)) {
                ctx.response.push64(0);
                return;
            }
            if (a[0xCC] == 0 or b[0xCC] == 0) {
                ctx.response.push64(@bitCast(diff_s * ONE_SECOND_NS));
                return;
            }
            const a_network = get_context(&a, 0x20);
            const b_network = get_context(&b, 0x20);
            if (uuid_equal(a_network.steady.id, get_point(&a, 0x90).id) or uuid_equal(b_network.steady.id, get_point(&b, 0x90).id)) {
                ctx.response.push64(0);
                return;
            }
            ctx.response.push64(@bitCast(diff_s * ONE_SECOND_NS));
        },
        501 => {
            var a: [0xD0]u8 = undefined;
            var b: [0xD0]u8 = undefined;
            if (!in_snapshot(ctx, 0, &a) or !in_snapshot(ctx, 1, &b)) {
                ctx.response.result = MODULE | (901 << 9);
                return;
            }
            var seconds: i64 = 0;
            if (span_between_points(get_point(&a, 0x90), get_point(&b, 0x90), &seconds) != 0) {
                const a_network = get64(&a, 0x48);
                const b_network = get64(&b, 0x48);
                if (a_network == 0 or b_network == 0) {
                    ctx.response.result = RESULT_TIME_NOT_FOUND;
                    return;
                }
                seconds = b_network - a_network;
            }
            ctx.response.push64(@bitCast(seconds * ONE_SECOND_NS));
        },
        else => services.unhandled(ctx),
    }
}

pub fn system_clock(ctx: *Ctx) void {
    boot();
    const kind = ctx.data & 0xF;
    const can_write = (ctx.data & 0x10) != 0;
    const uninit = (ctx.data & 0x20) != 0;
    const core = &cores[kind];
    if (!uninit and !core.initialized and ctx.request.command != 4) {
        ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
        return;
    }
    switch (ctx.request.command) {
        0 => {
            const current = core_current_time(kind);
            if (current.result != 0) {
                ctx.response.result = current.result;
                return;
            }
            ctx.response.push64(@bitCast(current.time));
        },
        1 => {
            if (!can_write) {
                ctx.response.result = RESULT_PERMISSION_DENIED;
                return;
            }
            const time: i64 = @bitCast(ctx.request.u64_at(ctx.request.param(0)));
            const result = core_set_current_time(kind, time);
            if (result != 0) {
                ctx.response.result = result;
            }
        },
        2 => {
            var bytes: [0x20]u8 = @splat(0);
            put_context(&bytes, 0, core_context(kind));
            ctx.response.push_bytes(&bytes);
        },
        3 => {
            if (!can_write) {
                ctx.response.result = RESULT_PERMISSION_DENIED;
                return;
            }
            if (kind == KIND_USER) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            const context = get_context(ctx.request.raw[ctx.request.param(0)..][0..0x20], 0);
            set_context_and_write(kind, context);
        },
        4 => util.out_event(ctx, &events[kind]),
        else => services.unhandled(ctx),
    }
}

pub fn steady_clock(ctx: *Ctx) void {
    boot();
    const can_write = (ctx.data & 1) != 0;
    const uninit = (ctx.data & 2) != 0;
    if (!uninit and !steady.initialized) {
        ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
        return;
    }
    switch (ctx.request.command) {
        0 => {
            var bytes: [0x18]u8 = @splat(0);
            put_point(&bytes, 0, steady_time_point());
            ctx.response.push_bytes(&bytes);
        },
        2 => ctx.response.push64(@bitCast(steady.test_offset)),
        3 => {
            if (!can_write) {
                ctx.response.result = RESULT_PERMISSION_DENIED;
                return;
            }
            steady.test_offset = @bitCast(ctx.request.u64_at(ctx.request.param(0)));
        },
        100 => ctx.response.push64(@bitCast(wall_seconds())),
        101 => util.push_bool(ctx, steady.reset_detected),
        102 => ctx.response.push32(0),
        200 => ctx.response.push64(@bitCast(steady.internal_offset)),
        else => services.unhandled(ctx),
    }
}

fn name_arg(ctx: *Ctx, out: *[0x24]u8) void {
    const base = ctx.request.param(0);
    for (0..0x24) |i| {
        out[i] = ctx.request.raw[base + i];
    }
}

pub fn time_zone(ctx: *Ctx) void {
    boot();
    const can_write = (ctx.data & 1) != 0;
    const glue = (ctx.data & 2) != 0;
    switch (ctx.request.command) {
        0 => {
            if (!tz_initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            ctx.response.push_bytes(&tz_name);
        },
        1 => {
            if (!can_write) {
                ctx.response.result = RESULT_PERMISSION_DENIED;
                return;
            }
            if (!glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            var name: [0x24]u8 = undefined;
            name_arg(ctx, &name);
            if (!tz_is_utc(&name)) {
                ctx.response.result = RESULT_TIME_ZONE_NOT_FOUND;
                return;
            }
            set_location(name);
        },
        2 => {
            if (!tz_initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            ctx.response.push32(tz_count);
        },
        3 => {
            if (!glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            const index = ctx.request.u32_at(ctx.request.param(0));
            var count: u32 = 0;
            if (util.out_buffer(ctx)) |target| {
                if (index == 0 and target.size >= 0x24) {
                    var name: [0x24]u8 = @splat(0);
                    name[0] = 'U';
                    name[1] = 'T';
                    name[2] = 'C';
                    _ = kernel.memory.write_bytes(target.address, &name);
                    count = 1;
                }
            }
            ctx.response.push32(count);
        },
        4 => {
            if (!glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            var name: [0x24]u8 = undefined;
            name_arg(ctx, &name);
            if (!tz_is_utc(&name)) {
                ctx.response.result = RESULT_TIME_ZONE_NOT_FOUND;
                return;
            }
            write_zero_rule(ctx);
        },
        5 => {
            if (!tz_initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            ctx.response.push_bytes(&tz_rule_version);
        },
        6 => {
            if (!tz_initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            var bytes: [0x40]u8 = @splat(0);
            for (0..0x24) |i| {
                bytes[i] = tz_name[i];
            }
            put_point(&bytes, 0x28, tz_point);
            ctx.response.push_bytes(&bytes);
        },
        7 => {
            if (!can_write) {
                ctx.response.result = RESULT_PERMISSION_DENIED;
                return;
            }
            if (glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            var name: [0x24]u8 = undefined;
            name_arg(ctx, &name);
            if (!binary_is_tzif(ctx)) {
                ctx.response.result = RESULT_TIME_ZONE_PARSE_FAILED;
                return;
            }
            for (0..0x24) |i| {
                tz_name[i] = name[i];
            }
            tz_point = steady_time_point();
        },
        8 => {
            if (glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            if (!binary_is_tzif(ctx)) {
                ctx.response.result = RESULT_TIME_ZONE_PARSE_FAILED;
                return;
            }
            write_zero_rule(ctx);
        },
        20 => {
            if (!glue) {
                ctx.response.result = RESULT_NOT_IMPLEMENTED;
                return;
            }
            util.out_event(ctx, &time_zone_event);
        },
        100 => {
            const time: i64 = @bitCast(ctx.request.u64_at(ctx.request.param(0)));
            push_calendar(ctx, time);
        },
        101 => {
            if (!tz_initialized) {
                ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
                return;
            }
            const time: i64 = @bitCast(ctx.request.u64_at(ctx.request.param(0)));
            push_calendar(ctx, time);
        },
        201, 202 => to_posix(ctx),
        else => services.unhandled(ctx),
    }
}

fn set_location(name: [0x24]u8) void {
    for (0..0x24) |i| {
        tz_name[i] = name[i];
    }
    const target = set_sys.slot(set_sys.OFF_LOCATION_NAME, 0x24);
    for (0..0x24) |i| {
        target[i] = name[i];
    }
    tz_point = steady_time_point();
    put_point(set_sys.slot(set_sys.OFF_LOCATION_UPDATED, 0x18), 0, tz_point);
    time_zone_event.signal();
}

fn binary_is_tzif(ctx: *Ctx) bool {
    const source = if (util.in_buffer(ctx)) |found| found else return false;
    if (source.size < 4) {
        return false;
    }
    var magic: [4]u8 = undefined;
    _ = kernel.memory.read_bytes(source.address, &magic);
    return magic[0] == 'T' and magic[1] == 'Z' and magic[2] == 'i' and magic[3] == 'f';
}

fn write_zero_rule(ctx: *Ctx) void {
    if (util.out_buffer(ctx)) |target| {
        var i: u64 = 0;
        for (0..target.size) |_| {
            kernel.memory.write(target.address + i, 1, 0);
            i = i + 1;
        }
    }
}

fn push_calendar(ctx: *Ctx, time: i64) void {
    var calendar: [8]u8 = undefined;
    var additional: [0x18]u8 = undefined;
    const result = to_calendar(time, &calendar, &additional);
    if (result != 0) {
        ctx.response.result = result;
        return;
    }
    var bytes: [0x20]u8 = undefined;
    for (0..8) |i| {
        bytes[i] = calendar[i];
    }
    for (0..0x18) |i| {
        bytes[8 + i] = additional[i];
    }
    ctx.response.push_bytes(&bytes);
}

fn to_posix(ctx: *Ctx) void {
    if (ctx.request.command == 202 and !tz_initialized) {
        ctx.response.result = RESULT_CLOCK_UNINITIALIZED;
        return;
    }
    const base = ctx.request.param(0);
    const year: i64 = @as(i16, @bitCast(@as(u16, ctx.request.raw[base]) | (@as(u16, ctx.request.raw[base + 1]) << 8)));
    const month: i64 = @as(i8, @bitCast(ctx.request.raw[base + 2]));
    const day: i64 = @as(i8, @bitCast(ctx.request.raw[base + 3]));
    const hour: i64 = @as(i8, @bitCast(ctx.request.raw[base + 4]));
    const minute: i64 = @as(i8, @bitCast(ctx.request.raw[base + 5]));
    const second: i64 = @as(i8, @bitCast(ctx.request.raw[base + 6]));
    const time = days_from_civil(year, month, day) * 86400 + hour * 3600 + minute * 60 + second;
    const back = calendar_from_time(time);
    var count: u32 = 0;
    if (back.year == year and back.month == month and back.day == day and back.hour == hour and back.minute == minute and back.second == second and month >= 1 and month <= 12) {
        if (util.out_buffer(ctx)) |target| {
            if (target.size >= 8) {
                kernel.memory.write(target.address, 8, @bitCast(time));
                count = 1;
            }
        }
    }
    ctx.response.push32(count);
}
