const kernel = @import("kernel.zig");
const vi = @import("vi.zig");
const storage = @import("am_storage.zig");
const lifecycle = @import("am_lifecycle.zig");
const frontend = @import("am_frontend.zig");
const acc = @import("acc.zig");
const Event = @import("service_event.zig").Event;

pub const APPLET_NONE: u32 = 0x00;
pub const APPLET_APPLICATION: u32 = 0x01;
pub const APPLET_OVERLAY_DISPLAY: u32 = 0x02;
pub const APPLET_QLAUNCH: u32 = 0x03;
pub const APPLET_STARTER: u32 = 0x04;
pub const APPLET_AUTH: u32 = 0x0A;
pub const APPLET_CABINET: u32 = 0x0B;
pub const APPLET_CONTROLLER: u32 = 0x0C;
pub const APPLET_DATA_ERASE: u32 = 0x0D;
pub const APPLET_ERROR: u32 = 0x0E;
pub const APPLET_NET_CONNECT: u32 = 0x0F;
pub const APPLET_PROFILE_SELECT: u32 = 0x10;
pub const APPLET_SOFTWARE_KEYBOARD: u32 = 0x11;
pub const APPLET_MII_EDIT: u32 = 0x12;
pub const APPLET_WEB: u32 = 0x13;
pub const APPLET_SHOP: u32 = 0x14;
pub const APPLET_PHOTO_VIEWER: u32 = 0x15;
pub const APPLET_SETTINGS: u32 = 0x16;
pub const APPLET_OFFLINE_WEB: u32 = 0x17;
pub const APPLET_LOGIN_SHARE: u32 = 0x18;
pub const APPLET_WEB_AUTH: u32 = 0x19;
pub const APPLET_MY_PAGE: u32 = 0x1A;
pub const APPLET_LHUB: u32 = 0x35;

pub const TYPE_APPLICATION: u32 = 0;
pub const TYPE_LIBRARY_APPLET: u32 = 1;
pub const TYPE_OVERLAY_APPLET: u32 = 2;
pub const TYPE_SYSTEM_APPLET: u32 = 3;

pub const MODE_ALL_FOREGROUND: u32 = 0;
pub const MODE_PARTIAL_FOREGROUND: u32 = 1;
pub const MODE_NO_UI: u32 = 2;
pub const MODE_PARTIAL_FOREGROUND_INDIRECT_DISPLAY: u32 = 3;
pub const MODE_ALL_FOREGROUND_INITIALLY_HIDDEN: u32 = 4;

pub const Z_BACKGROUND: i32 = 0;
pub const Z_FOREGROUND: i32 = 1;
pub const Z_FOREGROUND_VISIBLE: i32 = 2;
pub const Z_OVERLAY: i32 = 3;

pub const LAYER_STACK_DEFAULT: u32 = 1 << 0;
pub const LAYER_STACK_SCREENSHOT: u32 = 1 << 1;
pub const LAYER_STACK_RECORDING: u32 = 1 << 2;
pub const LAYER_STACK_LAST_FRAME: u32 = 1 << 3;
pub const LAYER_STACK_APPLICATION_FOR_DEBUG: u32 = 1 << 4;

pub const QLAUNCH_PROGRAM_ID: u64 = 0x0100000000001000;
pub const APPLICATION_PROCESS_ID: u64 = 0x51;

pub const MAX_APPLETS: usize = 16;
pub const MAX_CHILDREN: usize = 8;
pub const MAX_CHANNEL: usize = 8;
pub const MAX_MANAGED_LAYERS: usize = 8;
pub const MAX_CONTEXT_STACK: usize = 8;

pub const NONE: u32 = 0xFFFFFFFF;
pub const RESULT_VI_OPERATION_FAILED: u32 = 114 | (1 << 9);
pub const RESULT_VI_PERMISSION_DENIED: u32 = 114 | (5 << 9);

pub const List = struct {
    items: [MAX_CHANNEL]u32 = @splat(0),
    count: usize = 0,

    pub fn push_back(self: *List, slot: u32) void {
        if (self.count < MAX_CHANNEL) {
            storage.ref(slot);
            self.items[self.count] = slot;
            self.count = self.count + 1;
        }
    }

    pub fn pop_back(self: *List) u32 {
        self.count = self.count - 1;
        return self.items[self.count];
    }

    pub fn clear(self: *List) void {
        for (0..self.count) |i| {
            storage.unref(self.items[i]);
        }
        self.count = 0;
    }
};

pub const Applet = struct {
    used: bool = false,
    lifecycle_manager: lifecycle.LifecycleManager = .{},
    is_dummy_process: bool = true,
    is_process_running: bool = false,
    applet_id: u32 = 0,
    aruid: u64 = 0,
    launch_reason_flag: u8 = 0,
    applet_type: u32 = 0,
    program_id: u64 = 0,
    library_applet_mode: u32 = 0,
    previous_program_index: i32 = -1,
    previous_screenshot_permission: u32 = 1,
    screen_shot_identity_applet_id: u32 = 0,
    screen_shot_identity_application_id: u64 = 0,
    layer_visible: bool = true,
    layer_blending: bool = false,
    layer_sharing_enabled: bool = false,
    layer_shared_buffer_id: u64 = 0,
    layer_shared_layer_id: u64 = 0,
    layer_managed: [MAX_MANAGED_LAYERS]u64 = @splat(0),
    layer_managed_count: usize = 0,
    layer_initialized: bool = false,
    terminate_result: u32 = 0,
    display_logical_width: i32 = 0,
    display_logical_height: i32 = 0,
    display_magnification: [4]f32 = .{ 0, 0, 1, 1 },
    home_button_double_click_enabled: bool = false,
    home_button_short_pressed_blocked: bool = false,
    home_button_long_pressed_blocked: bool = false,
    vr_mode_curtain_required: bool = false,
    sleep_required_by_high_temperature: bool = false,
    sleep_required_by_low_battery: bool = false,
    cpu_boost_request_priority: i32 = -1,
    handling_capture_button_short_pressed_message_enabled_for_applet: bool = false,
    handling_capture_button_long_pressed_message_enabled_for_applet: bool = false,
    application_core_usage_mode: u32 = 0,
    game_play_recording_supported: bool = false,
    media_playback_state: bool = false,
    game_play_recording_state: u32 = 0,
    jit_service_launched: bool = false,
    application_crash_report_enabled: bool = false,
    sleep_lock_enabled: bool = false,
    vr_mode_enabled: bool = false,
    vr_mode_enabled_3d: bool = false,
    lcd_backlight_off_enabled: bool = false,
    request_exit_to_library_applet_at_execute_next_program_enabled: bool = false,
    user_channel_launch_parameter: List = .{},
    preselected_user_launch_parameter: List = .{},
    friend_invitation_storage_channel: List = .{},
    context_stack: [MAX_CONTEXT_STACK]u32 = @splat(0),
    context_stack_count: usize = 0,
    caller_applet: u32 = NONE,
    caller_applet_broker: u32 = NONE,
    child_applets: [MAX_CHILDREN]u32 = @splat(NONE),
    child_count: usize = 0,
    is_completed: bool = false,
    reserved_applet: u32 = NONE,
    unwind_after_reserved: bool = false,
    is_winding: bool = false,
    exit_locked: bool = false,
    fatal_section_count: i32 = 0,
    album_image_orientation: u32 = 0,
    handles_request_to_display: bool = false,
    screenshot_permission: u32 = 0,
    idle_time_detection_extension: u32 = 0,
    auto_sleep_disabled: bool = false,
    suspended_ticks: u64 = 0,
    album_image_taken_notification_enabled: bool = false,
    record_volume_muted: bool = false,
    is_activity_runnable: bool = false,
    is_pad_interactible: bool = true,
    is_touch_interactible: bool = true,
    window_visible: bool = true,
    overlay_watching_short_home_button: bool = false,
    overlay_handling_touch_input: bool = false,
    overlay_event: Event = .{},
    gpu_error_detected_event: Event = .{},
    friend_invitation_storage_channel_event: Event = .{},
    notification_storage_channel_event: Event = .{},
    health_warning_disappeared_system_event: Event = .{},
    unknown_event: Event = .{},
    acquired_sleep_lock_event: Event = .{},
    pop_from_general_channel_event: Event = .{},
    library_applet_launchable_event: Event = .{},
    accumulated_suspended_tick_changed_event: Event = .{},
    sleep_lock_event: Event = .{},
    state_changed_event: Event = .{},
    frontend_kind: u32 = 0,
    frontend_initialized: bool = false,
    frontend_state: frontend.State = .{},
};

pub var applets: [MAX_APPLETS]Applet = @splat(.{});

pub var home_menu: u32 = NONE;
pub var application: u32 = NONE;
pub var overlay_display: u32 = NONE;
pub var foreground_requested_applet: u32 = NONE;
pub var home_menu_foreground_locked: bool = false;
pub var docked_mode: bool = true;
pub var exit_locked: bool = false;
pub var general_channel: List = .{};
pub var user_channel: List = .{};
pub var general_channel_event: Event = .{};
pub var updating: bool = false;
pub var update_again: bool = false;

pub fn applet_new(is_application: bool) ?u32 {
    for (0..MAX_APPLETS) |i| {
        if (!applets[i].used) {
            applets[i] = .{ .used = true };
            applets[i].lifecycle_manager = lifecycle.LifecycleManager.init(is_application);
            return @intCast(i);
        }
    }
    return null;
}

pub fn get(index: u32) *Applet {
    return &applets[index];
}

pub fn child_add(parent: u32, child: u32) void {
    const p = &applets[parent];
    if (p.child_count < MAX_CHILDREN) {
        p.child_applets[p.child_count] = child;
        p.child_count = p.child_count + 1;
    }
}

pub fn child_remove(parent: u32, child: u32) void {
    const p = &applets[parent];
    var write: usize = 0;
    for (0..p.child_count) |i| {
        if (p.child_applets[i] != child) {
            p.child_applets[write] = p.child_applets[i];
            write = write + 1;
        }
    }
    p.child_count = write;
}

pub fn process_terminate(index: u32) void {
    if (!applets[index].is_dummy_process) {
        _ = kernel.process.terminate(&kernel.kern, NONE);
        on_process_event();
    }
}

pub fn process_is_terminated(index: u32) bool {
    if (applets[index].is_dummy_process) {
        return false;
    }
    return kernel.process.state == 6;
}

pub fn process_suspend(index: u32, suspend_process: bool) void {
    if (!applets[index].is_dummy_process) {
        const activity: u32 = if (suspend_process) 1 else 0;
        _ = kernel.process.set_activity(&kernel.kern, activity);
    }
}

pub fn update_suspension_state(index: u32, force_message: bool) void {
    const a = &applets[index];
    a.lifecycle_manager.remove_force_resume_if_possible();
    const update_requested_focus_state = a.lifecycle_manager.update_requested_focus_state();
    const curr_activity_runnable = a.lifecycle_manager.is_runnable();
    const prev_activity_runnable = a.is_activity_runnable;
    const was_changed = curr_activity_runnable != prev_activity_runnable;
    if (was_changed) {
        if (curr_activity_runnable) {
            process_suspend(index, false);
        } else {
            process_suspend(index, true);
            a.lifecycle_manager.request_resume_notification();
        }
        a.is_activity_runnable = curr_activity_runnable;
    }
    if (a.lifecycle_manager.forced_suspend) {
        return;
    }
    if (update_requested_focus_state or was_changed or force_message) {
        a.lifecycle_manager.signal_system_event_if_needed();
    }
}

pub fn set_interactible(index: u32, pad_interactible: bool, touch_interactible: bool) void {
    const a = &applets[index];
    if (a.is_pad_interactible == pad_interactible and a.is_touch_interactible == touch_interactible) {
        return;
    }
    a.is_pad_interactible = pad_interactible;
    a.is_touch_interactible = touch_interactible;
}

pub fn on_process_terminated(index: u32) void {
    applets[index].is_completed = true;
    applets[index].state_changed_event.signal();
}

pub fn layer_stack_mask(index: u32) u32 {
    const a = &applets[index];
    if (a.applet_id == APPLET_APPLICATION) {
        return LAYER_STACK_DEFAULT | LAYER_STACK_SCREENSHOT | LAYER_STACK_RECORDING | LAYER_STACK_LAST_FRAME | LAYER_STACK_APPLICATION_FOR_DEBUG;
    }
    if (a.applet_id == APPLET_OVERLAY_DISPLAY or a.applet_id == APPLET_QLAUNCH) {
        return LAYER_STACK_DEFAULT;
    }
    if (a.library_applet_mode == MODE_ALL_FOREGROUND or a.library_applet_mode == MODE_ALL_FOREGROUND_INITIALLY_HIDDEN) {
        return LAYER_STACK_DEFAULT | LAYER_STACK_SCREENSHOT | LAYER_STACK_LAST_FRAME;
    }
    return LAYER_STACK_DEFAULT | LAYER_STACK_SCREENSHOT;
}

pub fn layer_initialize(index: u32) void {
    const a = &applets[index];
    a.layer_shared_buffer_id = 0;
    a.layer_shared_layer_id = 0;
    a.layer_sharing_enabled = false;
    a.layer_blending = a.library_applet_mode == MODE_PARTIAL_FOREGROUND or a.library_applet_mode == MODE_PARTIAL_FOREGROUND_INDIRECT_DISPLAY;
    a.layer_initialized = true;
}

pub fn layer_finalize(index: u32) void {
    const a = &applets[index];
    if (!a.layer_initialized) {
        return;
    }
    for (0..a.layer_managed_count) |i| {
        vi.layer_destroy(a.layer_managed[i]);
    }
    a.layer_managed_count = 0;
    if (a.layer_sharing_enabled) {
        vi.layer_destroy(a.layer_shared_layer_id);
        a.layer_sharing_enabled = false;
    }
    a.layer_initialized = false;
}

pub fn layer_create_managed(index: u32, out_layer_id: *u64) u32 {
    const a = &applets[index];
    if (!a.layer_initialized) {
        return RESULT_VI_OPERATION_FAILED;
    }
    const layer_id = vi.layer_create(layer_stack_mask(index));
    if (layer_id == 0) {
        return RESULT_VI_OPERATION_FAILED;
    }
    out_layer_id.* = layer_id;
    vi.layer_set_visibility(layer_id, a.layer_visible);
    if (a.applet_id != APPLET_APPLICATION) {
        vi.layer_set_blending(layer_id, a.layer_blending);
        if (a.applet_id == APPLET_OVERLAY_DISPLAY) {
            vi.layer_set_z_index(layer_id, Z_OVERLAY);
        } else {
            vi.layer_set_z_index(layer_id, Z_FOREGROUND);
        }
    }
    if (a.layer_managed_count < MAX_MANAGED_LAYERS) {
        a.layer_managed[a.layer_managed_count] = layer_id;
        a.layer_managed_count = a.layer_managed_count + 1;
    }
    return 0;
}

pub fn layer_is_system_buffer_sharing_enabled(index: u32) u32 {
    const a = &applets[index];
    if (a.layer_sharing_enabled) {
        return 0;
    }
    if (!a.layer_initialized) {
        return RESULT_VI_OPERATION_FAILED;
    }
    if (a.applet_id == APPLET_APPLICATION) {
        return RESULT_VI_PERMISSION_DENIED;
    }
    const layer_id = vi.layer_create(layer_stack_mask(index));
    if (layer_id == 0) {
        return RESULT_VI_OPERATION_FAILED;
    }
    a.layer_shared_buffer_id = layer_id;
    a.layer_shared_layer_id = layer_id;
    a.layer_sharing_enabled = true;
    vi.layer_set_visibility(layer_id, a.layer_visible);
    vi.layer_set_blending(layer_id, a.layer_blending);
    var initial_z: i32 = Z_FOREGROUND;
    if (a.applet_id == APPLET_OVERLAY_DISPLAY) {
        initial_z = Z_OVERLAY;
    }
    vi.layer_set_z_index(layer_id, initial_z);
    if (a.layer_managed_count < MAX_MANAGED_LAYERS) {
        a.layer_managed[a.layer_managed_count] = layer_id;
        a.layer_managed_count = a.layer_managed_count + 1;
    }
    return 0;
}

pub fn layer_set_window_visibility(index: u32, visible: bool) void {
    const a = &applets[index];
    if (a.layer_visible == visible) {
        return;
    }
    a.layer_visible = visible;
    if (a.layer_initialized) {
        if (a.layer_shared_layer_id != 0) {
            vi.layer_set_visibility(a.layer_shared_layer_id, visible);
        }
        for (0..a.layer_managed_count) |i| {
            vi.layer_set_visibility(a.layer_managed[i], visible);
        }
    }
}

pub fn layer_set_overlay_z_index(index: u32, z_index: i32) void {
    const a = &applets[index];
    if (!a.layer_initialized) {
        return;
    }
    if (a.layer_shared_layer_id != 0) {
        vi.layer_set_z_index(a.layer_shared_layer_id, z_index);
    }
    for (0..a.layer_managed_count) |i| {
        vi.layer_set_z_index(a.layer_managed[i], z_index);
    }
}

pub fn request_update() void {
    update();
}

fn is_overlay_open(index: u32) bool {
    return applets[index].window_visible and applets[index].overlay_watching_short_home_button;
}

fn does_overlay_take_input() bool {
    if (overlay_display == NONE) {
        return false;
    }
    return is_overlay_open(overlay_display);
}

fn terminate_children(index: u32) void {
    const a = &applets[index];
    const count = a.child_count;
    const copy: [MAX_CHILDREN]u32 = a.child_applets;
    for (0..count) |i| {
        const child = copy[i];
        process_terminate(child);
        applets[child].terminate_result = storage.RESULT_LIBRARY_APPLET_TERMINATED;
    }
}

fn lock_home_menu_into_foreground() bool {
    if (home_menu == NONE or !home_menu_foreground_locked) {
        home_menu_foreground_locked = false;
        return false;
    }
    terminate_children(home_menu);
    if (applets[home_menu].child_count == 0) {
        applets[home_menu].window_visible = true;
        foreground_requested_applet = home_menu;
        return false;
    }
    return true;
}

fn update_applet_state(index: u32, is_foreground: bool, overlay_takes_input: bool) void {
    if (index == NONE) {
        return;
    }
    const a = &applets[index];
    const inherited_foreground = a.is_process_running and is_foreground;
    const visible_state: u32 = if (inherited_foreground) lifecycle.ACTIVITY_FOREGROUND_VISIBLE else lifecycle.ACTIVITY_BACKGROUND_VISIBLE;
    const obscured_state: u32 = if (inherited_foreground) lifecycle.ACTIVITY_FOREGROUND_OBSCURED else lifecycle.ACTIVITY_BACKGROUND_OBSCURED;
    var has_obscuring_child_applets = false;
    for (0..a.child_count) |i| {
        const child = &applets[a.child_applets[i]];
        if (child.is_winding) {
            has_obscuring_child_applets = true;
        }
        const mode = child.library_applet_mode;
        if (child.is_process_running and child.window_visible and (mode == MODE_ALL_FOREGROUND or mode == MODE_ALL_FOREGROUND_INITIALLY_HIDDEN)) {
            has_obscuring_child_applets = true;
        }
    }
    const is_overlay = a.applet_id == APPLET_OVERLAY_DISPLAY;
    const should_be_visible = if (is_overlay) a.window_visible else (is_foreground and a.window_visible);
    layer_set_window_visibility(index, should_be_visible);
    const needs_hid_input = if (is_overlay) is_overlay_open(index) else (is_foreground and a.window_visible and !overlay_takes_input);
    set_interactible(index, needs_hid_input, needs_hid_input);
    const is_obscured = has_obscuring_child_applets or !a.window_visible;
    const state = a.lifecycle_manager.activity_state;
    if (is_obscured and state != obscured_state) {
        a.lifecycle_manager.activity_state = obscured_state;
        update_suspension_state(index, true);
    } else if (!is_obscured and state != visible_state) {
        a.lifecycle_manager.activity_state = visible_state;
        update_suspension_state(index, true);
    }
    var z_index: i32 = Z_BACKGROUND;
    if (is_overlay) {
        z_index = if (is_overlay_open(index)) Z_OVERLAY else Z_BACKGROUND;
    } else if (inherited_foreground) {
        z_index = if (is_obscured) Z_FOREGROUND else Z_FOREGROUND_VISIBLE;
    }
    layer_set_overlay_z_index(index, z_index);
    for (0..a.child_count) |i| {
        update_applet_state(a.child_applets[i], is_foreground, overlay_takes_input);
    }
}

fn prune_terminated_applets() void {
    var any = false;
    for (0..MAX_APPLETS) |i| {
        const index: u32 = @intCast(i);
        const a = &applets[i];
        if (!a.used or !is_tracked(index)) {
            continue;
        }
        any = true;
        if (!process_is_terminated(index)) {
            continue;
        }
        if (a.is_winding) {
            if (a.child_count != 0) {
                continue;
            }
            a.is_winding = false;
            a.unwind_after_reserved = false;
            a.reserved_applet = NONE;
        }
        if (a.child_count != 0) {
            terminate_children(index);
            continue;
        }
        if (a.caller_applet != NONE) {
            child_remove(a.caller_applet, index);
            a.caller_applet = NONE;
        }
        if (index == foreground_requested_applet) {
            foreground_requested_applet = NONE;
        }
        if (index == home_menu) {
            home_menu = NONE;
            foreground_requested_applet = application;
        }
        if (index == application) {
            application = NONE;
            foreground_requested_applet = home_menu;
            if (home_menu != NONE) {
                applets[home_menu].lifecycle_manager.push_unordered_message(lifecycle.MESSAGE_APPLICATION_EXITED);
            }
        }
        if (index == overlay_display) {
            overlay_display = NONE;
        }
        on_process_terminated(index);
        tracked[i] = false;
        request_update();
    }
    var remaining = false;
    for (0..MAX_APPLETS) |i| {
        if (tracked[i]) {
            remaining = true;
        }
    }
    if (!remaining and any) {
        kernel.exited = true;
    }
}

pub var tracked: [MAX_APPLETS]bool = @splat(false);

fn is_tracked(index: u32) bool {
    return tracked[index];
}

pub fn update() void {
    if (updating) {
        update_again = true;
        return;
    }
    updating = true;
    update_again = true;
    for (0..4) |_| {
        if (!update_again) {
            break;
        }
        update_again = false;
        prune_terminated_applets();
        if (!lock_home_menu_into_foreground()) {
            const overlay_takes_input = does_overlay_take_input();
            update_applet_state(overlay_display, true, overlay_takes_input);
            update_applet_state(home_menu, foreground_requested_applet == home_menu and home_menu != NONE, overlay_takes_input);
            update_applet_state(application, foreground_requested_applet == application and application != NONE, overlay_takes_input);
        }
    }
    updating = false;
}

pub fn on_process_event() void {
    for (0..MAX_APPLETS) |i| {
        if (applets[i].used and tracked[i] and !applets[i].is_dummy_process) {
            applets[i].is_process_running = kernel.process.state == 2 or kernel.process.state == 4;
        }
    }
    update();
}

pub fn track_applet(index: u32, is_application: bool) void {
    const a = &applets[index];
    if (a.applet_id == APPLET_QLAUNCH) {
        home_menu = index;
    } else if (a.applet_id == APPLET_OVERLAY_DISPLAY) {
        overlay_display = index;
    } else if (is_application) {
        application = index;
    }
    tracked[index] = true;
}

pub fn request_home_menu_to_get_foreground() void {
    foreground_requested_applet = home_menu;
    request_update();
}

pub fn request_application_to_get_foreground() void {
    foreground_requested_applet = application;
    request_update();
}

pub fn request_lock_home_menu_into_foreground() void {
    home_menu_foreground_locked = true;
    request_update();
}

pub fn request_unlock_home_menu_into_foreground() void {
    home_menu_foreground_locked = false;
    request_update();
}

pub fn request_applet_visibility_state(index: u32, visible: bool) void {
    applets[index].window_visible = visible;
    request_update();
}

pub fn on_operation_mode_changed() void {
    for (0..MAX_APPLETS) |i| {
        if (applets[i].used and tracked[i]) {
            applets[i].lifecycle_manager.on_operation_and_performance_mode_changed();
        }
    }
}

pub fn on_exit_requested() void {
    for (0..MAX_APPLETS) |i| {
        if (applets[i].used and tracked[i]) {
            applets[i].lifecycle_manager.request_exit();
        }
    }
}

pub fn by_aruid(aruid: u64) u32 {
    for (0..MAX_APPLETS) |i| {
        if (applets[i].used and tracked[i] and applets[i].aruid == aruid) {
            return @intCast(i);
        }
    }
    return NONE;
}

pub fn main_applet() u32 {
    return application;
}

pub fn start_application(program_id: u64, previous_program_index: i32) void {
    applets = @splat(.{});
    tracked = @splat(false);
    home_menu = NONE;
    application = NONE;
    overlay_display = NONE;
    foreground_requested_applet = NONE;
    const index = if (applet_new(true)) |found| found else @panic("am applet error");
    const a = &applets[index];
    a.is_dummy_process = false;
    a.aruid = APPLICATION_PROCESS_ID;
    a.program_id = program_id;
    a.applet_id = APPLET_APPLICATION;
    a.applet_type = TYPE_APPLICATION;
    a.previous_program_index = previous_program_index;
    var bytes: [0x88]u8 = @splat(0);
    bytes[0] = 0xCA;
    bytes[1] = 0x97;
    bytes[2] = 0x94;
    bytes[3] = 0xC7;
    bytes[4] = 1;
    const user = acc.first_user();
    for (0..8) |k| {
        bytes[8 + k] = @truncate(user.low >> @as(u6, @intCast(k * 8)));
        bytes[16 + k] = @truncate(user.high >> @as(u6, @intCast(k * 8)));
    }
    if (storage.create_from(&bytes)) |slot| {
        a.preselected_user_launch_parameter.push_back(slot);
        storage.unref(slot);
    }
    a.lifecycle_manager.set_focus_state(lifecycle.FOCUS_IN);
    track_applet(index, true);
    request_application_to_get_foreground();
    a.is_process_running = true;
    update();
}
