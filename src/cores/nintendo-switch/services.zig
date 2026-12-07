const std = @import("std");
const kernel = @import("kernel.zig");
const ipc = @import("ipc.zig");
const pfs = @import("pfs.zig");
const nca = @import("nca.zig");
const nvdrv = @import("nvdrv.zig");
const vi = @import("vi.zig");
const gpu = @import("gpu.zig");
const savefs = @import("savefs.zig");
const hid_module = @import("hid.zig");
const audio = @import("audio.zig");
const ro = @import("ro.zig");

pub const Ctx = struct {
    session: *kernel.Session,
    session_index: u32 = 0,
    service: u32 = 0,
    data: u32 = 0,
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
pub const AM_STORAGE: u32 = 61;
pub const ACC_PROFILE: u32 = 62;
pub const ACC_MANAGER: u32 = 63;
pub const AM_ACCESSOR: u32 = 64;
pub const SAVE_DIR: u32 = 65;
pub const SAVE_FILE: u32 = 66;
pub const SAVE_DIRECTORY: u32 = 86;
pub const CSRNG: u32 = 67;
pub const PCTL_A: u32 = 68;
pub const PCTL_S: u32 = 69;
pub const PCTL_R: u32 = 70;
pub const SSL: u32 = 71;
pub const SSL_CONTEXT: u32 = 72;
pub const FRIEND: u32 = 73;
pub const FRIEND_SERVICE: u32 = 74;
pub const SET: u32 = 75;
pub const AUDREN: u32 = 76;
pub const AUDREN_RENDERER: u32 = 77;
pub const AUDREN_DEVICE: u32 = 78;
pub const IRS: u32 = 79;
pub const IRS_SHARED: u32 = 80;
pub const LIB_ACCESSOR: u32 = 81;
pub const GSTORAGE: u32 = 82;
pub const GSTORAGE_ACC: u32 = 83;
pub const HWOPUS: u32 = 84;
pub const HWOPUS_DECODER: u32 = 85;
pub const NFP: u32 = 87;
pub const NFP_USER: u32 = 88;
pub const RO: u32 = 89;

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

fn table_of(session_index: u32) u32 {
    const current = kernel.sessions[session_index].table;
    if (current != kernel.NO_TABLE) {
        return current;
    }
    for (0..kernel.MAX_SESSIONS) |t| {
        var taken = false;
        for (0..kernel.MAX_SESSIONS) |i| {
            if (kernel.sessions[i].used and kernel.sessions[i].table == t) {
                taken = true;
            }
        }
        if (!taken) {
            is_domain[t] = false;
            domain_objects[t] = @splat(0);
            kernel.sessions[session_index].table = @intCast(t);
            return @intCast(t);
        }
    }
    return 0;
}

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

fn session_new(service: u32, data: u32) ?u32 {
    for (0..kernel.MAX_SESSIONS) |i| {
        if (!kernel.sessions[i].used) {
            kernel.sessions[i] = .{ .used = true, .service = service, .name = @splat(0), .object = data };
            return kernel.handle_add(.session, @intCast(i));
        }
    }
    return null;
}

fn open_interface(ctx: *Ctx, service: u32) void {
    open_object(ctx, service, 0);
}

fn open_object(ctx: *Ctx, service: u32, data: u32) void {
    const table = table_of(ctx.session_index);
    if (is_domain[table]) {
        for (2..32) |id| {
            if (domain_objects[table][id] == 0) {
                domain_objects[table][id] = service | (data << 8);
                ctx.response.add_object(@intCast(id));
                return;
            }
        }
        ctx.response.result = R_OUT_OF_HANDLES;
        return;
    }
    if (session_new(service, data)) |handle| {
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
var present_last: u64 = 0;
pub var event_owner: [kernel.MAX_EVENTS][2]u32 = @splat(@splat(0));

fn push_event(ctx: *Ctx, signaled: bool) void {
    if (make_event()) |handle| {
        const entry = if (kernel.handle_get(handle)) |found| found else return;
        event_owner[entry.index] = .{ ctx.service, ctx.request.command };
        if (signaled) {
            kernel.event_signal(entry.index);
        } else {
            kernel.event_clear(entry.index);
        }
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
                kernel.event_clear(message_event);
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
        9 => push_event(ctx, true),
        40 => ctx.response.push64(1),
        44 => {
            ctx.response.push64(1);
            ctx.response.push64(2);
        },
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

var gstorage_data: [16][1024]u8 = @splat(@splat(0));
var gstorage_size: [16]u32 = @splat(0);
var gstorage_next: u32 = 0;

fn gstorage_new(size: u32) u32 {
    const slot = gstorage_next % 16;
    gstorage_next = gstorage_next + 1;
    gstorage_data[slot] = @splat(0);
    gstorage_size[slot] = @min(size, 1024);
    return slot;
}

fn library_applet_creator(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_object(ctx, LIB_ACCESSOR, ctx.request.u32_at(ctx.request.param(0))),
        1 => {},
        2 => ctx.response.push32(0),
        10, 11, 12 => open_object(ctx, GSTORAGE, gstorage_new(@truncate(ctx.request.u64_at(ctx.request.param(0))))),
        else => {},
    }
}

fn lib_accessor(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 105, 106 => push_event(ctx, true),
        1 => ctx.response.push32(1),
        110 => ctx.response.push32(0),
        120 => {
            ctx.response.push32(ctx.data);
            ctx.response.push32(0);
        },
        101, 104 => {
            const slot = gstorage_new(12);
            if (ctx.data == 0x0C) {
                gstorage_data[slot][0] = 1;
            }
            open_object(ctx, GSTORAGE, slot);
        },
        else => {},
    }
}

fn gstorage(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_object(ctx, GSTORAGE_ACC, ctx.data),
        else => {},
    }
}

fn gstorage_accessor(ctx: *Ctx) void {
    const slot: usize = ctx.data % 16;
    switch (ctx.request.command) {
        0 => ctx.response.push64(gstorage_size[slot]),
        10 => {
            const offset: usize = @intCast(ctx.request.u64_at(ctx.request.param(0)));
            const source = if (ctx.request.a_count != 0 and ctx.request.a[0].size != 0) ctx.request.a[0] else ctx.request.x[0];
            var i: usize = 0;
            for (0..source.size) |_| {
                if (offset + i >= 1024 or i >= source.size) {
                    break;
                }
                gstorage_data[slot][offset + i] = @truncate(kernel.memory.read(source.address + i, 1));
                i = i + 1;
            }
        },
        11 => {
            const offset: usize = @intCast(ctx.request.u64_at(ctx.request.param(0)));
            if (out_target(ctx)) |target| {
                var i: usize = 0;
                for (0..target.size) |_| {
                    if (offset + i >= 1024 or i >= target.size) {
                        break;
                    }
                    kernel.memory.write(target.address + i, 1, gstorage_data[slot][offset + i]);
                    i = i + 1;
                }
            }
        },
        else => {},
    }
}

fn application_functions(ctx: *Ctx) void {
    switch (ctx.request.command) {
        1 => {
            if (ctx.request.u32_at(ctx.request.param(0)) == 2) {
                open_interface(ctx, AM_STORAGE);
            } else {
                ctx.response.result = 0x480;
            }
        },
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
        130, 140, 150, 160, 210 => push_event(ctx, false),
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
        5, 50 => {},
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
        1031, 1032, 1038, 1039, 1040, 1042 => ctx.response.push32(0),
        else => {},
    }
}

fn ssl(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_interface(ctx, SSL_CONTEXT),
        1, 3 => ctx.response.push32(0),
        else => {},
    }
}

fn ssl_context(ctx: *Ctx) void {
    switch (ctx.request.command) {
        4 => ctx.response.push32(0),
        else => {},
    }
}

fn friend(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 1, 2 => open_interface(ctx, FRIEND_SERVICE),
        else => {},
    }
}

fn friend_service(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 10101 => ctx.response.push32(0),
        else => {},
    }
}

var hid_last: u64 = 0;
var irs_shared: u32 = 0xFFFFFFFF;
var audren_params: [13]u32 = @splat(0);
var audren_event: u32 = 0;
var audren_event_valid: bool = false;
var audren_started: bool = false;
var audren_last: u64 = 0;
var audren_pool_state: [8192]u32 = @splat(0);

fn audren_load_params(ctx: *Ctx) void {
    for (0..13) |i| {
        audren_params[i] = ctx.request.u32_at(ctx.request.param(0) + i * 4);
    }
}

fn audren_zero(address: u64, size: u64) void {
    var done: u64 = 0;
    for (0..size / 8 + 2) |_| {
        if (done + 8 > size) {
            break;
        }
        kernel.memory.write(address + done, 8, 0);
        done = done + 8;
    }
    for (done..size) |i| {
        kernel.memory.write(address + i, 1, 0);
    }
}

fn audren_name(ctx: *Ctx) void {
    if (out_target(ctx)) |target| {
        const text = "AudioStereoJackOutput";
        audren_zero(target.address, @min(target.size, 0x100));
        for (0..text.len) |i| {
            if (i < target.size) {
                kernel.memory.write(target.address + i, 1, text[i]);
            }
        }
    }
}

fn audren_update(ctx: *Ctx) void {
    const input = if (ctx.request.a_count != 0 and ctx.request.a[0].size != 0) ctx.request.a[0] else ctx.request.x[0];
    if (ctx.request.b_count == 0) {
        return;
    }
    const output = ctx.request.b[0];
    audren_zero(output.address, output.size);
    const revision = @as(u32, @truncate(kernel.memory.read(input.address, 4)));
    const revision_number: u32 = if (revision >= 0x100) (revision >> 24) -% 0x30 else revision;
    const behaviour_in: u64 = kernel.memory.read(input.address + 4, 4);
    const pool_size: u64 = kernel.memory.read(input.address + 8, 4);
    const pool_count: u64 = pool_size / 0x20;
    const voices: u64 = audren_params[4];
    const effects: u64 = audren_params[6];
    const sinks: u64 = audren_params[5];
    const effect_stride: u64 = if (revision_number >= 9) 0x90 else 0x10;
    var offset: u64 = 0x40;
    const pools_out = pool_count * 0x10;
    const voices_out = voices * 0x10;
    const effects_out = effects * effect_stride;
    const sinks_out = sinks * 0x20;
    for (0..pool_count) |i| {
        const state = @as(u32, @truncate(kernel.memory.read(input.address + 0x40 + behaviour_in + i * 0x20 + 0x10, 4)));
        if (i < audren_pool_state.len) {
            if (state == 4) {
                audren_pool_state[i] = 5;
            } else if (state == 2) {
                audren_pool_state[i] = 3;
            }
            kernel.memory.write(output.address + offset + i * 0x10, 4, audren_pool_state[i]);
        }
    }
    kernel.memory.write(output.address + 0x08, 4, pools_out);
    offset = offset + pools_out;
    kernel.memory.write(output.address + 0x0C, 4, voices_out);
    offset = offset + voices_out;
    kernel.memory.write(output.address + 0x14, 4, effects_out);
    offset = offset + effects_out;
    kernel.memory.write(output.address + 0x1C, 4, sinks_out);
    offset = offset + sinks_out;
    kernel.memory.write(output.address + 0x20, 4, 0x10);
    offset = offset + 0x10;
    kernel.memory.write(output.address + 0x04, 4, 0xB0);
    offset = offset + 0xB0;
    if (revision_number >= 5) {
        kernel.memory.write(output.address + 0x28, 4, 0x10);
        offset = offset + 0x10;
    }
    kernel.memory.write(output.address, 4, revision);
    kernel.memory.write(output.address + 0x3C, 4, offset);
}

fn audren(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 3 => {
            audren_load_params(ctx);
            open_interface(ctx, AUDREN_RENDERER);
        },
        1 => {
            audren_load_params(ctx);
            const size: u64 = 0x40000 + @as(u64, audren_params[4]) * 0x2000 + @as(u64, audren_params[6]) * 0x4000 + @as(u64, audren_params[2]) * 0x1000 + @as(u64, audren_params[5]) * 0x800;
            ctx.response.push64((size + 0xFFF) / 0x1000 * 0x1000);
        },
        2, 4 => open_interface(ctx, AUDREN_DEVICE),
        else => {},
    }
}

fn audren_renderer(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push32(audren_params[0]),
        1 => ctx.response.push32(audren_params[1]),
        2 => ctx.response.push32(audren_params[2]),
        3 => ctx.response.push32(if (audren_started) 0 else 1),
        4, 10 => audren_update(ctx),
        5 => audren_started = true,
        6 => audren_started = false,
        7 => {
            push_event(ctx, false);
            if (ctx.response.copy_count != 0) {
                if (kernel.handle_get(ctx.response.copy_handles[ctx.response.copy_count - 1])) |entry| {
                    audren_event = entry.index;
                    audren_event_valid = true;
                }
            }
        },
        9 => ctx.response.push32(100),
        else => {},
    }
}

fn audren_device(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 6 => {
            audren_name(ctx);
            ctx.response.push32(1);
        },
        2, 8 => ctx.response.push32(0x3F800000),
        3, 10 => audren_name(ctx),
        4, 11, 12 => push_event(ctx, true),
        5 => ctx.response.push32(2),
        else => {},
    }
}

const NFC_STATE_NON_INITIALIZED: u32 = 0;
const NFC_STATE_INITIALIZED: u32 = 1;
const NFC_DEVICE_STATE_FINALIZED: u32 = 6;
var nfc_state: u32 = NFC_STATE_NON_INITIALIZED;

fn nfp(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_interface(ctx, NFP_USER),
        else => unhandled(ctx),
    }
}

fn nfp_user(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => nfc_state = NFC_STATE_INITIALIZED,
        1 => nfc_state = NFC_STATE_NON_INITIALIZED,
        2 => ctx.response.push32(0),
        19 => ctx.response.push32(nfc_state),
        20 => ctx.response.push32(NFC_DEVICE_STATE_FINALIZED),
        23 => push_event(ctx, false),
        else => unhandled(ctx),
    }
}

fn ro_service(ctx: *Ctx) void {
    const first = ctx.request.param(8);
    switch (ctx.request.command) {
        0 => {
            var address: u64 = 0;
            ctx.response.result = ro.map_manual_load_module_memory(&address, ctx.request.u64_at(first), ctx.request.u64_at(first + 8), ctx.request.u64_at(first + 16), ctx.request.u64_at(first + 24));
            if (ctx.response.result == 0) {
                ctx.response.push64(address);
            }
        },
        1 => ctx.response.result = ro.unmap_manual_load_module_memory(ctx.request.u64_at(first)),
        2, 10 => ctx.response.result = ro.register_module_info(ctx.request.u64_at(first), ctx.request.u64_at(first + 8)),
        3 => ctx.response.result = ro.unregister_module_info(ctx.request.u64_at(first)),
        4 => {},
        else => unhandled(ctx),
    }
}

fn irs(ctx: *Ctx) void {
    switch (ctx.request.command) {
        304 => {
            if (irs_shared == 0xFFFFFFFF) {
                const handle = if (kernel.shared_create(0x8000)) |found| found else {
                    ctx.response.result = R_OUT_OF_HANDLES;
                    return;
                };
                const entry = if (kernel.handle_get(handle)) |found| found else return;
                irs_shared = entry.index;
                ctx.response.add_copy(handle);
                return;
            }
            ctx.response.add_copy(kernel.handle_add(.shared_memory, irs_shared));
        },
        else => {},
    }
}

fn hwopus(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 2 => open_interface(ctx, HWOPUS_DECODER),
        1, 3 => ctx.response.push32(0x10000),
        else => {},
    }
}

fn hwopus_decoder(ctx: *Ctx) void {
    const source = if (ctx.request.a_count != 0 and ctx.request.a[0].size != 0) ctx.request.a[0] else ctx.request.x[0];
    const consumed: u32 = @truncate(source.size);
    switch (ctx.request.command) {
        0, 2 => {
            ctx.response.push32(consumed);
            ctx.response.push32(0);
        },
        4, 5 => {
            ctx.response.push32(consumed);
            ctx.response.push32(0);
            ctx.response.push64(0);
        },
        6, 7 => {
            ctx.response.push32(consumed);
            ctx.response.push32(0);
            ctx.response.push64(0);
            ctx.response.push32(0);
            ctx.response.push32(0);
        },
        else => {},
    }
}

const AVAILABLE_LANGUAGE_CODES = [20]u64{
    0x000000000000616A,
    0x00000053552D6E65,
    0x0000000000007266,
    0x0000000000006564,
    0x0000000000007469,
    0x0000000000007365,
    0x0000004E432D687A,
    0x0000000000006F6B,
    0x0000000000006C6E,
    0x0000000000007470,
    0x0000000000007572,
    0x00000057542D687A,
    0x00000042472D6E65,
    0x00000041432D7266,
    0x00003931342D7365,
    0x00736E61482D687A,
    0x00746E61482D687A,
    0x00000052422D7470,
    0x000000000000706C,
    0x0000000000006874,
};
const SET_LANGUAGE_INDEX: usize = 1;
const SET_REGION_INDEX: u32 = 1;
const SET_PRE_4_0_0_MAX_ENTRIES: u64 = 0xF;
const SET_POST_4_0_0_MAX_ENTRIES: u64 = 0x40;
const SET_RESULT_INVALID_LANGUAGE: u32 = 0x4E269;

fn set_available_language_codes(ctx: *Ctx, limit: u64) void {
    var count: u64 = 0;
    if (out_target(ctx)) |target| {
        count = @min(AVAILABLE_LANGUAGE_CODES.len, @min(limit, target.size / 8));
        for (0..count) |i| {
            kernel.memory.write(target.address + i * 8, 8, AVAILABLE_LANGUAGE_CODES[i]);
        }
    }
    ctx.response.push32(@intCast(count));
}

fn set_service(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push64(AVAILABLE_LANGUAGE_CODES[SET_LANGUAGE_INDEX]),
        1 => set_available_language_codes(ctx, SET_PRE_4_0_0_MAX_ENTRIES),
        2 => {
            const language = ctx.request.u32_at(ctx.request.param(0));
            if (language >= AVAILABLE_LANGUAGE_CODES.len) {
                ctx.response.result = SET_RESULT_INVALID_LANGUAGE;
            } else {
                ctx.response.push64(AVAILABLE_LANGUAGE_CODES[language]);
            }
        },
        3 => ctx.response.push32(SET_PRE_4_0_0_MAX_ENTRIES),
        4 => ctx.response.push32(SET_REGION_INDEX),
        5 => set_available_language_codes(ctx, SET_POST_4_0_0_MAX_ENTRIES),
        6 => ctx.response.push32(SET_POST_4_0_0_MAX_ENTRIES),
        8 => ctx.response.push32(0),
        else => {},
    }
}

fn acc(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push32(1),
        1 => ctx.response.push32(1),
        2, 3, 60, 131, 141 => {
            if (out_target(ctx)) |target| {
                for (0..target.size / 8) |i| {
                    kernel.memory.write(target.address + i * 8, 8, 0);
                }
                kernel.memory.write(target.address, 8, 1);
            }
        },
        4, 51, 52 => {
            ctx.response.push64(1);
            ctx.response.push64(0);
        },
        5 => open_interface(ctx, ACC_PROFILE),
        101 => open_interface(ctx, ACC_MANAGER),
        100, 140, 160 => {},
        130, 136 => {
            for (0..ctx.request.b_count) |i| {
                for (0..ctx.request.b[i].size / 8) |k| {
                    kernel.memory.write(ctx.request.b[i].address + k * 8, 8, 0);
                }
            }
            for (0..ctx.request.c_count) |i| {
                for (0..ctx.request.c[i].size / 8) |k| {
                    kernel.memory.write(ctx.request.c[i].address + k * 8, 8, 0);
                }
            }
            ctx.response.push64(1);
        },
        150 => ctx.response.push32(0),
        else => unhandled(ctx),
    }
}

var random_state: u64 = 0x9E3779B97F4A7C15;

fn csrng(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            if (out_target(ctx)) |target| {
                for (0..target.size) |i| {
                    random_state = random_state *% 6364136223846793005 +% 1442695040888963407;
                    kernel.memory.write(target.address + i, 1, random_state >> 56);
                }
            }
        },
        else => unhandled(ctx),
    }
}

fn am_storage(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => open_interface(ctx, AM_ACCESSOR),
        else => unhandled(ctx),
    }
}

fn am_accessor(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push64(0x88),
        11 => {
            if (out_target(ctx)) |target| {
                var data: [0x88]u8 = @splat(0);
                data[0] = 0xCA;
                data[1] = 0x97;
                data[2] = 0x94;
                data[3] = 0xC7;
                data[4] = 1;
                data[8] = 1;
                _ = kernel.memory.write_bytes(target.address, data[0..@min(0x88, target.size)]);
            }
        },
        else => unhandled(ctx),
    }
}

fn acc_manager(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {},
        1 => ctx.response.push64(1),
        else => unhandled(ctx),
    }
}

fn acc_profile(ctx: *Ctx) void {
    switch (ctx.request.command) {
        1 => {
            var base: [56]u8 = @splat(0);
            base[0] = 1;
            const name = "Player";
            for (0..name.len) |i| {
                base[24 + i] = name[i];
            }
            ctx.response.push_bytes(&base);
        },
        else => unhandled(ctx),
    }
}

fn path_arg(ctx: *Ctx, which: usize, buffer: *[0x301]u8) []const u8 {
    const source = if (ctx.request.x_count > which) ctx.request.x[which] else if (ctx.request.a_count > which) ctx.request.a[which] else return buffer[0..0];
    const length: usize = @intCast(@min(source.size, 0x300));
    buffer.* = @splat(0);
    _ = kernel.memory.read_bytes(source.address, buffer[0..length]);
    var end: usize = 0;
    for (0..length) |i| {
        if (buffer[i] == 0) {
            break;
        }
        end = i + 1;
    }
    return buffer[0..end];
}

fn save_dir(ctx: *Ctx) void {
    var first: [0x301]u8 = undefined;
    var second: [0x301]u8 = undefined;
    const path = path_arg(ctx, 0, &first);
    switch (ctx.request.command) {
        0 => ctx.response.result = savefs.create(path, false, @intCast(ctx.request.u64_at(ctx.request.param(8)))),
        1 => ctx.response.result = savefs.remove(path, false),
        2 => ctx.response.result = savefs.create(path, true, 0),
        3, 4 => ctx.response.result = savefs.remove(path, false),
        13 => ctx.response.result = savefs.remove(path, true),
        5, 6 => ctx.response.result = savefs.rename(path, path_arg(ctx, 1, &second)),
        7 => {
            if (savefs.find(path)) |index| {
                ctx.response.push32(if (savefs.is_dir(index)) 0 else 1);
            } else {
                ctx.response.result = 0x202;
            }
        },
        8 => {
            if (savefs.find(path)) |index| {
                open_object(ctx, SAVE_FILE, @intCast(index));
            } else {
                ctx.response.result = 0x202;
            }
        },
        9 => open_object(ctx, SAVE_DIRECTORY, 0),
        10, 11, 12 => {
            if (ctx.request.command != 10) {
                ctx.response.push64(1 << 30);
            }
        },
        else => unhandled(ctx),
    }
}

fn save_directory(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0, 1 => ctx.response.push64(0),
        else => unhandled(ctx),
    }
}

fn save_file(ctx: *Ctx) void {
    const index: usize = ctx.data;
    switch (ctx.request.command) {
        0 => {
            const offset: usize = @intCast(ctx.request.u64_at(ctx.request.param(8)));
            const length: usize = @intCast(ctx.request.u64_at(ctx.request.param(16)));
            var done: usize = 0;
            if (out_target(ctx)) |target| {
                var chunk: [4096]u8 = undefined;
                const wanted = @min(length, target.size);
                for (0..(wanted + chunk.len - 1) / chunk.len) |piece| {
                    const part = @min(wanted - piece * chunk.len, chunk.len);
                    const got = savefs.read(index, offset + piece * chunk.len, chunk[0..part]);
                    _ = kernel.memory.write_bytes(target.address + piece * chunk.len, chunk[0..got]);
                    done = done + got;
                    if (got < part) {
                        break;
                    }
                }
            }
            ctx.response.push64(done);
        },
        1 => {
            const offset: usize = @intCast(ctx.request.u64_at(ctx.request.param(8)));
            const length: usize = @intCast(ctx.request.u64_at(ctx.request.param(16)));
            if (ctx.request.a_count != 0) {
                const source = ctx.request.a[0];
                var chunk: [4096]u8 = undefined;
                const wanted = @min(length, source.size);
                for (0..(wanted + chunk.len - 1) / chunk.len) |piece| {
                    const part = @min(wanted - piece * chunk.len, chunk.len);
                    _ = kernel.memory.read_bytes(source.address + piece * chunk.len, chunk[0..part]);
                    if (!savefs.write(index, offset + piece * chunk.len, chunk[0..part])) {
                        ctx.response.result = 0x1d02;
                        return;
                    }
                }
            }
        },
        2 => {},
        3 => {
            if (!savefs.resize(index, @intCast(ctx.request.u64_at(ctx.request.param(0))))) {
                ctx.response.result = 0x1d02;
            }
        },
        4 => ctx.response.push64(savefs.size(index)),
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

const FSP_RESULT_TARGET_NOT_FOUND: u32 = 0x7D402;
const FSP_ACCESS_LOG_VERSION_LATEST: u32 = 2;
var fsp_access_log_mode: u32 = 0;

fn fsp(ctx: *Ctx) void {
    switch (ctx.request.command) {
        1, 210, 1003, 1006, 1016 => {},
        27, 631 => ctx.response.push32(1),
        51, 53 => open_interface(ctx, SAVE_DIR),
        203 => ctx.response.result = FSP_RESULT_TARGET_NOT_FOUND,
        1004 => fsp_access_log_mode = ctx.request.u32_at(ctx.request.param(0)),
        1005 => ctx.response.push32(fsp_access_log_mode),
        1011 => {
            ctx.response.push32(FSP_ACCESS_LOG_VERSION_LATEST);
            ctx.response.push32(0);
        },
        200, 202, 205 => {
            if (romfs == null) {
                ctx.response.result = FSP_RESULT_TARGET_NOT_FOUND;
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
        1, 11, 12 => nvdrv.ioctl(ctx.request, ctx.response),
        2 => nvdrv.close(ctx.request, ctx.response),
        3, 8 => ctx.response.push32(0),
        5, 6, 7, 9, 10 => {},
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
        3200 => {
            ctx.response.push32(1920);
            ctx.response.push32(1080);
            ctx.response.push32(0x42700000);
            ctx.response.push32(0);
        },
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

var nifm_state: u32 = 1;

fn nifm_request(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push32(nifm_state),
        1 => {
            if (nifm_state == 2) {
                nifm_state = 3;
                ctx.response.result = 0xDE6E;
            }
        },
        3 => nifm_state = 1,
        4 => {
            if (nifm_state == 1) {
                nifm_state = 2;
            }
        },
        11 => {},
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
        8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22 => {
            ctx.response.push32(0xFFFFFFFF);
            ctx.response.push32(9);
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
        100 => hid_module.style_set = ctx.request.u32_at(ctx.request.param(0)),
        101 => ctx.response.push32(hid_module.style_set),
        303 => ctx.response.push32(0),
        121 => ctx.response.push64(0),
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
                hid_module.start(kernel.shared[entry.index].base);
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
pub var audio_end: [64]u64 = @splat(0);
var audio_empty_tick: u64 = 0;
pub var audio_count: usize = 0;
var audio_event: u32 = 0;
pub var audio_event_valid: bool = false;
var audio_started: bool = false;

fn idle() bool {
    if (nvdrv.advance_to_due_event()) {
        return true;
    }
    var due: u64 = ~@as(u64, 0);
    if (vsync_valid) {
        due = @min(due, vsync_last + 320000);
    }
    if (vi.has_queued()) {
        due = @min(due, present_last + 320000);
    }
    if (audren_event_valid and audren_started) {
        due = @min(due, audren_last + 96000);
    }
    if (audio_event_valid) {
        due = @min(due, if (audio_count != 0) audio_end[0] else audio_empty_tick + 96000);
    }
    if (due == ~@as(u64, 0) or due <= kernel.ticks) {
        return false;
    }
    kernel.idle_consumed = due - kernel.ticks;
    kernel.ticks = due;
    return true;
}

fn periodic() void {
    nvdrv.run_due_submits();
    nvdrv.signal_due_events();
    if (kernel.ticks >= hid_last + 320000) {
        hid_last = kernel.ticks;
        hid_module.update();
    }
    if (kernel.ticks >= present_last + 320000) {
        present_last = kernel.ticks;
        vi.on_vsync();
    }
    if (vsync_valid and kernel.ticks >= vsync_last + 320000) {
        vsync_last = kernel.ticks;
        kernel.event_signal(vsync_event);
    }
    if (audren_event_valid and audren_started and kernel.ticks >= audren_last + 96000) {
        audren_last = kernel.ticks;
        kernel.event_signal(audren_event);
    }
    if (audio_event_valid and ((audio_count != 0 and kernel.ticks >= audio_end[0]) or (audio_count == 0 and kernel.ticks >= audio_empty_tick + 96000))) {
        audio_empty_tick = kernel.ticks;
        kernel.event_signal(audio_event);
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
                const source = if (ctx.request.a_count != 0 and ctx.request.a[0].size != 0) ctx.request.a[0] else ctx.request.x[0];
                const samples = kernel.memory.read(source.address + 8, 8);
                const size = kernel.memory.read(source.address + 24, 8);
                audio_end[audio_count] = audio.queue_pcm16(samples, size);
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
            if (out_target(ctx)) |target| {
                const room: usize = @intCast(target.size / 8);
                for (0..room) |i| {
                    kernel.memory.write(target.address + i * 8, 8, 0);
                }
                var take: usize = 0;
                for (0..audio_count) |i| {
                    if (take == i and take < room and audio_end[i] <= kernel.ticks) {
                        kernel.memory.write(target.address + i * 8, 8, audio_tags[i]);
                        take = take + 1;
                    }
                }
                for (take..audio_count) |i| {
                    audio_tags[i - take] = audio_tags[i];
                    audio_end[i - take] = audio_end[i];
                }
                audio_count = audio_count - take;
                written = @intCast(take);
            }
            if (audio_event_valid and (audio_count == 0 or audio_end[0] > kernel.ticks)) {
                kernel.event_clear(audio_event);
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
            const table = table_of(ctx.session_index);
            is_domain[table] = true;
            domain_objects[table][1] = ctx.session.service | (ctx.session.object << 8);
            ctx.response.push32(1);
        },
        2, 4 => {
            if (session_new(ctx.session.service, ctx.session.object)) |handle| {
                const entry = if (kernel.handle_get(handle)) |found| found else return;
                kernel.sessions[entry.index].table = table_of(ctx.session_index);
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
    var data = session.object;
    last_name = session.name;
    if (request.command_type == ipc.COMMAND_CLOSE or request.command_type == ipc.COMMAND_TIPC_CLOSE) {
        session.used = false;
        return true;
    }
    const control = request.command_type == ipc.COMMAND_CONTROL or request.command_type == ipc.COMMAND_CONTROL_CONTEXT;
    const table = table_of(session_index);
    if (is_domain[table] and !control) {
        const domain_command = request.raw[0];
        const object_id = request.u32_at(4);
        request.domain_input_count = request.raw[1];
        if (domain_command == 2) {
            domain_objects[table][object_id & 31] = 0;
            response.domain = true;
            ipc.write_response(tls, &response);
            return true;
        }
        request.base = 16;
        const packed_object = domain_objects[table][object_id & 31];
        service = packed_object & 0xFF;
        data = packed_object >> 8;
        response.domain = true;
    }
    request.command = if (request.tipc) request.command_type - ipc.COMMAND_TIPC_FIRST else request.u32_at(request.base + 8);
    response.tipc = request.tipc;
    last_request = request;
    last_command = request.command;
    last_service = service;
    var ctx: Ctx = .{ .session = session, .session_index = session_index, .service = service, .data = data, .request = &request, .response = &response };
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
    kernel.idle_hook = &idle;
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
    register(PCTL_A, "pctl:a", &pctl);
    register(PCTL_S, "pctl:s", &pctl);
    register(PCTL_R, "pctl:r", &pctl);
    register(SSL, "ssl", &ssl);
    register(SSL_CONTEXT, "", &ssl_context);
    register(FRIEND, "friend:u", &friend);
    register(FRIEND + 0, "friend:u", &friend);
    register(FRIEND_SERVICE, "", &friend_service);
    register(SET, "set", &set_service);
    register(IRS, "irs", &irs);
    register(NFP, "nfp:user", &nfp);
    register(RO, "ldr:ro", &ro_service);
    register(RO + 1, "ro:1", &ro_service);
    register(NFP_USER, "", &nfp_user);
    register(HWOPUS, "hwopus", &hwopus);
    register(HWOPUS_DECODER, "", &hwopus_decoder);
    register(IRS_SHARED, "irs:sys", &irs);
    register(LIB_ACCESSOR, "", &lib_accessor);
    register(GSTORAGE, "", &gstorage);
    register(GSTORAGE_ACC, "", &gstorage_accessor);
    register(AUDREN, "audren:u", &audren);
    register(AUDREN_RENDERER, "", &audren_renderer);
    register(AUDREN_DEVICE, "", &audren_device);
    register(PCTL_SERVICE, "", &pctl_service);
    register(ACC, "acc:u0", &acc);
    register(CSRNG, "csrng", &csrng);
    register(AM_STORAGE, "", &am_storage);
    register(SAVE_DIR, "", &save_dir);
    register(SAVE_FILE, "", &save_file);
    register(SAVE_DIRECTORY, "", &save_directory);
    register(AM_ACCESSOR, "", &am_accessor);
    register(ACC_MANAGER, "", &acc_manager);
    register(ACC_PROFILE, "", &acc_profile);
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
