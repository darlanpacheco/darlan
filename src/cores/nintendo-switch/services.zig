const kernel = @import("kernel.zig");
const ipc = @import("ipc.zig");
const pfs = @import("pfs.zig");
const nca = @import("nca.zig");
const nvdrv = @import("nvdrv.zig");
const vi = @import("vi.zig");
const gpu = @import("gpu.zig");

pub const Ctx = struct {
    session: *kernel.Session,
    session_index: u32 = 0,
    service: u32 = 0,
    request: *ipc.Request,
    response: *ipc.Response,
};

const Handler = *const fn (*Ctx) void;

pub const SM: u32 = 1;
pub const LM: u32 = 2;
pub const LM_LOGGER: u32 = 3;
pub const APM: u32 = 4;
pub const APM_SESSION: u32 = 5;
pub const APPLET_OE: u32 = 6;
pub const APPLICATION_PROXY: u32 = 7;
pub const COMMON_STATE_GETTER: u32 = 8;
pub const SELF_CONTROLLER: u32 = 9;
pub const WINDOW_CONTROLLER: u32 = 10;
pub const AUDIO_CONTROLLER: u32 = 11;
pub const DISPLAY_CONTROLLER: u32 = 12;
pub const PROCESS_WINDING: u32 = 13;
pub const LIBRARY_APPLET_CREATOR: u32 = 14;
pub const APPLICATION_FUNCTIONS: u32 = 15;
pub const DEBUG_FUNCTIONS: u32 = 16;
pub const AOC: u32 = 17;
pub const PCTL: u32 = 18;
pub const PCTL_SERVICE: u32 = 19;
pub const ACC: u32 = 20;
pub const FSP: u32 = 21;
pub const STORAGE: u32 = 22;
pub const NVDRV: u32 = 23;
pub const VI_ROOT: u32 = 30;
pub const DISPLAY: u32 = 33;
pub const BINDER: u32 = 34;
pub const MANAGER: u32 = 35;
pub const TIME: u32 = 40;
pub const SYSTEM_CLOCK: u32 = 44;
pub const STEADY_CLOCK: u32 = 45;
pub const TIME_ZONE: u32 = 46;
pub const NIFM: u32 = 47;
pub const NIFM_GENERAL: u32 = 49;
pub const NIFM_REQUEST: u32 = 50;
pub const BSD: u32 = 51;
pub const HID: u32 = 53;
pub const HID_RESOURCE: u32 = 54;
pub const HID_VIBRATION: u32 = 55;
pub const ECTX: u32 = 60;
pub const AUDOUT: u32 = 57;
pub const AUDOUT_IFACE: u32 = 59;

pub var seen: [48][2]u32 = @splat(@splat(0));
pub var seen_count: usize = 0;

fn note_seen(service: u32, command: u32) void {
    for (0..seen_count) |i| {
        if (seen[i][0] == service and seen[i][1] == command) {
            return;
        }
    }
    if (seen_count < seen.len) {
        seen[seen_count] = .{ service, command };
        seen_count = seen_count + 1;
    }
}
pub const MAX_SERVICES: usize = 128;

pub const MAX_UNKNOWN: usize = 32;
pub var unknown_names: [MAX_UNKNOWN][16]u8 = @splat(@splat(0));
pub var unknown_count: usize = 0;
pub var last_service: u32 = 0;
pub var last_command: u32 = 0;
pub var last_name: [16]u8 = @splat(0);
pub var terminate_result: u32 = 0;
pub var last_request: ipc.Request = .{};
pub const LogEntry = struct { service: u32 = 0, command: u32 = 0, result: u32 = 0, kind: u32 = 0 };
pub var log: [256]LogEntry = @splat(.{});
pub var log_count: usize = 0;

var names: [MAX_SERVICES][12]u8 = @splat(@splat(0));
var handlers: [MAX_SERVICES]?Handler = @splat(null);
pub var romfs: ?*const nca.Nca = null;
pub var romfs_section: usize = 0;
var romfs_base: u64 = 0;
var romfs_size: u64 = 0;
var message_event: u32 = 0;
var message_event_valid: bool = false;
var pending_message: u32 = 15;
var is_domain: [kernel.MAX_SESSIONS]bool = @splat(false);
var domain_objects: [kernel.MAX_SESSIONS][32]u32 = @splat(@splat(0));

const R_SERVICE_NOT_FOUND: u32 = 0x415;
const R_NO_MESSAGES: u32 = 0x680;
const R_OUT_OF_HANDLES: u32 = 0xD201;
const R_UNIMPLEMENTED: u32 = 0xF601;
const LANGUAGE_CODE: u64 = 0x53552D6E65;

fn register(id: u32, name: []const u8, handler: Handler) void {
    handlers[id] = handler;
    for (0..name.len) |i| {
        names[id][i] = name[i];
    }
}

fn session_new(service: u32) ?u32 {
    for (0..kernel.MAX_SESSIONS) |i| {
        if (!kernel.sessions[i].used) {
            kernel.sessions[i] = .{ .used = true, .service = service, .name = @splat(0), .object = 0 };
            is_domain[i] = false;
            domain_objects[i] = @splat(0);
            return kernel.handle_add(.session, @intCast(i));
        }
    }
    return null;
}

fn open_interface(ctx: *Ctx, service: u32) void {
    if (is_domain[ctx.session_index]) {
        for (2..32) |id| {
            if (domain_objects[ctx.session_index][id] == 0) {
                domain_objects[ctx.session_index][id] = service;
                ctx.response.add_object(@intCast(id));
                return;
            }
        }
        ctx.response.result = R_OUT_OF_HANDLES;
        return;
    }
    if (session_new(service)) |handle| {
        ctx.response.add_move(handle);
    } else {
        ctx.response.result = R_OUT_OF_HANDLES;
    }
}

fn unhandled(ctx: *Ctx) void {
    kernel.unimplemented_ipc = true;
    ctx.response.result = R_UNIMPLEMENTED;
}

fn make_event() ?u32 {
    const index = if (kernel.event_create()) |found| found else return null;
    return kernel.handle_add(.event, index);
}

var vsync_event: u32 = 0;
var vsync_valid: bool = false;
var vsync_last: u64 = 0;
pub var event_owner: [kernel.MAX_EVENTS][2]u32 = @splat(@splat(0));

fn push_event(ctx: *Ctx, signaled: bool) void {
    if (make_event()) |handle| {
        const entry = if (kernel.handle_get(handle)) |found| found else return;
        event_owner[entry.index] = .{ ctx.service, ctx.request.command };
        kernel.events[entry.index].signaled = signaled;
        ctx.response.add_copy(handle);
    } else {
        ctx.response.result = R_OUT_OF_HANDLES;
    }
}

fn name_matches(id: usize, name: [16]u8) bool {
    if (names[id][0] == 0) {
        return false;
    }
    for (0..12) |i| {
        const expected: u8 = names[id][i];
        const given: u8 = if (i < 16) name[i] else 0;
        if (expected != given) {
            return false;
        }
    }
    return name[12] == 0;
}

fn service_for_name(name: [16]u8) u32 {
    for (1..MAX_SERVICES) |id| {
        if (name_matches(id, name)) {
            return @intCast(id);
        }
    }
    return 0;
}

fn record_unknown(name: [16]u8) void {
    for (0..unknown_count) |i| {
        if (pfs.equal(&unknown_names[i], &name)) {
            return;
        }
    }
    if (unknown_count < MAX_UNKNOWN) {
        unknown_names[unknown_count] = name;
        unknown_count = unknown_count + 1;
    }
}

fn sm(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {},
        1 => {
            var name: [16]u8 = @splat(0);
            for (0..8) |i| {
                name[i] = ctx.request.raw[ctx.request.param(i)];
            }
            const service = service_for_name(name);
            if (service == 0) {
                record_unknown(name);
                ctx.response.result = R_SERVICE_NOT_FOUND;
                return;
            }
            open_interface(ctx, service);
        },
        else => unhandled(ctx),
    }
}

fn lm(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_interface(ctx, LM_LOGGER),
        else => unhandled(ctx),
    }
}

pub var lm_text: [16][512]u8 = @splat(@splat(0));
pub var lm_count: usize = 0;

fn lm_logger(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            const source = if (ctx.request.a_count != 0 and ctx.request.a[0].size != 0) ctx.request.a[0] else if (ctx.request.x_count != 0) ctx.request.x[0] else return;
            const length: usize = @intCast(@min(source.size, 512));
            lm_text[lm_count % 16] = @splat(0);
            _ = kernel.memory.read_bytes(source.address, lm_text[lm_count % 16][0..length]);
            lm_count = lm_count + 1;
        },
        1 => {},
        else => unhandled(ctx),
    }
}

fn apm(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_interface(ctx, APM_SESSION),
        1 => ctx.response.push32(0),
        else => unhandled(ctx),
    }
}

fn apm_session(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {},
        1 => ctx.response.push32(0),
        2 => ctx.response.push32(0),
        else => unhandled(ctx),
    }
}

fn applet_oe(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_interface(ctx, APPLICATION_PROXY),
        else => unhandled(ctx),
    }
}

fn application_proxy(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_interface(ctx, COMMON_STATE_GETTER),
        1 => open_interface(ctx, SELF_CONTROLLER),
        2 => open_interface(ctx, WINDOW_CONTROLLER),
        3 => open_interface(ctx, AUDIO_CONTROLLER),
        4 => open_interface(ctx, DISPLAY_CONTROLLER),
        10 => open_interface(ctx, PROCESS_WINDING),
        11 => open_interface(ctx, LIBRARY_APPLET_CREATOR),
        20 => open_interface(ctx, APPLICATION_FUNCTIONS),
        1000 => open_interface(ctx, DEBUG_FUNCTIONS),
        else => unhandled(ctx),
    }
}

fn common_state_getter(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            push_event(ctx, pending_message != 0);
            if (ctx.response.copy_count != 0) {
                if (kernel.handle_get(ctx.response.copy_handles[0])) |entry| {
                    message_event = entry.index;
                    message_event_valid = true;
                }
            }
        },
        1 => {
            if (pending_message != 0) {
                ctx.response.push32(pending_message);
                pending_message = 0;
            } else {
                ctx.response.result = R_NO_MESSAGES;
            }
            if (message_event_valid) {
                kernel.events[message_event].signaled = false;
            }
        },
        5 => ctx.response.push32(1),
        6 => ctx.response.push32(1),
        8 => ctx.response.push32(0),
        9 => ctx.response.push32(1),
        10, 11, 12 => {},
        13 => push_event(ctx, false),
        20, 51, 52, 66, 67, 100, 130, 900 => {},
        50 => ctx.response.push32(0),
        60 => {
            ctx.response.push32(vi.WIDTH);
            ctx.response.push32(vi.HEIGHT);
        },
        61 => push_event(ctx, false),
        62 => ctx.response.push32(0),
        63 => push_event(ctx, false),
        68 => ctx.response.push32(0),
        200 => ctx.response.push32(0),
        300 => ctx.response.push32(0),
        else => unhandled(ctx),
    }
}

fn self_controller(ctx: *Ctx) void {
    switch (ctx.request.command) {
        1, 2, 10, 11, 12, 13, 14, 15, 16, 19, 50, 51, 60, 61, 62, 65, 68, 72, 100, 130, 3, 4 => {},
        9 => push_event(ctx, false),
        40 => ctx.response.push64(1),
        41 => ctx.response.push32(0),
        63 => ctx.response.push32(0),
        67 => ctx.response.push32(0),
        69 => ctx.response.push32(0),
        90 => ctx.response.push64(0),
        91 => push_event(ctx, false),
        else => unhandled(ctx),
    }
}

fn window_controller(ctx: *Ctx) void {
    switch (ctx.request.command) {
        1 => ctx.response.push64(0x51),
        10, 11, 12, 20, 21 => {},
        else => unhandled(ctx),
    }
}

fn audio_controller(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 3, 4 => {},
        1, 2 => ctx.response.push32(0x3F800000),
        else => unhandled(ctx),
    }
}

fn display_controller(ctx: *Ctx) void {
    unhandled(ctx);
}

fn process_winding(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push32(0),
        else => unhandled(ctx),
    }
}

fn library_applet_creator(ctx: *Ctx) void {
    unhandled(ctx);
}

fn application_functions(ctx: *Ctx) void {
    switch (ctx.request.command) {
        1 => ctx.response.result = 0x480,
        20 => ctx.response.push64(0),
        21 => ctx.response.push64(LANGUAGE_CODE),
        22 => terminate_result = ctx.request.u32_at(ctx.request.param(0)),
        30, 31, 32, 33, 60, 66, 67, 90, 1001 => {},
        23 => {
            const text = "1.0.0";
            var buffer: [16]u8 = @splat(0);
            for (0..text.len) |i| {
                buffer[i] = text[i];
            }
            ctx.response.push_bytes(&buffer);
        },
        40 => ctx.response.push32(1),
        50 => {
            ctx.response.push64(0x1234567812345678);
            ctx.response.push64(0x8765432187654321);
        },
        65 => ctx.response.push32(0),
        130 => push_event(ctx, false),
        else => unhandled(ctx),
    }
}

fn debug_functions(ctx: *Ctx) void {
    unhandled(ctx);
}

fn aoc(ctx: *Ctx) void {
    switch (ctx.request.command) {
        2 => ctx.response.push32(0),
        3 => ctx.response.push32(0),
        4 => ctx.response.push64(0),
        5 => {},
        8 => push_event(ctx, false),
        else => unhandled(ctx),
    }
}

fn pctl(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 1 => open_interface(ctx, PCTL_SERVICE),
        else => unhandled(ctx),
    }
}

fn pctl_service(ctx: *Ctx) void {
    switch (ctx.request.command) {
        1, 1001, 1002 => {},
        else => unhandled(ctx),
    }
}

fn acc(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push32(1),
        100 => {},
        else => unhandled(ctx),
    }
}

pub fn set_romfs(program: *const nca.Nca, section: usize) void {
    const header = &program.sections[section].header;
    var count: u64 = 0;
    for (0..4) |i| {
        count = count | (@as(u64, header[8 + 12 + i]) << @intCast(i * 8));
    }
    if (count < 2) {
        return;
    }
    const level = 8 + 16 + (count - 2) * 24;
    var offset: u64 = 0;
    var size: u64 = 0;
    for (0..8) |i| {
        offset = offset | (@as(u64, header[@intCast(level + i)]) << @intCast(i * 8));
        size = size | (@as(u64, header[@intCast(level + 8 + i)]) << @intCast(i * 8));
    }
    romfs = program;
    romfs_section = section;
    romfs_base = offset;
    romfs_size = size;
}

fn fsp(ctx: *Ctx) void {
    switch (ctx.request.command) {
        1, 1006 => {},
        1005 => ctx.response.push32(0),
        200, 202 => {
            if (romfs == null) {
                ctx.response.result = 0x7D402;
                return;
            }
            open_interface(ctx, STORAGE);
        },
        else => unhandled(ctx),
    }
}

pub var storage_log: [16][4]u64 = @splat(@splat(0));
pub var storage_count: usize = 0;

fn storage(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            const offset = ctx.request.u64_at(ctx.request.param(0));
            const size = ctx.request.u64_at(ctx.request.param(8));
            const program = if (romfs) |found| found else return;
            if (true) {
                storage_log[storage_count % 16] = .{ offset, size, if (ctx.request.b_count != 0) ctx.request.b[0].size else ctx.request.c[0].size, ctx.request.b_count * 10 + ctx.request.c_count };
                storage_count = storage_count + 1;
            }
            if (ctx.request.b_count == 0 and ctx.request.c_count == 0) {
                ctx.response.result = 0x7D402;
                return;
            }
            const target = if (ctx.request.b_count != 0) ctx.request.b[0] else ctx.request.c[0];
            var chunk: [4096]u8 = undefined;
            if (offset + size > romfs_size or size > target.size) {
                ctx.response.result = 0x7D402;
                return;
            }
            const pieces = (size + chunk.len - 1) / chunk.len;
            for (0..pieces) |piece| {
                const done: u64 = piece * chunk.len;
                const length: usize = @intCast(@min(size - done, chunk.len));
                if (!program.read(romfs_section, romfs_base + offset + done, chunk[0..length])) {
                    ctx.response.result = 0x7D402;
                    return;
                }
                _ = kernel.memory.write_bytes(target.address + done, chunk[0..length]);
            }
        },
        4 => ctx.response.push64(romfs_size),
        else => unhandled(ctx),
    }
}

fn nvdrv_service(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => nvdrv.open(ctx.request, ctx.response),
        1, 11 => nvdrv.ioctl(ctx.request, ctx.response),
        2 => nvdrv.close(ctx.request, ctx.response),
        3, 8 => ctx.response.push32(0),
        4 => {
            const raw = ctx.request.u32_at(ctx.request.param(4));
            const slot: u32 = raw & 0xFFFF;
            if (slot >= 64) {
                ctx.response.push32(nvdrv.BAD_PARAMETER);
                return;
            }
            if (!nvdrv.slot_valid[slot]) {
                const index = if (kernel.event_create()) |found| found else {
                    ctx.response.push32(nvdrv.BAD_PARAMETER);
                    return;
                };
                nvdrv.slot_event[slot] = index;
                nvdrv.slot_valid[slot] = true;
            }
            ctx.response.add_copy(kernel.handle_add(.event, nvdrv.slot_event[slot]));
            ctx.response.push32(0);
        },
        13 => ctx.response.push32(0),
        else => unhandled(ctx),
    }
}

fn vi_root(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 1, 2 => open_interface(ctx, DISPLAY),
        else => unhandled(ctx),
    }
}

fn display_service(ctx: *Ctx) void {
    switch (ctx.request.command) {
        100 => open_interface(ctx, BINDER),
        101, 102, 103 => open_interface(ctx, MANAGER),
        1000 => {
            var info: [0x60]u8 = @splat(0);
            const name = "Default";
            for (0..name.len) |i| {
                info[i] = name[i];
            }
            info[0x41] = 0;
            info[0x48] = 1;
            info[0x50] = @truncate(vi.WIDTH);
            info[0x51] = @truncate(vi.WIDTH >> 8);
            info[0x58] = @truncate(vi.HEIGHT);
            info[0x59] = @truncate(vi.HEIGHT >> 8);
            if (ctx.request.b_count != 0) {
                _ = kernel.memory.write_bytes(ctx.request.b[0].address, &info);
            }
            ctx.response.push64(1);
        },
        1010 => ctx.response.push64(0),
        1020, 2021, 2031, 2101 => {},
        2102 => ctx.response.push32(0),
        1102 => {
            ctx.response.push64(vi.WIDTH);
            ctx.response.push64(vi.HEIGHT);
        },
        2020 => {
            var parcel: [0x60]u8 = @splat(0);
            const size = vi.native_window(&parcel);
            if (ctx.request.b_count != 0) {
                _ = kernel.memory.write_bytes(ctx.request.b[0].address, parcel[0..size]);
            }
            ctx.response.push64(size);
        },
        2030 => {
            var parcel: [0x60]u8 = @splat(0);
            const size = vi.native_window(&parcel);
            if (ctx.request.b_count != 0) {
                _ = kernel.memory.write_bytes(ctx.request.b[0].address, parcel[0..size]);
            }
            ctx.response.push64(1);
            ctx.response.push64(size);
        },
        5202 => {
            push_event(ctx, false);
            if (ctx.response.copy_count != 0) {
                if (kernel.handle_get(ctx.response.copy_handles[ctx.response.copy_count - 1])) |entry| {
                    vsync_event = entry.index;
                    vsync_valid = true;
                }
            }
        },
        else => unhandled(ctx),
    }
}

fn manager_service(ctx: *Ctx) void {
    switch (ctx.request.command) {
        2010 => ctx.response.push64(1),
        2011, 2012, 6000, 6001, 6002, 6003, 6004, 7000, 1102, 1200, 1203 => {},
        else => unhandled(ctx),
    }
}

fn binder(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 3 => vi.handle_transact(ctx.request, ctx.response),
        1 => {},
        2 => {
            push_event(ctx, false);
            if (ctx.response.copy_count != 0) {
                if (kernel.handle_get(ctx.response.copy_handles[ctx.response.copy_count - 1])) |entry| {
                    vi.buffer_event = entry.index;
                    vi.buffer_event_valid = true;
                }
            }
        },
        else => unhandled(ctx),
    }
}

const BASE_TIME: i64 = 1704067200;
var time_shared: u32 = 0xFFFFFFFF;

fn posix_now() i64 {
    return BASE_TIME + @as(i64, @intCast(kernel.now_ns() / 1000000000));
}

fn civil_from_days(days: i64) [3]i64 {
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const day = doy - @divFloor(153 * mp + 2, 5) + 1;
    const month = if (mp < 10) mp + 3 else mp - 9;
    const year = yoe + era * 400 + (if (month <= 2) @as(i64, 1) else @as(i64, 0));
    return .{ year, month, day };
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

fn push_bytes_zero(ctx: *Ctx, count: usize) void {
    const zeros: [64]u8 = @splat(0);
    ctx.response.push_bytes(zeros[0..count]);
}

fn time_service(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 1, 4, 5 => open_interface(ctx, SYSTEM_CLOCK),
        2 => open_interface(ctx, STEADY_CLOCK),
        3 => open_interface(ctx, TIME_ZONE),
        20 => {
            if (time_shared == 0xFFFFFFFF) {
                const handle = if (kernel.shared_create(0x1000)) |found| found else {
                    ctx.response.result = R_OUT_OF_HANDLES;
                    return;
                };
                const entry = if (kernel.handle_get(handle)) |found| found else return;
                time_shared = entry.index;
                ctx.response.add_copy(handle);
                return;
            }
            ctx.response.add_copy(kernel.handle_add(.shared_memory, time_shared));
        },
        50, 100, 101, 200 => ctx.response.push32(0),
        102 => ctx.response.push32(2000),
        201, 300 => ctx.response.push64(0),
        400, 401 => {
            const target = if (ctx.request.b_count != 0 and ctx.request.b[0].size != 0) ctx.request.b[0] else if (ctx.request.c_count != 0) ctx.request.c[0] else return;
            var snapshot: [0xD0]u8 = @splat(0);
            const now = posix_now();
            for (0..8) |i| {
                snapshot[0x20 + i] = @truncate(@as(u64, @bitCast(now)) >> @intCast(i * 8));
                snapshot[0x38 + i] = @truncate(@as(u64, @bitCast(now)) >> @intCast(i * 8));
            }
            _ = kernel.memory.write_bytes(target.address, snapshot[0..@intCast(@min(target.size, 0xD0))]);
        },
        500, 501 => ctx.response.push64(0),
        else => unhandled(ctx),
    }
}

fn system_clock(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push64(@bitCast(posix_now())),
        1 => push_bytes_zero(ctx, 32),
        2 => {},
        else => unhandled(ctx),
    }
}

fn steady_clock(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            ctx.response.push64(kernel.now_ns() / 1000000000);
            const uuid = [16]u8{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 };
            ctx.response.push_bytes(&uuid);
        },
        2, 3 => ctx.response.push64(0),
        else => unhandled(ctx),
    }
}

fn time_zone(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            var name: [0x24]u8 = @splat(0);
            name[0] = 'U';
            name[1] = 'T';
            name[2] = 'C';
            ctx.response.push_bytes(&name);
        },
        1, 4 => {},
        2 => {},
        3, 100, 101 => {
            const value: i64 = @bitCast(ctx.request.u64_at(ctx.request.param(0)));
            const days = @divFloor(value, 86400);
            const seconds = value - days * 86400;
            const civil = civil_from_days(days);
            var out: [32]u8 = @splat(0);
            out[0] = @truncate(@as(u64, @bitCast(civil[0])));
            out[1] = @truncate(@as(u64, @bitCast(civil[0])) >> 8);
            out[2] = @intCast(civil[1]);
            out[3] = @intCast(civil[2]);
            out[4] = @intCast(@divFloor(seconds, 3600));
            out[5] = @intCast(@divFloor(@mod(seconds, 3600), 60));
            out[6] = @intCast(@mod(seconds, 60));
            const week: u32 = @intCast(@mod(days + 4, 7));
            out[8] = @truncate(week);
            const yday: u32 = @intCast(days - days_from_civil(civil[0], 1, 1));
            out[12] = @truncate(yday);
            out[13] = @truncate(yday >> 8);
            out[16] = 'U';
            out[17] = 'T';
            out[18] = 'C';
            ctx.response.push_bytes(&out);
        },
        201, 202 => {
            const year: i64 = @as(i64, ctx.request.raw[ctx.request.param(0)]) | (@as(i64, ctx.request.raw[ctx.request.param(1)]) << 8);
            const month: i64 = ctx.request.raw[ctx.request.param(2)];
            const day: i64 = ctx.request.raw[ctx.request.param(3)];
            const seconds: i64 = @as(i64, ctx.request.raw[ctx.request.param(4)]) * 3600 + @as(i64, ctx.request.raw[ctx.request.param(5)]) * 60 + ctx.request.raw[ctx.request.param(6)];
            const value = days_from_civil(year, month, day) * 86400 + seconds;
            ctx.response.push32(1);
            const target = if (ctx.request.b_count != 0 and ctx.request.b[0].size != 0) ctx.request.b[0] else if (ctx.request.c_count != 0) ctx.request.c[0] else return;
            kernel.memory.write(target.address, 8, @bitCast(value));
        },
        else => unhandled(ctx),
    }
}

fn nifm(ctx: *Ctx) void {
    switch (ctx.request.command) {
        4, 5 => open_interface(ctx, NIFM_GENERAL),
        else => unhandled(ctx),
    }
}

fn nifm_general(ctx: *Ctx) void {
    switch (ctx.request.command) {
        4 => open_interface(ctx, NIFM_REQUEST),
        12, 21 => ctx.response.push32(0),
        else => unhandled(ctx),
    }
}

fn nifm_request(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push32(1),
        1, 3, 4, 11 => {},
        2 => {
            push_event(ctx, false);
            push_event(ctx, false);
        },
        else => unhandled(ctx),
    }
}

fn bsd(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push32(0),
        1 => {},
        2 => {
            ctx.response.push32(0xFFFFFFFF);
            ctx.response.push32(100);
        },
        else => unhandled(ctx),
    }
}

var hid_shared: u32 = 0xFFFFFFFF;

fn hid(ctx: *Ctx) void {
    note_seen(HID, ctx.request.command);
    switch (ctx.request.command) {
        0 => open_interface(ctx, HID_RESOURCE),
        203 => open_interface(ctx, HID_VIBRATION),
        101, 121, 303 => ctx.response.push32(0),
        106, 129 => push_event(ctx, false),
        108 => ctx.response.push64(0),
        else => {},
    }
}

fn hid_resource(ctx: *Ctx) void {
    note_seen(HID_RESOURCE, ctx.request.command);
    switch (ctx.request.command) {
        0 => {
            if (hid_shared == 0xFFFFFFFF) {
                const handle = if (kernel.shared_create(0x40000)) |found| found else {
                    ctx.response.result = R_OUT_OF_HANDLES;
                    return;
                };
                const entry = if (kernel.handle_get(handle)) |found| found else return;
                hid_shared = entry.index;
                ctx.response.add_copy(handle);
                return;
            }
            ctx.response.add_copy(kernel.handle_add(.shared_memory, hid_shared));
        },
        else => {},
    }
}

fn hid_vibration(ctx: *Ctx) void {
    note_seen(HID_VIBRATION, ctx.request.command);
}

fn out_target(ctx: *Ctx) ?ipc.Descriptor {
    if (ctx.request.b_count != 0 and ctx.request.b[0].size != 0) {
        return ctx.request.b[0];
    }
    if (ctx.request.c_count != 0 and ctx.request.c[0].size != 0) {
        return ctx.request.c[0];
    }
    return null;
}

fn audout(ctx: *Ctx) void {
    note_seen(AUDOUT, ctx.request.command);
    switch (ctx.request.command) {
        0, 2 => {
            if (out_target(ctx)) |target| {
                var name: [32]u8 = @splat(0);
                const text = "DeviceOut";
                for (0..text.len) |i| {
                    name[i] = text[i];
                }
                _ = kernel.memory.write_bytes(target.address, &name);
            }
            ctx.response.push32(1);
        },
        1, 3 => {
            ctx.response.push32(48000);
            ctx.response.push32(2);
            ctx.response.push32(2);
            ctx.response.push32(1);
            open_interface(ctx, AUDOUT_IFACE);
        },
        else => unhandled(ctx),
    }
}

var audio_tags: [64]u64 = @splat(0);
var audio_count: usize = 0;
var audio_event: u32 = 0;
var audio_event_valid: bool = false;
var audio_last_tick: u64 = 0;
var audio_ready: bool = false;
var audio_started: bool = false;

fn periodic() void {
    nvdrv.run_due_submits();
    nvdrv.signal_due_events();
    if (vsync_valid and kernel.ticks >= vsync_last + 320000) {
        vsync_last = kernel.ticks;
        kernel.events[vsync_event].signaled = true;
    }
    if (audio_event_valid and audio_count != 0 and kernel.ticks >= audio_last_tick + 96000) {
        audio_last_tick = kernel.ticks;
        audio_ready = true;
        kernel.events[audio_event].signaled = true;
    }
}

fn audout_iface(ctx: *Ctx) void {
    note_seen(AUDOUT_IFACE, ctx.request.command);
    switch (ctx.request.command) {
        0 => ctx.response.push32(if (audio_started) 0 else 1),
        1 => audio_started = true,
        2 => audio_started = false,
        9 => ctx.response.push32(@intCast(audio_count)),
        10 => ctx.response.push64(kernel.ticks / 400),
        11 => ctx.response.push32(0),
        12 => {},
        13 => ctx.response.push32(0x3F800000),
        3, 7 => {
            if (audio_count >= 32) {
                ctx.response.result = 0x1099;
            } else {
                audio_tags[audio_count] = ctx.request.u64_at(ctx.request.param(0));
                audio_count = audio_count + 1;
            }
        },
        4 => {
            push_event(ctx, true);
            if (ctx.response.copy_count != 0) {
                if (kernel.handle_get(ctx.response.copy_handles[ctx.response.copy_count - 1])) |entry| {
                    audio_event = entry.index;
                    audio_event_valid = true;
                }
            }
        },
        5, 8 => {
            var written: u32 = 0;
            if (audio_ready) {
                if (out_target(ctx)) |target| {
                    const room: usize = @intCast(target.size / 8);
                    const take: usize = if (audio_count < room) audio_count else room;
                    for (0..take) |i| {
                        kernel.memory.write(target.address + i * 8, 8, audio_tags[i]);
                    }
                    for (take..audio_count) |i| {
                        audio_tags[i - take] = audio_tags[i];
                    }
                    audio_count = audio_count - take;
                    written = @intCast(take);
                }
                if (audio_count == 0) {
                    audio_ready = false;
                }
            }
            if (audio_event_valid and audio_count == 0) {
                kernel.events[audio_event].signaled = false;
            }
            ctx.response.push32(written);
        },
        6 => ctx.response.push32(0),
        else => {},
    }
}

fn ectx(ctx: *Ctx) void {
    note_seen(ECTX, ctx.request.command);
}

fn control_command(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            is_domain[ctx.session_index] = true;
            domain_objects[ctx.session_index][1] = ctx.session.service;
            ctx.response.push32(1);
        },
        2, 4 => {
            if (session_new(ctx.session.service)) |handle| {
                const entry = if (kernel.handle_get(handle)) |found| found else return;
                is_domain[entry.index] = is_domain[ctx.session_index];
                domain_objects[entry.index] = domain_objects[ctx.session_index];
                ctx.response.add_move(handle);
            } else {
                ctx.response.result = R_OUT_OF_HANDLES;
            }
        },
        3 => ctx.response.push32(0x8000),
        else => ctx.response.result = R_UNIMPLEMENTED,
    }
}

pub fn dispatch(session_index: u32, tls: u64) bool {
    const session = &kernel.sessions[session_index];
    var request: ipc.Request = .{};
    if (!ipc.parse(tls, &request)) {
        return false;
    }
    var response: ipc.Response = .{};
    var service = session.service;
    last_name = session.name;
    if (request.command_type == ipc.COMMAND_CLOSE or request.command_type == ipc.COMMAND_TIPC_CLOSE) {
        session.used = false;
        is_domain[session_index] = false;
        domain_objects[session_index] = @splat(0);
        return true;
    }
    const control = request.command_type == ipc.COMMAND_CONTROL or request.command_type == ipc.COMMAND_CONTROL_CONTEXT;
    if (is_domain[session_index] and !control) {
        const domain_command = request.raw[0];
        const object_id = request.u32_at(4);
        request.domain_input_count = request.raw[1];
        if (domain_command == 2) {
            domain_objects[session_index][object_id & 31] = 0;
            response.domain = true;
            ipc.write_response(tls, &response);
            return true;
        }
        request.base = 16;
        service = domain_objects[session_index][object_id & 31];
        response.domain = true;
    }
    request.command = if (request.tipc) request.command_type - ipc.COMMAND_TIPC_FIRST else request.u32_at(request.base + 8);
    response.tipc = request.tipc;
    last_request = request;
    last_command = request.command;
    last_service = service;
    var ctx: Ctx = .{ .session = session, .session_index = session_index, .service = service, .request = &request, .response = &response };
    if (control) {
        control_command(&ctx);
    } else if (handlers[service]) |handler| {
        handler(&ctx);
    } else {
        unhandled(&ctx);
    }
    log[log_count % log.len] = .{ .service = service, .command = request.command, .result = response.result, .kind = request.command_type };
    log_count = log_count + 1;
    ipc.write_response(tls, &response);
    return true;
}

pub fn init() void {
    kernel.ipc_hook = &dispatch;
    kernel.periodic_hook = &periodic;
    kernel.idle_hook = &nvdrv.advance_to_due_event;
    nvdrv.submit_hook = &gpu.submit;
    register(SM, "sm:", &sm);
    register(LM, "lm", &lm);
    register(LM_LOGGER, "", &lm_logger);
    register(APM, "apm", &apm);
    register(APM_SESSION, "", &apm_session);
    register(APPLET_OE, "appletOE", &applet_oe);
    register(APPLICATION_PROXY, "", &application_proxy);
    register(COMMON_STATE_GETTER, "", &common_state_getter);
    register(SELF_CONTROLLER, "", &self_controller);
    register(WINDOW_CONTROLLER, "", &window_controller);
    register(AUDIO_CONTROLLER, "", &audio_controller);
    register(DISPLAY_CONTROLLER, "", &display_controller);
    register(PROCESS_WINDING, "", &process_winding);
    register(LIBRARY_APPLET_CREATOR, "", &library_applet_creator);
    register(APPLICATION_FUNCTIONS, "", &application_functions);
    register(DEBUG_FUNCTIONS, "", &debug_functions);
    register(AOC, "aoc:u", &aoc);
    register(PCTL, "pctl", &pctl);
    register(PCTL_SERVICE, "", &pctl_service);
    register(ACC, "acc:u0", &acc);
    register(FSP, "fsp-srv", &fsp);
    register(STORAGE, "", &storage);
    register(NVDRV, "nvdrv", &nvdrv_service);
    register(NVDRV + 1, "nvdrv:a", &nvdrv_service);
    register(NVDRV + 2, "nvdrv:s", &nvdrv_service);
    register(VI_ROOT, "vi:m", &vi_root);
    register(VI_ROOT + 1, "vi:s", &vi_root);
    register(VI_ROOT + 2, "vi:u", &vi_root);
    register(DISPLAY, "", &display_service);
    register(BINDER, "", &binder);
    register(MANAGER, "", &manager_service);
    register(TIME, "time:u", &time_service);
    register(TIME + 1, "time:a", &time_service);
    register(TIME + 2, "time:s", &time_service);
    register(SYSTEM_CLOCK, "", &system_clock);
    register(STEADY_CLOCK, "", &steady_clock);
    register(TIME_ZONE, "", &time_zone);
    register(NIFM, "nifm:u", &nifm);
    register(NIFM + 1, "nifm:a", &nifm);
    register(NIFM_GENERAL, "", &nifm_general);
    register(NIFM_REQUEST, "", &nifm_request);
    register(AUDOUT, "audout:u", &audout);
    register(AUDOUT_IFACE, "", &audout_iface);
    register(ECTX, "ectx:aw", &ectx);
    register(HID, "hid", &hid);
    register(HID_RESOURCE, "", &hid_resource);
    register(HID_VIBRATION, "", &hid_vibration);
    register(BSD, "bsd:u", &bsd);
    register(BSD + 1, "bsd:s", &bsd);
    message_event = 0;
}
