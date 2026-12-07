const storage = @import("am_storage.zig");
const applet_module = @import("am_applet.zig");
const acc = @import("acc.zig");

pub const KIND_NONE: u32 = 0;
pub const KIND_CONTROLLER: u32 = 1;
pub const KIND_ERROR: u32 = 2;
pub const KIND_PROFILE_SELECT: u32 = 3;
pub const KIND_NET_CONNECT: u32 = 4;
pub const KIND_AUTH: u32 = 5;
pub const KIND_PHOTO_VIEWER: u32 = 6;
pub const KIND_STUB: u32 = 7;

pub const State = struct {
    complete: bool = false,
    status: u32 = 0,
    library_version: u32 = 0,
    controller_single_mode: bool = false,
    error_mode: u8 = 0,
    error_code: u32 = 0,
    profile_version: u32 = 0,
    auth_type: u32 = 0,
    auth_arg0: u8 = 0,
    auth_arg1: u8 = 0,
    auth_arg2: u8 = 0,
    photo_mode: u8 = 0,
};

pub const RESULT_ERROR_INVALID_PIN: u32 = 123 | (221 << 9);
pub const RESULT_ACCOUNT_CANCELLED_BY_USER: u32 = 124 | (0x65 << 9);

pub fn kind_for(applet_id: u32) u32 {
    switch (applet_id) {
        applet_module.APPLET_AUTH => return KIND_AUTH,
        applet_module.APPLET_CONTROLLER => return KIND_CONTROLLER,
        applet_module.APPLET_ERROR => return KIND_ERROR,
        applet_module.APPLET_PROFILE_SELECT => return KIND_PROFILE_SELECT,
        applet_module.APPLET_PHOTO_VIEWER => return KIND_PHOTO_VIEWER,
        applet_module.APPLET_NET_CONNECT => return KIND_NET_CONNECT,
        applet_module.APPLET_NONE => return KIND_NONE,
        else => return KIND_STUB,
    }
}

fn broker_of(index: u32) *storage.Broker {
    return &storage.brokers[applet_module.get(index).caller_applet_broker];
}

fn pop_in_data(index: u32) ?u32 {
    var slot: u32 = 0;
    if (broker_of(index).in_data.pop(&slot) != 0) {
        return null;
    }
    return slot;
}

fn pop_interactive_in_data(index: u32) ?u32 {
    var slot: u32 = 0;
    if (broker_of(index).interactive_in_data.pop(&slot) != 0) {
        return null;
    }
    return slot;
}

fn push_out_data(index: u32, slot: u32) void {
    broker_of(index).out_data.push(slot);
    storage.unref(slot);
}

fn push_interactive_out_data(index: u32, slot: u32) void {
    broker_of(index).interactive_out_data.push(slot);
    storage.unref(slot);
}

fn push_out_bytes(index: u32, bytes: []const u8) void {
    if (storage.create_from(bytes)) |slot| {
        push_out_data(index, slot);
    }
}

fn push_interactive_out_bytes(index: u32, bytes: []const u8) void {
    if (storage.create_from(bytes)) |slot| {
        push_interactive_out_data(index, slot);
    }
}

fn drain_all(index: u32) void {
    var slot: u32 = 0;
    for (0..storage.CHANNEL_CAPACITY) |_| {
        if (broker_of(index).in_data.pop(&slot) == 0) {
            storage.unref(slot);
        }
    }
    for (0..storage.CHANNEL_CAPACITY) |_| {
        if (broker_of(index).interactive_in_data.pop(&slot) == 0) {
            storage.unref(slot);
        }
    }
}

fn exit_applet(index: u32) void {
    const a = applet_module.get(index);
    a.is_completed = true;
    a.state_changed_event.signal();
    if (a.caller_applet != applet_module.NONE) {
        applet_module.child_remove(a.caller_applet, index);
    }
    applet_module.request_update();
}

fn read_u32(data: []const u8, offset: usize) u32 {
    return @as(u32, data[offset]) | (@as(u32, data[offset + 1]) << 8) | (@as(u32, data[offset + 2]) << 16) | (@as(u32, data[offset + 3]) << 24);
}

fn read_u64(data: []const u8, offset: usize) u64 {
    return @as(u64, read_u32(data, offset)) | (@as(u64, read_u32(data, offset + 4)) << 32);
}

fn put_u32(data: []u8, offset: usize, value: u32) void {
    for (0..4) |i| {
        data[offset + i] = @truncate(value >> @as(u5, @intCast(i * 8)));
    }
}

fn put_u64(data: []u8, offset: usize, value: u64) void {
    put_u32(data, offset, @truncate(value));
    put_u32(data, offset + 4, @truncate(value >> 32));
}

fn read_storage(slot: u32, out: []u8) usize {
    const size: usize = @intCast(storage.storages[slot].size);
    const count = @min(size, out.len);
    _ = storage.read(slot, 0, out[0..count]);
    return count;
}

fn initialize_common(index: u32) void {
    const a = applet_module.get(index);
    if (pop_in_data(index)) |slot| {
        var common: [0x20]u8 = @splat(0);
        _ = read_storage(slot, &common);
        a.frontend_state.library_version = read_u32(&common, 8);
        storage.unref(slot);
    }
    a.frontend_initialized = true;
}

pub fn initialize(index: u32) void {
    const a = applet_module.get(index);
    const s = &a.frontend_state;
    switch (a.frontend_kind) {
        KIND_CONTROLLER => {
            initialize_common(index);
            s.complete = false;
            var mode: u8 = 0;
            if (pop_in_data(index)) |slot| {
                var private_arg: [0x14]u8 = @splat(0);
                _ = read_storage(slot, &private_arg);
                mode = private_arg[10];
                storage.unref(slot);
            }
            if (pop_in_data(index)) |slot| {
                var user_arg: [0x430]u8 = @splat(0);
                _ = read_storage(slot, &user_arg);
                if (mode == 0 or mode == 1) {
                    s.controller_single_mode = user_arg[5] != 0;
                }
                storage.unref(slot);
            }
        },
        KIND_ERROR => {
            initialize_common(index);
            s.complete = false;
            if (pop_in_data(index)) |slot| {
                var data: [0x1018]u8 = @splat(0);
                _ = read_storage(slot, &data);
                s.error_mode = data[0];
                switch (data[0]) {
                    0 => {
                        if (data[6] != 0) {
                            const code = read_u64(&data, 8);
                            const category: u32 = @truncate(code >> 32);
                            const number: u32 = @truncate(code);
                            s.error_code = ((category -% 2000) & 0x1FF) | (number << 9);
                        } else {
                            s.error_code = read_u32(&data, 16);
                        }
                    },
                    1 => {
                        const code = read_u64(&data, 8);
                        const category: u32 = @truncate(code >> 32);
                        const number: u32 = @truncate(code);
                        s.error_code = ((category -% 2000) & 0x1FF) | (number << 9);
                    },
                    2 => s.error_code = read_u32(&data, 8),
                    4, 5 => {
                        const code = read_u64(&data, 8);
                        const category: u32 = @truncate(code >> 32);
                        const number: u32 = @truncate(code);
                        s.error_code = ((category -% 2000) & 0x1FF) | (number << 9);
                    },
                    else => {},
                }
                storage.unref(slot);
            }
        },
        KIND_PROFILE_SELECT => {
            s.complete = false;
            s.status = 0;
            initialize_common(index);
            s.profile_version = s.library_version;
            if (pop_in_data(index)) |slot| {
                storage.unref(slot);
            }
        },
        KIND_NET_CONNECT => {
            initialize_common(index);
            s.complete = false;
        },
        KIND_AUTH => {
            initialize_common(index);
            s.complete = false;
            if (pop_in_data(index)) |slot| {
                var data: [0xC]u8 = @splat(0);
                _ = read_storage(slot, &data);
                s.auth_type = read_u32(&data, 4);
                s.auth_arg0 = data[8];
                s.auth_arg1 = data[9];
                s.auth_arg2 = data[10];
                storage.unref(slot);
            }
        },
        KIND_PHOTO_VIEWER => {
            initialize_common(index);
            s.complete = false;
            if (pop_in_data(index)) |slot| {
                var data: [1]u8 = @splat(0);
                _ = read_storage(slot, &data);
                s.photo_mode = data[0];
                storage.unref(slot);
            }
        },
        KIND_STUB => {
            initialize_common(index);
            drain_all(index);
        },
        else => {},
    }
}

fn profile_selection_complete(index: u32) void {
    var output: [0x18]u8 = @splat(0);
    put_u64(&output, 0, 0);
    put_u64(&output, 8, acc.first_user().low);
    put_u64(&output, 16, acc.first_user().high);
    push_out_bytes(index, &output);
    exit_applet(index);
}

fn auth_finished(index: u32, successful: bool) void {
    const a = applet_module.get(index);
    a.frontend_state.status = if (successful) 0 else RESULT_ERROR_INVALID_PIN;
    var out: [4]u8 = @splat(0);
    put_u32(&out, 0, a.frontend_state.status);
    push_out_bytes(index, &out);
    exit_applet(index);
}

pub fn execute(index: u32) void {
    const a = applet_module.get(index);
    const s = &a.frontend_state;
    switch (a.frontend_kind) {
        KIND_CONTROLLER => {
            var result: [0xC]u8 = @splat(0);
            result[0] = 1;
            put_u32(&result, 4, 0);
            put_u32(&result, 8, 0);
            s.complete = true;
            push_out_bytes(index, &result);
            exit_applet(index);
        },
        KIND_ERROR => {
            if (s.complete) {
                return;
            }
            s.complete = true;
            var out: [0x1000]u8 = @splat(0);
            push_out_bytes(index, &out);
            exit_applet(index);
        },
        KIND_PROFILE_SELECT => {
            if (s.complete) {
                return;
            }
            s.complete = true;
            profile_selection_complete(index);
        },
        KIND_NET_CONNECT => {},
        KIND_AUTH => {
            if (s.complete) {
                return;
            }
            s.complete = true;
            switch (s.auth_type) {
                0 => {
                    if (s.auth_arg0 == 1 and s.auth_arg1 == 0 and s.auth_arg2 == 1) {
                        auth_finished(index, true);
                    } else if (s.auth_arg1 == 0 and s.auth_arg2 == 0) {
                        auth_finished(index, true);
                    }
                },
                1, 2 => {
                    if (s.auth_arg0 == 0 and s.auth_arg1 == 0 and s.auth_arg2 == 0) {
                        auth_finished(index, true);
                    }
                },
                else => {},
            }
        },
        KIND_PHOTO_VIEWER => {
            if (s.complete) {
                return;
            }
            if (s.photo_mode == 0 or s.photo_mode == 1) {
                s.complete = true;
                const empty: [0]u8 = .{};
                push_out_bytes(index, &empty);
                exit_applet(index);
            }
        },
        KIND_STUB => {
            drain_all(index);
            var out: [0x1000]u8 = @splat(0);
            push_out_bytes(index, &out);
            push_interactive_out_bytes(index, &out);
            exit_applet(index);
        },
        else => {},
    }
}

pub fn execute_interactive(index: u32) void {
    const a = applet_module.get(index);
    switch (a.frontend_kind) {
        KIND_STUB => {
            drain_all(index);
            var out: [0x1000]u8 = @splat(0);
            push_out_bytes(index, &out);
            push_interactive_out_bytes(index, &out);
            exit_applet(index);
        },
        else => {},
    }
}

pub fn request_exit(index: u32) void {
    _ = index;
}
