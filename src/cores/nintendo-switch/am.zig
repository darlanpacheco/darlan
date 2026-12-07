const kernel = @import("kernel.zig");
const ipc = @import("ipc.zig");
const services = @import("services.zig");
const storage = @import("am_storage.zig");
const applet_module = @import("am_applet.zig");
const frontend = @import("am_frontend.zig");
const lifecycle = @import("am_lifecycle.zig");
const Event = @import("service_event.zig").Event;

const Ctx = services.Ctx;
const NONE = applet_module.NONE;

pub const MAX_LOCKS: usize = 16;
pub const Lock = struct {
    used: bool = false,
    locked: bool = false,
    event: Event = .{},
};
pub var locks: [MAX_LOCKS]Lock = @splat(.{});

pub var main_applet_volume: u32 = 0x3F800000;
pub var library_applet_volume: u32 = 0x3F800000;
pub var transparent_volume_rate: u32 = 0x3F800000;
pub var fade_time_ns: i64 = 0;

fn in_u8(ctx: *Ctx, offset: usize) u8 {
    return ctx.request.raw[ctx.request.param(offset)];
}

fn in_bool(ctx: *Ctx, offset: usize) bool {
    return in_u8(ctx, offset) != 0;
}

fn in_u32(ctx: *Ctx, offset: usize) u32 {
    return ctx.request.u32_at(ctx.request.param(offset));
}

fn in_u64(ctx: *Ctx, offset: usize) u64 {
    return ctx.request.u64_at(ctx.request.param(offset));
}

fn push_bool(ctx: *Ctx, value: bool) void {
    ctx.response.push32(if (value) 1 else 0);
}

fn applet_of(ctx: *Ctx) u32 {
    return ctx.data & 0xFF;
}

fn applet_ptr(ctx: *Ctx) *applet_module.Applet {
    return applet_module.get(applet_of(ctx));
}

fn out_event(ctx: *Ctx, event: *Event) void {
    const handle = event.handle();
    if (handle == 0) {
        ctx.response.result = services.R_OUT_OF_HANDLES;
        return;
    }
    ctx.response.add_copy(handle);
}

fn in_buffer(ctx: *Ctx) ?ipc.Descriptor {
    if (ctx.request.a_count != 0 and ctx.request.a[0].size != 0) {
        return ctx.request.a[0];
    }
    if (ctx.request.x_count != 0 and ctx.request.x[0].size != 0) {
        return ctx.request.x[0];
    }
    return null;
}

fn out_buffer(ctx: *Ctx) ?ipc.Descriptor {
    if (ctx.request.b_count != 0 and ctx.request.b[0].size != 0) {
        return ctx.request.b[0];
    }
    if (ctx.request.c_count != 0 and ctx.request.c[0].size != 0) {
        return ctx.request.c[0];
    }
    return null;
}

const InputObject = struct { service: u32, data: u32 };

fn input_object(ctx: *Ctx, index: usize) ?InputObject {
    if (services.is_domain_session(ctx.session_index)) {
        if (index >= ctx.request.domain_input_count) {
            return null;
        }
        const packed_object = services.domain_object(ctx.session_index, ctx.request.input_objects[index]);
        if (packed_object == 0) {
            return null;
        }
        return .{ .service = packed_object & 0xFF, .data = packed_object >> 8 };
    }
    var handle: u32 = 0;
    if (index < ctx.request.copy_count) {
        handle = ctx.request.copy_handles[index];
    } else if (index < ctx.request.move_count) {
        handle = ctx.request.move_handles[index];
    } else {
        return null;
    }
    const entry = if (kernel.handle_get(handle)) |found| found else return null;
    if (entry.kind != .session) {
        return null;
    }
    const session = &kernel.sessions[entry.index];
    return .{ .service = session.service, .data = session.object };
}

fn input_storage(ctx: *Ctx, index: usize) ?u32 {
    const object = if (input_object(ctx, index)) |found| found else return null;
    if (object.service != services.AM_STORAGE) {
        return null;
    }
    return object.data;
}

fn open_storage(ctx: *Ctx, slot: u32) void {
    storage.ref(slot);
    services.open_object(ctx, services.AM_STORAGE, slot);
    if (ctx.response.result != 0) {
        storage.unref(slot);
    }
}

fn open_storage_transfer(ctx: *Ctx, slot: u32) void {
    storage.ref(slot);
    services.open_object(ctx, services.AM_ACCESSOR, slot);
    if (ctx.response.result != 0) {
        storage.unref(slot);
    }
}

fn open_transfer_accessor(ctx: *Ctx, slot: u32) void {
    storage.ref(slot);
    services.open_object(ctx, services.AM_TRANSFER_ACCESSOR, slot);
    if (ctx.response.result != 0) {
        storage.unref(slot);
    }
}

pub fn release(service: u32, data: u32) void {
    if (service == services.AM_STORAGE or service == services.AM_ACCESSOR or service == services.AM_TRANSFER_ACCESSOR) {
        storage.unref(data);
    } else if (service == services.SELF_CONTROLLER) {
        applet_module.layer_finalize(data & 0xFF);
    } else if (service == services.LOCK_ACCESSOR) {
        if (data < MAX_LOCKS and locks[data].used) {
            locks[data].event.destroy();
            locks[data] = .{};
        }
    }
}

pub fn start(program_id: u64) void {
    applet_module.start_application(program_id, -1);
}

pub fn applet_oe(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            var index = applet_module.by_aruid(ctx.request.pid);
            if (index == NONE) {
                index = applet_module.main_applet();
            }
            if (index == NONE) {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            }
            services.open_object(ctx, services.APPLICATION_PROXY, index);
        },
        else => services.unhandled(ctx),
    }
}

pub fn application_proxy(ctx: *Ctx) void {
    const index = applet_of(ctx);
    switch (ctx.request.command) {
        0 => services.open_object(ctx, services.COMMON_STATE_GETTER, index),
        1 => {
            applet_module.layer_initialize(index);
            services.open_object(ctx, services.SELF_CONTROLLER, index);
        },
        2 => services.open_object(ctx, services.WINDOW_CONTROLLER, index),
        3 => services.open_object(ctx, services.AUDIO_CONTROLLER, index),
        4 => services.open_object(ctx, services.DISPLAY_CONTROLLER, index),
        10 => services.open_object(ctx, services.PROCESS_WINDING, index),
        11 => services.open_object(ctx, services.LIBRARY_APPLET_CREATOR, index),
        20 => services.open_object(ctx, services.APPLICATION_FUNCTIONS, index),
        1000 => services.open_object(ctx, services.DEBUG_FUNCTIONS, index),
        else => services.unhandled(ctx),
    }
}

fn open_lock_accessor(ctx: *Ctx) void {
    for (0..MAX_LOCKS) |i| {
        if (!locks[i].used) {
            locks[i] = .{ .used = true };
            locks[i].event.signal();
            services.open_object(ctx, services.LOCK_ACCESSOR, @intCast(i));
            if (ctx.response.result != 0) {
                locks[i].event.destroy();
                locks[i] = .{};
            }
            return;
        }
    }
    ctx.response.result = services.R_OUT_OF_HANDLES;
}

pub fn common_state_getter(ctx: *Ctx) void {
    const a = applet_ptr(ctx);
    switch (ctx.request.command) {
        0 => out_event(ctx, &a.lifecycle_manager.system_event),
        1 => {
            var message: u32 = 0;
            if (!a.lifecycle_manager.pop_message(&message)) {
                ctx.response.result = storage.RESULT_NO_MESSAGES;
                return;
            }
            ctx.response.push32(message);
        },
        5 => ctx.response.push32(if (applet_module.docked_mode) 1 else 0),
        6 => ctx.response.push32(if (applet_module.docked_mode) 1 else 0),
        8 => ctx.response.push32(0),
        9 => ctx.response.push32(a.lifecycle_manager.get_and_clear_focus_state()),
        10 => a.sleep_lock_event.signal(),
        11, 12 => a.sleep_lock_event.clear(),
        13 => out_event(ctx, &a.sleep_lock_event),
        20 => {
            const slot = if (input_storage(ctx, 0)) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            var copy: [0x1000]u8 = @splat(0);
            const size: usize = @intCast(storage.storages[slot].size);
            if (size <= copy.len) {
                _ = storage.read(slot, 0, copy[0..size]);
                if (storage.create_from(copy[0..size])) |channel_slot| {
                    applet_module.general_channel.push_back(channel_slot);
                    storage.unref(channel_slot);
                    applet_module.general_channel_event.signal();
                }
            }
        },
        30, 31, 32 => open_lock_accessor(ctx),
        50 => push_bool(ctx, a.vr_mode_enabled),
        51 => a.vr_mode_enabled = in_bool(ctx, 0),
        52 => a.lcd_backlight_off_enabled = in_bool(ctx, 0),
        53 => a.vr_mode_enabled = true,
        54 => a.vr_mode_enabled = false,
        55 => push_bool(ctx, false),
        60 => {
            if (applet_module.docked_mode) {
                ctx.response.push32(1920);
                ctx.response.push32(1080);
            } else {
                ctx.response.push32(1280);
                ctx.response.push32(720);
            }
        },
        61 => out_event(ctx, &a.lifecycle_manager.operation_mode_changed_system_event),
        62 => ctx.response.push32(1),
        63 => out_event(ctx, &a.lifecycle_manager.hdcp_state_changed_event),
        66 => {},
        68 => ctx.response.push32(0),
        80 => {
            const kind = in_u32(ctx, 0);
            switch (kind) {
                1 => {
                    if (!a.home_button_short_pressed_blocked) {
                        a.lifecycle_manager.push_unordered_message(lifecycle.MESSAGE_DETECT_SHORT_PRESSING_HOME_BUTTON);
                    }
                },
                2 => {
                    if (!a.home_button_long_pressed_blocked) {
                        a.lifecycle_manager.push_unordered_message(lifecycle.MESSAGE_DETECT_LONG_PRESSING_HOME_BUTTON);
                    }
                },
                6 => {
                    if (a.handling_capture_button_short_pressed_message_enabled_for_applet) {
                        a.lifecycle_manager.push_unordered_message(lifecycle.MESSAGE_DETECT_SHORT_PRESSING_CAPTURE_BUTTON);
                    }
                },
                7 => {
                    if (a.handling_capture_button_long_pressed_message_enabled_for_applet) {
                        a.lifecycle_manager.push_unordered_message(lifecycle.MESSAGE_DETECT_LONG_PRESSING_CAPTURE_BUTTON);
                    }
                },
                else => {},
            }
        },
        100 => a.home_button_short_pressed_blocked = !in_bool(ctx, 0),
        120 => {
            var count: u32 = 0;
            if (out_buffer(ctx)) |target| {
                const capacity: u32 = @intCast(target.size / 4);
                var current = applet_of(ctx);
                for (0..capacity) |_| {
                    if (current == NONE) {
                        break;
                    }
                    kernel.memory.write(target.address + count * 4, 4, applet_module.get(current).applet_id);
                    count = count + 1;
                    current = applet_module.get(current).caller_applet;
                }
            }
            ctx.response.push32(count);
        },
        130 => a.lifecycle_manager.push_unordered_message(lifecycle.MESSAGE_STARTUP_LOGO_DISAPPEARED),
        200 => ctx.response.push32(0),
        300 => ctx.response.push32(1),
        610, 611 => {},
        900 => a.request_exit_to_library_applet_at_execute_next_program_enabled = true,
        1000 => a.vr_mode_enabled_3d = true,
        1001 => a.vr_mode_enabled_3d = false,
        1002 => push_bool(ctx, a.vr_mode_enabled_3d),
        1003 => {
            ctx.response.push32(0);
            ctx.response.push32(0);
            ctx.response.push32(1280);
            ctx.response.push32(720);
        },
        1004 => {
            ctx.response.push32(@bitCast(@as(f32, 137.25)));
            ctx.response.push32(@bitCast(@as(f32, 77.2)));
        },
        1005 => {
            ctx.response.push32(1280);
            ctx.response.push32(720);
        },
        else => services.unhandled(ctx),
    }
}

pub fn self_controller(ctx: *Ctx) void {
    const index = applet_of(ctx);
    const a = applet_module.get(index);
    switch (ctx.request.command) {
        0 => applet_module.process_terminate(index),
        1 => {
            if (a.lifecycle_manager.has_requested_exit) {
                applet_module.process_terminate(index);
            } else {
                a.exit_locked = true;
                applet_module.exit_locked = true;
            }
        },
        2 => {
            a.exit_locked = false;
            applet_module.exit_locked = false;
            if (a.lifecycle_manager.has_requested_exit) {
                applet_module.process_terminate(index);
            }
        },
        3 => a.fatal_section_count = a.fatal_section_count + 1,
        4 => {
            if (a.fatal_section_count <= 0) {
                ctx.response.result = storage.RESULT_FATAL_SECTION_COUNT_IMBALANCE;
                return;
            }
            a.fatal_section_count = a.fatal_section_count - 1;
        },
        9 => {
            a.library_applet_launchable_event.signal();
            out_event(ctx, &a.library_applet_launchable_event);
        },
        10 => a.screenshot_permission = in_u32(ctx, 0),
        11 => a.lifecycle_manager.set_operation_mode_changed_notification_enabled(in_bool(ctx, 0)),
        12 => a.lifecycle_manager.set_performance_mode_changed_notification_enabled(in_bool(ctx, 0)),
        13 => {
            a.lifecycle_manager.set_focus_state_changed_notification_enabled(in_bool(ctx, 0));
            a.lifecycle_manager.set_focus_handling_mode(in_bool(ctx, 2));
            applet_module.update_suspension_state(index, true);
        },
        14 => a.lifecycle_manager.resume_notification_enabled = in_bool(ctx, 0),
        15 => {
            a.screen_shot_identity_applet_id = in_u32(ctx, 0);
            a.screen_shot_identity_application_id = in_u64(ctx, 8);
        },
        16 => {
            a.lifecycle_manager.set_out_of_focus_suspending_enabled(in_bool(ctx, 0));
            applet_module.update_suspension_state(index, false);
        },
        19 => a.album_image_orientation = in_u32(ctx, 0),
        40 => {
            var layer_id: u64 = 0;
            const result = applet_module.layer_create_managed(index, &layer_id);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            ctx.response.push64(layer_id);
        },
        41 => ctx.response.result = applet_module.layer_is_system_buffer_sharing_enabled(index),
        42 => {
            const result = applet_module.layer_is_system_buffer_sharing_enabled(index);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            ctx.response.push64(a.layer_shared_buffer_id);
            ctx.response.push64(a.layer_shared_layer_id);
        },
        43 => {
            const result = applet_module.layer_is_system_buffer_sharing_enabled(index);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            ctx.response.push64(a.layer_shared_buffer_id);
        },
        44 => {
            var layer_id: u64 = 0;
            const result = applet_module.layer_create_managed(index, &layer_id);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            ctx.response.push64(layer_id);
            ctx.response.push64(0);
        },
        50 => a.handles_request_to_display = in_bool(ctx, 0),
        51, 60, 61, 65 => {},
        62 => a.idle_time_detection_extension = in_u32(ctx, 0),
        63 => ctx.response.push32(a.idle_time_detection_extension),
        67 => push_bool(ctx, false),
        68 => a.auto_sleep_disabled = in_bool(ctx, 0),
        69 => push_bool(ctx, a.auto_sleep_disabled),
        72 => {},
        90 => ctx.response.push64(a.suspended_ticks),
        91 => out_event(ctx, &a.accumulated_suspended_tick_changed_event),
        100 => a.album_image_taken_notification_enabled = in_bool(ctx, 0),
        120 => {},
        130 => a.record_volume_muted = in_bool(ctx, 0),
        230 => ctx.response.push32(0),
        240 => {},
        else => services.unhandled(ctx),
    }
}

pub fn window_controller(ctx: *Ctx) void {
    const index = applet_of(ctx);
    const a = applet_module.get(index);
    switch (ctx.request.command) {
        1 => ctx.response.push64(a.aruid),
        2 => {
            if (a.caller_applet != NONE) {
                ctx.response.push64(applet_module.get(a.caller_applet).aruid);
            } else {
                ctx.response.push64(0);
            }
        },
        10, 11, 12, 21 => {},
        20 => applet_module.request_applet_visibility_state(index, in_bool(ctx, 0)),
        else => services.unhandled(ctx),
    }
}

fn f32_clamp(bits: u32) u32 {
    const value: f32 = @bitCast(bits);
    if (value < 0.0) {
        return @bitCast(@as(f32, 0.0));
    }
    if (value > 1.0) {
        return @bitCast(@as(f32, 1.0));
    }
    return bits;
}

pub fn audio_controller(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => {
            main_applet_volume = f32_clamp(in_u32(ctx, 0));
            library_applet_volume = f32_clamp(in_u32(ctx, 4));
        },
        1 => ctx.response.push32(main_applet_volume),
        2 => ctx.response.push32(library_applet_volume),
        3 => {
            main_applet_volume = f32_clamp(in_u32(ctx, 0));
            fade_time_ns = @bitCast(in_u64(ctx, 8));
        },
        4 => transparent_volume_rate = f32_clamp(in_u32(ctx, 0)),
        else => services.unhandled(ctx),
    }
}

pub fn display_controller(ctx: *Ctx) void {
    const a = applet_ptr(ctx);
    switch (ctx.request.command) {
        5, 7 => push_bool(ctx, true),
        8 => {},
        20, 23, 25, 27 => {
            if (ctx.request.command == 20 and !a.layer_sharing_enabled) {
                ctx.response.result = applet_module.RESULT_VI_PERMISSION_DENIED;
            }
        },
        22, 24, 26 => {
            if (!a.layer_sharing_enabled) {
                ctx.response.result = applet_module.RESULT_VI_PERMISSION_DENIED;
                return;
            }
            push_bool(ctx, false);
            ctx.response.push32(0);
        },
        else => services.unhandled(ctx),
    }
}

pub fn debug_functions(ctx: *Ctx) void {
    services.unhandled(ctx);
}

pub fn process_winding(ctx: *Ctx) void {
    const index = applet_of(ctx);
    const a = applet_module.get(index);
    switch (ctx.request.command) {
        0 => ctx.response.push32(a.launch_reason_flag),
        11 => {
            if (a.reserved_applet != NONE) {
                const reserved = a.reserved_applet;
                a.reserved_applet = NONE;
                const reserved_applet = applet_module.get(reserved);
                services.open_object(ctx, services.LIB_ACCESSOR, reserved | (reserved_applet.caller_applet_broker << 8));
                return;
            }
            if (a.caller_applet == NONE) {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            }
            services.open_object(ctx, services.LIB_ACCESSOR, a.caller_applet | (a.caller_applet_broker << 8));
        },
        21 => {
            const slot = if (input_storage(ctx, 0)) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            if (a.context_stack_count < applet_module.MAX_CONTEXT_STACK) {
                storage.ref(slot);
                a.context_stack[a.context_stack_count] = slot;
                a.context_stack_count = a.context_stack_count + 1;
            }
        },
        22 => {
            if (a.context_stack_count == 0) {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            }
            a.context_stack_count = a.context_stack_count - 1;
            const slot = a.context_stack[a.context_stack_count];
            open_storage(ctx, slot);
            storage.unref(slot);
        },
        23 => {
            a.reserved_applet = NONE;
            a.unwind_after_reserved = false;
        },
        30 => {
            const reserved = a.reserved_applet;
            applet_module.layer_set_window_visibility(index, false);
            a.exit_locked = false;
            applet_module.exit_locked = false;
            if (reserved != NONE) {
                a.is_winding = true;
                const reserved_applet = applet_module.get(reserved);
                reserved_applet.window_visible = true;
                if (reserved_applet.frontend_kind != frontend.KIND_NONE) {
                    frontend.initialize(reserved);
                    frontend.execute(reserved);
                }
            }
            applet_module.process_terminate(index);
        },
        40, 41 => {
            const object = if (input_object(ctx, 0)) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            if (object.service != services.LIB_ACCESSOR) {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            }
            a.reserved_applet = object.data & 0xFF;
            a.unwind_after_reserved = ctx.request.command == 40;
        },
        else => services.unhandled(ctx),
    }
}

fn program_id_for_applet(applet_id: u32) u64 {
    switch (applet_id) {
        applet_module.APPLET_OVERLAY_DISPLAY => return 0x010000000000100C,
        applet_module.APPLET_QLAUNCH => return 0x0100000000001000,
        applet_module.APPLET_STARTER => return 0x0100000000001012,
        applet_module.APPLET_AUTH => return 0x0100000000001001,
        applet_module.APPLET_CABINET => return 0x0100000000001002,
        applet_module.APPLET_CONTROLLER => return 0x0100000000001003,
        applet_module.APPLET_DATA_ERASE => return 0x0100000000001004,
        applet_module.APPLET_ERROR => return 0x0100000000001005,
        applet_module.APPLET_NET_CONNECT => return 0x0100000000001006,
        applet_module.APPLET_PROFILE_SELECT => return 0x0100000000001007,
        applet_module.APPLET_SOFTWARE_KEYBOARD => return 0x0100000000001008,
        applet_module.APPLET_MII_EDIT => return 0x0100000000001009,
        applet_module.APPLET_WEB => return 0x010000000000100A,
        applet_module.APPLET_SHOP => return 0x010000000000100B,
        applet_module.APPLET_PHOTO_VIEWER => return 0x010000000000100D,
        applet_module.APPLET_SETTINGS => return 0x010000000000100E,
        applet_module.APPLET_OFFLINE_WEB => return 0x010000000000100F,
        applet_module.APPLET_LOGIN_SHARE => return 0x0100000000001010,
        applet_module.APPLET_WEB_AUTH => return 0x0100000000001011,
        applet_module.APPLET_MY_PAGE => return 0x0100000000001013,
        else => return 0,
    }
}

fn create_frontend_applet(ctx: *Ctx, caller: u32, applet_id: u32, mode: u32) void {
    const index = if (applet_module.applet_new(false)) |found| found else {
        ctx.response.result = storage.RESULT_UNKNOWN;
        return;
    };
    const broker = if (storage.broker_create()) |found| found else {
        applet_module.get(index).used = false;
        ctx.response.result = storage.RESULT_UNKNOWN;
        return;
    };
    const a = applet_module.get(index);
    a.program_id = program_id_for_applet(applet_id);
    a.applet_id = applet_id;
    a.applet_type = applet_module.TYPE_LIBRARY_APPLET;
    a.library_applet_mode = mode;
    a.caller_applet = caller;
    a.caller_applet_broker = broker;
    a.frontend_kind = frontend.kind_for(applet_id);
    applet_module.child_add(caller, index);
    services.open_object(ctx, services.LIB_ACCESSOR, index | (broker << 8));
    if (ctx.response.result == 0) {
        applet_module.get(caller).library_applet_launchable_event.signal();
    }
}

pub fn library_applet_creator(ctx: *Ctx) void {
    const index = applet_of(ctx);
    switch (ctx.request.command) {
        0 => create_frontend_applet(ctx, index, in_u32(ctx, 0), in_u32(ctx, 4)),
        3 => create_frontend_applet(ctx, index, in_u32(ctx, 0), in_u32(ctx, 4)),
        10 => {
            const size: i64 = @bitCast(in_u64(ctx, 0));
            if (size <= 0) {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            }
            const slot = if (storage.create_buffer(@intCast(size))) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            open_storage(ctx, slot);
            storage.unref(slot);
        },
        11, 12 => {
            const is_handle = ctx.request.command == 12;
            const size: i64 = @bitCast(in_u64(ctx, if (is_handle) 0 else 8));
            if (size <= 0 or ctx.request.copy_count == 0) {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            }
            const entry = if (kernel.handle_get(ctx.request.copy_handles[0])) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            if (entry.kind != .transfer_memory) {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            }
            const object = &kernel.transfer_memories[entry.index];
            const writable = if (is_handle) true else in_bool(ctx, 0);
            const kind = if (is_handle) storage.KIND_HANDLE else storage.KIND_TRANSFER_MEMORY;
            const slot = if (storage.create_transfer_memory(kind, object.address, size, writable, entry.index)) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            open_storage(ctx, slot);
            storage.unref(slot);
        },
        else => services.unhandled(ctx),
    }
}

pub fn lib_accessor(ctx: *Ctx) void {
    const index = ctx.data & 0xFF;
    const broker_index = (ctx.data >> 8) & 0xFF;
    const a = applet_module.get(index);
    const broker = &storage.brokers[broker_index];
    switch (ctx.request.command) {
        0 => out_event(ctx, &a.state_changed_event),
        1 => push_bool(ctx, a.is_completed),
        10 => {
            if (a.frontend_kind != frontend.KIND_NONE) {
                frontend.initialize(index);
                frontend.execute(index);
            }
        },
        20 => {
            a.lifecycle_manager.request_exit();
            frontend.request_exit(index);
        },
        25 => {
            applet_module.process_terminate(index);
            frontend.request_exit(index);
        },
        30 => ctx.response.result = a.terminate_result,
        60, 90 => {},
        100 => {
            const slot = if (input_storage(ctx, 0)) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            if (a.applet_id == applet_module.APPLET_PROFILE_SELECT) {
                const size = storage.storages[slot].size;
                if (size == 0xA0 or size == 0x98) {
                    const enabled: [1]u8 = .{1};
                    _ = storage.write(slot, 0x90 + 1, &enabled);
                    _ = storage.write(slot, 0x90 + 4, &enabled);
                }
            }
            broker.in_data.push(slot);
        },
        101 => {
            var slot: u32 = 0;
            const result = broker.out_data.pop(&slot);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            if (a.caller_applet != NONE) {
                const caller = applet_module.get(a.caller_applet);
                const focus_state_changed = caller.lifecycle_manager.update_requested_focus_state();
                const is_front_app = a.frontend_kind != frontend.KIND_NONE and caller.lifecycle_manager.is_application;
                if (focus_state_changed) {
                    caller.lifecycle_manager.signal_system_event_if_needed();
                } else if (is_front_app) {
                    caller.lifecycle_manager.request_focus_state_changed_notification();
                }
            }
            if (a.applet_id == applet_module.APPLET_PROFILE_SELECT and storage.storages[slot].size == 0x18) {
                var return_arg: [0x18]u8 = @splat(0);
                _ = storage.read(slot, 0, &return_arg);
                var valid = false;
                for (8..24) |i| {
                    if (return_arg[i] != 0) {
                        valid = true;
                    }
                }
                if (!valid) {
                    for (0..8) |i| {
                        return_arg[i] = 0;
                    }
                    return_arg[8] = @truncate(applet_module.DEFAULT_USER_UUID_LOW);
                    _ = storage.write(slot, 0, &return_arg);
                }
            }
            open_storage(ctx, slot);
            storage.unref(slot);
        },
        103 => {
            const slot = if (input_storage(ctx, 0)) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            broker.interactive_in_data.push(slot);
            if (a.frontend_kind != frontend.KIND_NONE) {
                frontend.execute_interactive(index);
                frontend.execute(index);
            }
        },
        104 => {
            var slot: u32 = 0;
            const result = broker.interactive_out_data.pop(&slot);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            open_storage(ctx, slot);
            storage.unref(slot);
        },
        105 => out_event(ctx, &broker.out_data.event),
        106 => out_event(ctx, &broker.interactive_out_data.event),
        120 => {
            ctx.response.push32(a.applet_id);
            ctx.response.push32(a.library_applet_mode);
        },
        160 => ctx.response.push64(0xdeadbeef),
        170 => out_event(ctx, &a.unknown_event),
        else => services.unhandled(ctx),
    }
}

pub fn am_storage(ctx: *Ctx) void {
    const slot = ctx.data;
    switch (ctx.request.command) {
        0 => {
            if (storage.storages[slot].kind == storage.KIND_HANDLE) {
                ctx.response.result = storage.RESULT_INVALID_STORAGE_TYPE;
                return;
            }
            open_storage_transfer(ctx, slot);
        },
        1 => {
            if (storage.storages[slot].kind != storage.KIND_HANDLE) {
                ctx.response.result = storage.RESULT_INVALID_STORAGE_TYPE;
                return;
            }
            open_transfer_accessor(ctx, slot);
        },
        else => services.unhandled(ctx),
    }
}

pub fn am_accessor(ctx: *Ctx) void {
    const slot = ctx.data;
    switch (ctx.request.command) {
        0 => ctx.response.push64(@bitCast(storage.storages[slot].size)),
        10 => {
            const offset: i64 = @bitCast(in_u64(ctx, 0));
            const source = if (in_buffer(ctx)) |found| found else {
                ctx.response.result = storage.write(slot, offset, &.{});
                return;
            };
            var bytes: [0x10000]u8 = undefined;
            const length: usize = @intCast(@min(source.size, bytes.len));
            _ = kernel.memory.read_bytes(source.address, bytes[0..length]);
            ctx.response.result = storage.write(slot, offset, bytes[0..length]);
        },
        11 => {
            const offset: i64 = @bitCast(in_u64(ctx, 0));
            const target = if (out_buffer(ctx)) |found| found else {
                return;
            };
            var bytes: [0x10000]u8 = undefined;
            const length: usize = @intCast(@min(target.size, bytes.len));
            const result = storage.read(slot, offset, bytes[0..length]);
            if (result != 0) {
                ctx.response.result = result;
                return;
            }
            _ = kernel.memory.write_bytes(target.address, bytes[0..length]);
        },
        else => services.unhandled(ctx),
    }
}

pub fn am_transfer_accessor(ctx: *Ctx) void {
    const slot = ctx.data;
    switch (ctx.request.command) {
        0 => ctx.response.push64(@bitCast(storage.storages[slot].size)),
        1 => {
            ctx.response.push64(@bitCast(storage.storages[slot].size));
            const handle = storage.get_handle(slot);
            if (handle == 0) {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            }
            ctx.response.add_copy(handle);
        },
        else => services.unhandled(ctx),
    }
}

pub fn lock_accessor(ctx: *Ctx) void {
    const slot = ctx.data;
    if (slot >= MAX_LOCKS or !locks[slot].used) {
        ctx.response.result = storage.RESULT_UNKNOWN;
        return;
    }
    const lock = &locks[slot];
    switch (ctx.request.command) {
        1 => {
            if (lock.locked) {
                push_bool(ctx, false);
            } else {
                lock.locked = true;
                push_bool(ctx, true);
            }
            if (in_bool(ctx, 0)) {
                out_event(ctx, &lock.event);
            }
        },
        2 => {
            lock.locked = false;
            lock.event.signal();
        },
        3 => out_event(ctx, &lock.event),
        4 => push_bool(ctx, lock.locked),
        else => services.unhandled(ctx),
    }
}

pub fn application_functions(ctx: *Ctx) void {
    const index = applet_of(ctx);
    const a = applet_module.get(index);
    switch (ctx.request.command) {
        1 => {
            const kind = in_u32(ctx, 0);
            const channel = if (kind == 1) &a.user_channel_launch_parameter else &a.preselected_user_launch_parameter;
            if (channel.count == 0) {
                ctx.response.result = storage.RESULT_NO_DATA_IN_CHANNEL;
                return;
            }
            const slot = channel.pop_back();
            open_storage(ctx, slot);
            storage.unref(slot);
        },
        12 => {
            applet_module.process_terminate(index);
        },
        20 => ctx.response.push64(0),
        21 => ctx.response.push64(services.LANGUAGE_CODE),
        22 => {
            a.terminate_result = in_u32(ctx, 0);
            services.terminate_result = a.terminate_result;
        },
        23 => {
            const text = "1.0.0";
            var buffer: [16]u8 = @splat(0);
            for (0..text.len) |i| {
                buffer[i] = text[i];
            }
            ctx.response.push_bytes(&buffer);
        },
        25 => ctx.response.push64(0),
        26 => {
            ctx.response.push64(0);
            ctx.response.push64(0);
        },
        27 => {
            ctx.response.push32(1);
            ctx.response.push32(0);
            ctx.response.push64(0);
        },
        28 => {
            ctx.response.push64(0xFFFFFFF);
            ctx.response.push64(0xFFFFFFF);
        },
        29 => {
            ctx.response.push32(0);
            ctx.response.push32(0);
            ctx.response.push64(0);
        },
        30 => {
            a.home_button_long_pressed_blocked = true;
            a.home_button_short_pressed_blocked = true;
        },
        31 => {
            a.home_button_long_pressed_blocked = false;
            a.home_button_short_pressed_blocked = false;
        },
        32 => {
            a.home_button_long_pressed_blocked = true;
            a.home_button_short_pressed_blocked = true;
            a.home_button_double_click_enabled = true;
        },
        33 => {
            a.home_button_long_pressed_blocked = false;
            a.home_button_short_pressed_blocked = false;
            a.home_button_double_click_enabled = false;
        },
        40 => push_bool(ctx, true),
        50 => {
            ctx.response.push64(0x1234567812345678);
            ctx.response.push64(0x8765432187654321);
        },
        60 => a.media_playback_state = in_bool(ctx, 0),
        65 => push_bool(ctx, a.game_play_recording_supported),
        66 => {},
        67 => a.game_play_recording_state = in_u32(ctx, 0),
        90 => a.application_crash_report_enabled = in_bool(ctx, 0),
        100, 101, 102 => {},
        110, 111 => ctx.response.push32(0),
        120 => {
            applet_module.process_terminate(index);
        },
        121 => a.user_channel_launch_parameter.clear(),
        122 => {
            const slot = if (input_storage(ctx, 0)) |found| found else {
                ctx.response.result = storage.RESULT_UNKNOWN;
                return;
            };
            a.user_channel_launch_parameter.push_back(slot);
        },
        123 => ctx.response.push32(@bitCast(a.previous_program_index)),
        130 => out_event(ctx, &a.gpu_error_detected_event),
        140 => out_event(ctx, &a.friend_invitation_storage_channel_event),
        141 => {
            if (a.friend_invitation_storage_channel.count == 0) {
                ctx.response.result = storage.RESULT_NO_DATA_IN_CHANNEL;
                return;
            }
            const slot = a.friend_invitation_storage_channel.pop_back();
            open_storage(ctx, slot);
            storage.unref(slot);
        },
        150 => out_event(ctx, &a.notification_storage_channel_event),
        160 => out_event(ctx, &a.health_warning_disappeared_system_event),
        210 => out_event(ctx, &a.unknown_event),
        330 => ctx.response.push32(0),
        1001 => a.jit_service_launched = true,
        else => services.unhandled(ctx),
    }
}
