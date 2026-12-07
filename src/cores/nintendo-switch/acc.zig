const kernel = @import("kernel.zig");
const services = @import("services.zig");
const util = @import("service_util.zig");
const jpeg = @import("acc_jpeg.zig");
const Event = @import("service_event.zig").Event;

const Ctx = services.Ctx;

pub const MAX_USERS: usize = 8;
pub const THUMBNAIL_SIZE: u64 = 0x24000;
pub const DEFAULT_USER_UUID_LOW: u64 = 1;
pub const DEFAULT_USER_UUID_HIGH: u64 = 0;

const MODULE: u32 = 124;
pub const RESULT_CANCELLED_BY_USER: u32 = MODULE | (1 << 9);
pub const RESULT_INVALID_USER_ID: u32 = MODULE | (20 << 9);
pub const RESULT_INVALID_APPLICATION: u32 = MODULE | (22 << 9);
pub const RESULT_INVALID_ARRAY_LENGTH: u32 = MODULE | (32 << 9);
pub const RESULT_APPLICATION_INFO_ALREADY_INITIALIZED: u32 = MODULE | (41 << 9);
pub const RESULT_ACCOUNT_UPDATE_FAILED: u32 = MODULE | (100 << 9);
pub const RESULT_UNKNOWN: u32 = 0xFFFFFFFF;
const ERROR_TOO_MANY_USERS: u32 = MODULE | (@as(u32, 0xFFFFFFFF) << 9);
const ERROR_ARGUMENT_IS_NULL: u32 = MODULE | (20 << 9);
const ERROR_USER_ALREADY_EXISTS: u32 = MODULE | (@as(u32, 0xFFFFFFFE) << 9);

pub const Uuid = struct {
    low: u64 = 0,
    high: u64 = 0,

    pub fn is_invalid(self: Uuid) bool {
        return self.low == 0 and self.high == 0;
    }

    pub fn is_valid(self: Uuid) bool {
        return !self.is_invalid();
    }

    pub fn equal(self: Uuid, other: Uuid) bool {
        return self.low == other.low and self.high == other.high;
    }

    pub fn hash(self: Uuid) u64 {
        const rotated: u64 = (self.high << 1) | (self.high >> 63);
        return self.low ^ rotated;
    }
};

pub const Profile = struct {
    uuid: Uuid = .{},
    username: [32]u8 = @splat(0),
    creation_time: u64 = 0,
    data: [0x80]u8 = @splat(0),
    is_open: bool = false,
};

pub var profiles: [MAX_USERS]Profile = @splat(.{});
pub var stored_opened_profiles: [MAX_USERS]Profile = @splat(.{});
pub var user_count: usize = 0;
pub var last_opened_user: Uuid = .{};
pub var initialized: bool = false;
pub var random_state: u64 = 0x2545F4914F6CDD1D;

const MAX_OBJECTS: usize = 32;
var objects: [MAX_OBJECTS]Uuid = @splat(.{});
var objects_used: [MAX_OBJECTS]bool = @splat(false);

const MAX_ASYNC: usize = 8;
var async_events: [MAX_ASYNC]Event = @splat(.{});
var async_used: [MAX_ASYNC]bool = @splat(false);

fn stable_partition_valid() void {
    var write: usize = 0;
    var copy: [MAX_USERS]Profile = profiles;
    for (0..MAX_USERS) |i| {
        if (copy[i].uuid.is_valid()) {
            profiles[write] = copy[i];
            write = write + 1;
        }
    }
    for (write..MAX_USERS) |i| {
        profiles[i] = copy[i];
    }
    copy = @splat(.{});
}

fn add_to_profiles(profile: Profile) bool {
    if (user_count >= MAX_USERS) {
        return false;
    }
    profiles[user_count] = profile;
    user_count = user_count + 1;
    return true;
}

pub fn create_new_user(uuid: Uuid, username: [32]u8) u32 {
    if (user_count == MAX_USERS) {
        return ERROR_TOO_MANY_USERS;
    }
    if (uuid.is_invalid()) {
        return ERROR_ARGUMENT_IS_NULL;
    }
    if (username[0] == 0) {
        return ERROR_ARGUMENT_IS_NULL;
    }
    for (0..MAX_USERS) |i| {
        if (profiles[i].uuid.equal(uuid)) {
            return ERROR_USER_ALREADY_EXISTS;
        }
    }
    if (!add_to_profiles(.{ .uuid = uuid, .username = username })) {
        return ERROR_TOO_MANY_USERS;
    }
    return 0;
}

pub fn user_index(uuid: Uuid) ?usize {
    if (uuid.is_invalid()) {
        return null;
    }
    for (0..MAX_USERS) |i| {
        if (profiles[i].uuid.equal(uuid)) {
            return i;
        }
    }
    return null;
}

fn open_user(uuid: Uuid) void {
    if (user_index(uuid)) |index| {
        profiles[index].is_open = true;
        last_opened_user = uuid;
    }
}

fn remove_user(uuid: Uuid) bool {
    const index = if (user_index(uuid)) |found| found else return false;
    if (index >= MAX_USERS or index >= user_count) {
        return false;
    }
    profiles[index] = .{};
    stable_partition_valid();
    return true;
}

fn set_user_position(position: u64, uuid: Uuid) void {
    const old_index = if (user_index(uuid)) |found| found else return;
    if (position >= user_count or position == old_index) {
        return;
    }
    const moving = profiles[old_index];
    const target: usize = @intCast(position);
    if (target < old_index) {
        var i: usize = old_index;
        for (0..old_index - target) |_| {
            profiles[i] = profiles[i - 1];
            i = i - 1;
        }
    } else {
        for (old_index..target) |i| {
            profiles[i] = profiles[i + 1];
        }
    }
    profiles[target] = moving;
}

fn ensure_initialized() void {
    if (initialized) {
        return;
    }
    initialized = true;
    var name: [32]u8 = @splat(0);
    const text = "Eden";
    for (0..text.len) |i| {
        name[i] = text[i];
    }
    _ = create_new_user(.{ .low = DEFAULT_USER_UUID_LOW, .high = DEFAULT_USER_UUID_HIGH }, name);
    open_user(profiles[0].uuid);
}

pub fn first_user() Uuid {
    ensure_initialized();
    return profiles[0].uuid;
}

fn make_random_uuid() Uuid {
    random_state = random_state *% 6364136223846793005 +% 1442695040888963407;
    const low = random_state;
    random_state = random_state *% 6364136223846793005 +% 1442695040888963407;
    const high = random_state;
    return .{ .low = low | 1, .high = high };
}

fn uuid_at(ctx: *Ctx, offset: usize) Uuid {
    return .{ .low = util.in_u64(ctx, offset), .high = util.in_u64(ctx, offset + 8) };
}

fn push_uuid(ctx: *Ctx, uuid: Uuid) void {
    ctx.response.push64(uuid.low);
    ctx.response.push64(uuid.high);
}

fn write_out(ctx: *Ctx, bytes: []const u8) void {
    if (util.out_buffer(ctx)) |target| {
        const length: usize = @intCast(@min(target.size, bytes.len));
        _ = kernel.memory.write_bytes(target.address, bytes[0..length]);
    }
}

fn write_uuid_array(ctx: *Ctx, uuids: [MAX_USERS]Uuid) void {
    var bytes: [MAX_USERS * 16]u8 = @splat(0);
    for (0..MAX_USERS) |i| {
        for (0..8) |k| {
            bytes[i * 16 + k] = @truncate(uuids[i].low >> @as(u6, @intCast(k * 8)));
            bytes[i * 16 + 8 + k] = @truncate(uuids[i].high >> @as(u6, @intCast(k * 8)));
        }
    }
    write_out(ctx, &bytes);
}

fn all_users() [MAX_USERS]Uuid {
    var output: [MAX_USERS]Uuid = @splat(.{});
    for (0..MAX_USERS) |i| {
        output[i] = profiles[i].uuid;
    }
    return output;
}

fn open_users_from(source: *const [MAX_USERS]Profile) [MAX_USERS]Uuid {
    var output: [MAX_USERS]Uuid = @splat(.{});
    var write: usize = 0;
    for (0..MAX_USERS) |i| {
        if (source[i].is_open and source[i].uuid.is_valid()) {
            output[write] = source[i].uuid;
            write = write + 1;
        }
    }
    return output;
}

fn store_opened_users() void {
    stored_opened_profiles = @splat(.{});
    var write: usize = 0;
    for (0..MAX_USERS) |i| {
        if (profiles[i].is_open) {
            stored_opened_profiles[write] = profiles[i];
            write = write + 1;
        }
    }
}

fn object_new(uuid: Uuid) ?u32 {
    for (0..MAX_OBJECTS) |i| {
        if (!objects_used[i]) {
            objects_used[i] = true;
            objects[i] = uuid;
            return @intCast(i);
        }
    }
    return null;
}

fn open_uuid_object(ctx: *Ctx, service: u32, uuid: Uuid) void {
    const slot = if (object_new(uuid)) |found| found else {
        ctx.response.result = services.R_OUT_OF_HANDLES;
        return;
    };
    services.open_object(ctx, service, slot);
    if (ctx.response.result != 0) {
        objects_used[slot] = false;
    }
}

fn async_new(ctx: *Ctx) void {
    for (0..MAX_ASYNC) |i| {
        if (!async_used[i]) {
            async_used[i] = true;
            async_events[i] = .{};
            async_events[i].signal();
            services.open_object(ctx, services.ACC_ASYNC, @intCast(i));
            if (ctx.response.result != 0) {
                async_events[i].destroy();
                async_used[i] = false;
            }
            return;
        }
    }
    ctx.response.result = services.R_OUT_OF_HANDLES;
}

pub fn release(service: u32, data: u32) void {
    if (service == services.ACC_PROFILE or service == services.ACC_PROFILE_EDITOR or service == services.ACC_SYSTEM_MANAGER or service == services.ACC_ADMIN) {
        if (data < MAX_OBJECTS) {
            objects_used[data] = false;
        }
    } else if (service == services.ACC_ASYNC) {
        if (data < MAX_ASYNC and async_used[data]) {
            async_events[data].destroy();
            async_used[data] = false;
        }
    }
}

fn command_supported(service: u32, command: u32) bool {
    switch (service) {
        services.ACC => {
            switch (command) {
                0, 1, 2, 3, 4, 5, 50, 51, 52, 60, 100, 101, 110, 131, 140, 141, 150, 160 => return true,
                else => return false,
            }
        },
        services.ACC_U1 => {
            switch (command) {
                0, 1, 2, 3, 4, 5, 50, 51, 52, 60, 102, 110, 140, 401 => return true,
                else => return false,
            }
        },
        services.ACC_SU => {
            switch (command) {
                0, 1, 2, 3, 4, 5, 50, 51, 52, 60, 102, 110, 140, 200, 201, 203, 204, 205, 250, 401 => return true,
                else => return false,
            }
        },
        else => return false,
    }
}

fn store_save_data_thumbnail(ctx: *Ctx, uuid: Uuid, tid: u64) void {
    if (tid == 0) {
        ctx.response.result = RESULT_INVALID_APPLICATION;
        return;
    }
    if (uuid.is_invalid()) {
        ctx.response.result = RESULT_INVALID_USER_ID;
        return;
    }
    var size: u64 = 0;
    if (util.in_buffer(ctx)) |source| {
        size = source.size;
    }
    if (size != THUMBNAIL_SIZE) {
        ctx.response.result = RESULT_INVALID_ARRAY_LENGTH;
        return;
    }
}

fn select_user_without_interaction(ctx: *Ctx) void {
    if (user_count != 1) {
        push_uuid(ctx, .{});
        return;
    }
    var any_valid = false;
    for (0..MAX_USERS) |i| {
        if (profiles[i].uuid.is_valid()) {
            any_valid = true;
        }
    }
    if (!any_valid) {
        ctx.response.result = RESULT_UNKNOWN;
        push_uuid(ctx, .{});
        return;
    }
    push_uuid(ctx, profiles[0].uuid);
}

pub fn interface(ctx: *Ctx) void {
    ensure_initialized();
    const command = ctx.request.command;
    if (!command_supported(ctx.service, command)) {
        services.unhandled(ctx);
        return;
    }
    const is_u0 = ctx.service == services.ACC;
    const is_su = ctx.service == services.ACC_SU;
    switch (command) {
        0 => ctx.response.push32(@intCast(user_count)),
        1 => util.push_bool(ctx, user_index(uuid_at(ctx, 0)) != null),
        2 => write_uuid_array(ctx, all_users()),
        3 => write_uuid_array(ctx, open_users_from(&profiles)),
        4 => push_uuid(ctx, last_opened_user),
        5 => open_uuid_object(ctx, services.ACC_PROFILE, uuid_at(ctx, 0)),
        50 => util.push_bool(ctx, true),
        51, 52 => select_user_without_interaction(ctx),
        60 => write_uuid_array(ctx, open_users_from(&stored_opened_profiles)),
        131 => write_uuid_array(ctx, open_users_from(&stored_opened_profiles)),
        100 => {
            const session = ctx.session;
            if ((session.object & 0x80000000) != 0) {
                ctx.response.result = RESULT_APPLICATION_INFO_ALREADY_INITIALIZED;
                return;
            }
            session.object = session.object | 0x80000000;
        },
        140 => {
            if (is_u0) {
                const session = ctx.session;
                if ((session.object & 0x80000000) != 0) {
                    ctx.response.result = RESULT_APPLICATION_INFO_ALREADY_INITIALIZED;
                    return;
                }
                session.object = session.object | 0x80000000;
            } else {
                write_uuid_array(ctx, all_users());
            }
        },
        141 => write_uuid_array(ctx, all_users()),
        101 => services.open_object(ctx, services.ACC_MANAGER, 0),
        102 => open_uuid_object(ctx, services.ACC_SYSTEM_MANAGER, uuid_at(ctx, 0)),
        110 => {
            if (is_su) {
                store_save_data_thumbnail(ctx, uuid_at(ctx, 0), util.in_u64(ctx, 16));
            } else {
                store_save_data_thumbnail(ctx, uuid_at(ctx, 0), 1);
            }
        },
        150 => util.push_bool(ctx, false),
        160 => {},
        200 => {
            const uuid = make_random_uuid();
            var name: [32]u8 = @splat(0);
            const text = "Eden";
            for (0..text.len) |i| {
                name[i] = text[i];
            }
            _ = create_new_user(uuid, name);
            push_uuid(ctx, uuid);
        },
        201 => {},
        203 => {
            if (!remove_user(uuid_at(ctx, 0))) {
                ctx.response.result = 1;
            }
        },
        204 => set_user_position(util.in_u64(ctx, 0), uuid_at(ctx, 8)),
        205 => open_uuid_object(ctx, services.ACC_PROFILE_EDITOR, uuid_at(ctx, 0)),
        250 => open_uuid_object(ctx, services.ACC_ADMIN, uuid_at(ctx, 0)),
        401 => ctx.response.push32(0),
        else => services.unhandled(ctx),
    }
}

fn profile_base_bytes(profile: *const Profile, out: *[0x38]u8) void {
    for (0..8) |k| {
        out[k] = @truncate(profile.uuid.low >> @as(u6, @intCast(k * 8)));
        out[8 + k] = @truncate(profile.uuid.high >> @as(u6, @intCast(k * 8)));
        out[16 + k] = @truncate(profile.creation_time >> @as(u6, @intCast(k * 8)));
    }
    for (0..32) |k| {
        out[24 + k] = profile.username[k];
    }
}

pub fn profile_interface(ctx: *Ctx) void {
    const slot = ctx.data;
    const is_editor = ctx.service == services.ACC_PROFILE_EDITOR;
    if (slot >= MAX_OBJECTS or !objects_used[slot]) {
        ctx.response.result = RESULT_UNKNOWN;
        return;
    }
    const uuid = objects[slot];
    switch (ctx.request.command) {
        0 => {
            const index = if (user_index(uuid)) |found| found else {
                ctx.response.result = RESULT_UNKNOWN;
                return;
            };
            write_out(ctx, &profiles[index].data);
            var base: [0x38]u8 = @splat(0);
            profile_base_bytes(&profiles[index], &base);
            ctx.response.push_bytes(&base);
        },
        1 => {
            const index = if (user_index(uuid)) |found| found else {
                ctx.response.result = RESULT_UNKNOWN;
                return;
            };
            var base: [0x38]u8 = @splat(0);
            profile_base_bytes(&profiles[index], &base);
            ctx.response.push_bytes(&base);
        },
        10 => ctx.response.push32(jpeg.BACKUP.len),
        11 => {
            write_out(ctx, &jpeg.BACKUP);
            ctx.response.push32(jpeg.BACKUP.len);
        },
        20 => {},
        21 => {},
        30 => {},
        100, 101 => {
            if (!is_editor) {
                services.unhandled(ctx);
                return;
            }
            store_profile(ctx, uuid, ctx.request.command == 101);
        },
        110 => {
            if (!is_editor) {
                services.unhandled(ctx);
            }
        },
        else => services.unhandled(ctx),
    }
}

fn store_profile(ctx: *Ctx, uuid: Uuid, with_image: bool) void {
    var base: [0x38]u8 = @splat(0);
    const base_offset = ctx.request.param(0);
    for (0..0x38) |i| {
        base[i] = ctx.request.raw[base_offset + i];
    }
    var user_data_source: ?@import("ipc.zig").Descriptor = null;
    if (with_image) {
        if (ctx.request.x_count != 0) {
            user_data_source = ctx.request.x[0];
        }
    } else {
        user_data_source = util.in_buffer(ctx);
    }
    const source = if (user_data_source) |found| found else {
        ctx.response.result = RESULT_INVALID_ARRAY_LENGTH;
        return;
    };
    if (source.size < 0x80) {
        ctx.response.result = RESULT_INVALID_ARRAY_LENGTH;
        return;
    }
    var data: [0x80]u8 = @splat(0);
    _ = kernel.memory.read_bytes(source.address, &data);
    const index = if (user_index(uuid)) |found| found else {
        ctx.response.result = RESULT_ACCOUNT_UPDATE_FAILED;
        return;
    };
    var new_uuid: Uuid = .{};
    for (0..8) |k| {
        new_uuid.low = new_uuid.low | (@as(u64, base[k]) << @as(u6, @intCast(k * 8)));
        new_uuid.high = new_uuid.high | (@as(u64, base[8 + k]) << @as(u6, @intCast(k * 8)));
    }
    if (new_uuid.is_invalid()) {
        ctx.response.result = RESULT_ACCOUNT_UPDATE_FAILED;
        return;
    }
    var timestamp: u64 = 0;
    for (0..8) |k| {
        timestamp = timestamp | (@as(u64, base[16 + k]) << @as(u6, @intCast(k * 8)));
    }
    profiles[index].uuid = new_uuid;
    for (0..32) |k| {
        profiles[index].username[k] = base[24 + k];
    }
    profiles[index].creation_time = timestamp;
    profiles[index].data = data;
}

pub fn manager_for_application(ctx: *Ctx) void {
    ensure_initialized();
    switch (ctx.request.command) {
        0 => {},
        1 => ctx.response.push64(last_opened_user.hash()),
        2 => async_new(ctx),
        3 => ctx.response.push32(0),
        4 => {
            const zero: [0x100]u8 = @splat(0);
            write_out(ctx, &zero);
            ctx.response.push32(0x100);
        },
        130, 136 => {
            const zero: [0x68]u8 = @splat(0);
            write_out(ctx, &zero);
            if (ctx.request.b_count > 1 and ctx.request.b[1].size != 0) {
                var i: u64 = 0;
                for (0..ctx.request.b[1].size) |_| {
                    kernel.memory.write(ctx.request.b[1].address + i, 1, 0);
                    i = i + 1;
                }
            }
            ctx.response.push64(last_opened_user.hash());
        },
        160 => store_opened_users(),
        else => services.unhandled(ctx),
    }
}

pub fn manager_for_system_service(ctx: *Ctx) void {
    const slot = ctx.data;
    if (slot >= MAX_OBJECTS or !objects_used[slot]) {
        ctx.response.result = RESULT_UNKNOWN;
        return;
    }
    switch (ctx.request.command) {
        0 => {},
        1 => ctx.response.push64(objects[slot].hash()),
        3, 4 => {},
        143 => {
            ctx.response.push32(0);
            ctx.response.push32(0);
            ctx.response.push64(0);
        },
        else => services.unhandled(ctx),
    }
}

pub fn administrator(ctx: *Ctx) void {
    switch (ctx.request.command) {
        250 => util.push_bool(ctx, false),
        else => services.unhandled(ctx),
    }
}

pub fn async_context(ctx: *Ctx) void {
    const slot = ctx.data;
    if (slot >= MAX_ASYNC or !async_used[slot]) {
        ctx.response.result = RESULT_UNKNOWN;
        return;
    }
    switch (ctx.request.command) {
        0 => util.out_event(ctx, &async_events[slot]),
        1 => async_events[slot].signal(),
        2 => util.push_bool(ctx, true),
        3 => {},
        else => services.unhandled(ctx),
    }
}

pub fn empty_service(ctx: *Ctx) void {
    services.unhandled(ctx);
}
