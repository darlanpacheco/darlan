const Event = @import("service_event.zig").Event;

pub const FOCUS_IN: u8 = 1;
pub const FOCUS_NOT_IN: u8 = 2;
pub const FOCUS_BACKGROUND: u8 = 3;

pub const ACTIVITY_FOREGROUND_VISIBLE: u32 = 0;
pub const ACTIVITY_FOREGROUND_OBSCURED: u32 = 1;
pub const ACTIVITY_BACKGROUND_VISIBLE: u32 = 2;
pub const ACTIVITY_BACKGROUND_OBSCURED: u32 = 3;

pub const HANDLING_ALWAYS_SUSPEND: u32 = 0;
pub const HANDLING_SUSPEND_HOME_SLEEP: u32 = 1;
pub const HANDLING_NO_SUSPEND: u32 = 2;

pub const SUSPEND_NO_OVERRIDE: u32 = 0;
pub const SUSPEND_FORCE_RESUME: u32 = 1;
pub const SUSPEND_FORCE_SUSPEND: u32 = 2;

pub const MESSAGE_NONE: u32 = 0;
pub const MESSAGE_CHANGE_INTO_FOREGROUND: u32 = 1;
pub const MESSAGE_CHANGE_INTO_BACKGROUND: u32 = 2;
pub const MESSAGE_EXIT: u32 = 4;
pub const MESSAGE_APPLICATION_EXITED: u32 = 6;
pub const MESSAGE_FOCUS_STATE_CHANGED: u32 = 15;
pub const MESSAGE_RESUME: u32 = 16;
pub const MESSAGE_DETECT_SHORT_PRESSING_HOME_BUTTON: u32 = 20;
pub const MESSAGE_DETECT_LONG_PRESSING_HOME_BUTTON: u32 = 21;
pub const MESSAGE_REQUEST_TO_PREPARE_SLEEP: u32 = 25;
pub const MESSAGE_SLEEP_REQUIRED_BY_HIGH_TEMPERATURE: u32 = 27;
pub const MESSAGE_SLEEP_REQUIRED_BY_LOW_BATTERY: u32 = 28;
pub const MESSAGE_AUTO_POWER_DOWN: u32 = 29;
pub const MESSAGE_OPERATION_MODE_CHANGED: u32 = 30;
pub const MESSAGE_PERFORMANCE_MODE_CHANGED: u32 = 31;
pub const MESSAGE_SD_CARD_REMOVED: u32 = 33;
pub const MESSAGE_REQUEST_TO_DISPLAY: u32 = 51;
pub const MESSAGE_DETECT_SHORT_PRESSING_CAPTURE_BUTTON: u32 = 90;
pub const MESSAGE_DETECT_LONG_PRESSING_CAPTURE_BUTTON: u32 = 91;
pub const MESSAGE_ALBUM_SCREEN_SHOT_TAKEN: u32 = 92;
pub const MESSAGE_ALBUM_RECORDING_SAVED: u32 = 93;
pub const MESSAGE_STARTUP_LOGO_DISAPPEARED: u32 = 95;

const UNORDERED_CAPACITY: usize = 64;

pub const LifecycleManager = struct {
    system_event: Event = .{},
    operation_mode_changed_system_event: Event = .{},
    hdcp_state_changed_event: Event = .{},
    unordered: [UNORDERED_CAPACITY]u32 = @splat(0),
    unordered_head: usize = 0,
    unordered_count: usize = 0,
    is_application: bool = false,
    focus_state_changed_notification_enabled: bool = true,
    operation_mode_changed_notification_enabled: bool = true,
    hdcp_state_changed_notification_enabled: bool = true,
    performance_mode_changed_notification_enabled: bool = true,
    resume_notification_enabled: bool = false,
    requested_request_to_display_state: bool = false,
    acknowledged_request_to_display_state: bool = false,
    has_resume: bool = false,
    has_focus_state_changed: bool = true,
    has_album_recording_saved: bool = false,
    has_album_screen_shot_taken: bool = false,
    has_auto_power_down: bool = false,
    has_sleep_required_by_low_battery: bool = false,
    has_sleep_required_by_high_temperature: bool = false,
    has_sd_card_removed: bool = false,
    has_performance_mode_changed: bool = false,
    has_operation_mode_changed: bool = false,
    has_requested_request_to_prepare_sleep: bool = false,
    has_acknowledged_request_to_prepare_sleep: bool = false,
    has_requested_exit: bool = false,
    has_acknowledged_exit: bool = false,
    applet_message_available: bool = false,
    forced_suspend: bool = false,
    focus_handling_mode: u32 = HANDLING_SUSPEND_HOME_SLEEP,
    activity_state: u32 = ACTIVITY_FOREGROUND_VISIBLE,
    suspend_mode: u32 = SUSPEND_NO_OVERRIDE,
    requested_focus_state: u8 = 0,
    acknowledged_focus_state: u8 = 0,

    pub fn init(is_application: bool) LifecycleManager {
        return .{ .is_application = is_application };
    }

    pub fn get_and_clear_focus_state(self: *LifecycleManager) u8 {
        self.acknowledged_focus_state = self.requested_focus_state;
        return self.acknowledged_focus_state;
    }

    pub fn set_focus_state(self: *LifecycleManager, state: u8) void {
        if (self.requested_focus_state != state) {
            self.has_focus_state_changed = true;
        }
        self.requested_focus_state = state;
        self.signal_system_event_if_needed();
    }

    pub fn request_exit(self: *LifecycleManager) void {
        self.has_requested_exit = true;
        self.signal_system_event_if_needed();
    }

    pub fn request_resume_notification(self: *LifecycleManager) void {
        if (self.resume_notification_enabled) {
            self.has_resume = true;
        }
    }

    pub fn request_focus_state_changed_notification(self: *LifecycleManager) void {
        if (self.focus_state_changed_notification_enabled) {
            self.has_focus_state_changed = true;
            self.signal_system_event_if_needed();
        }
    }

    pub fn on_operation_and_performance_mode_changed(self: *LifecycleManager) void {
        if (self.operation_mode_changed_notification_enabled) {
            self.has_operation_mode_changed = true;
        }
        if (self.performance_mode_changed_notification_enabled) {
            self.has_performance_mode_changed = true;
        }
        self.operation_mode_changed_system_event.signal();
        self.signal_system_event_if_needed();
    }

    pub fn set_focus_state_changed_notification_enabled(self: *LifecycleManager, enabled: bool) void {
        self.focus_state_changed_notification_enabled = enabled;
        self.signal_system_event_if_needed();
    }

    pub fn set_operation_mode_changed_notification_enabled(self: *LifecycleManager, enabled: bool) void {
        self.operation_mode_changed_notification_enabled = enabled;
        self.signal_system_event_if_needed();
    }

    pub fn set_performance_mode_changed_notification_enabled(self: *LifecycleManager, enabled: bool) void {
        self.performance_mode_changed_notification_enabled = enabled;
        self.signal_system_event_if_needed();
    }

    pub fn set_focus_handling_mode(self: *LifecycleManager, suspend_mode: bool) void {
        if (self.focus_handling_mode == HANDLING_NO_SUSPEND) {
            if (suspend_mode) {
                self.focus_handling_mode = HANDLING_SUSPEND_HOME_SLEEP;
            }
        } else if (!suspend_mode) {
            self.focus_handling_mode = HANDLING_NO_SUSPEND;
        }
    }

    pub fn set_out_of_focus_suspending_enabled(self: *LifecycleManager, enabled: bool) void {
        if (self.focus_handling_mode == HANDLING_ALWAYS_SUSPEND) {
            if (!enabled) {
                self.focus_handling_mode = HANDLING_SUSPEND_HOME_SLEEP;
            }
        } else if (enabled) {
            self.focus_handling_mode = HANDLING_ALWAYS_SUSPEND;
        }
    }

    pub fn remove_force_resume_if_possible(self: *LifecycleManager) void {
        if (self.suspend_mode != SUSPEND_FORCE_RESUME) {
            return;
        }
        if (self.activity_state == ACTIVITY_FOREGROUND_VISIBLE or self.activity_state == ACTIVITY_FOREGROUND_OBSCURED) {
            self.suspend_mode = SUSPEND_NO_OVERRIDE;
            return;
        }
        if (self.focus_handling_mode == HANDLING_NO_SUSPEND) {
            if (!self.is_application) {
                self.suspend_mode = SUSPEND_NO_OVERRIDE;
            }
        } else {
            self.suspend_mode = SUSPEND_NO_OVERRIDE;
        }
    }

    pub fn is_runnable(self: *const LifecycleManager) bool {
        if (self.forced_suspend) {
            return false;
        }
        if (self.suspend_mode == SUSPEND_FORCE_RESUME) {
            return self.has_requested_exit;
        }
        if (self.suspend_mode == SUSPEND_FORCE_SUSPEND) {
            return false;
        }
        if (self.has_requested_exit) {
            return true;
        }
        if (self.activity_state == ACTIVITY_FOREGROUND_VISIBLE) {
            return true;
        }
        if (self.activity_state == ACTIVITY_FOREGROUND_OBSCURED) {
            return self.focus_handling_mode != HANDLING_ALWAYS_SUSPEND;
        }
        return self.focus_handling_mode == HANDLING_NO_SUSPEND;
    }

    fn focus_state_while_foreground_obscured(self: *const LifecycleManager) u8 {
        if (self.focus_handling_mode == HANDLING_ALWAYS_SUSPEND) {
            return FOCUS_IN;
        }
        return FOCUS_NOT_IN;
    }

    fn focus_state_while_background(self: *const LifecycleManager, is_obscured: bool) u8 {
        if (self.focus_handling_mode == HANDLING_ALWAYS_SUSPEND) {
            return FOCUS_IN;
        }
        if (self.focus_handling_mode == HANDLING_SUSPEND_HOME_SLEEP) {
            return if (is_obscured) FOCUS_NOT_IN else FOCUS_IN;
        }
        return if (self.is_application) FOCUS_BACKGROUND else FOCUS_NOT_IN;
    }

    pub fn update_requested_focus_state(self: *LifecycleManager) bool {
        var new_state: u8 = 0;
        if (self.suspend_mode == SUSPEND_NO_OVERRIDE) {
            if (self.activity_state == ACTIVITY_FOREGROUND_VISIBLE) {
                new_state = FOCUS_IN;
            } else if (self.activity_state == ACTIVITY_FOREGROUND_OBSCURED) {
                new_state = self.focus_state_while_foreground_obscured();
            } else if (self.activity_state == ACTIVITY_BACKGROUND_VISIBLE) {
                new_state = self.focus_state_while_background(false);
            } else {
                new_state = self.focus_state_while_background(true);
            }
        } else {
            new_state = self.focus_state_while_background(false);
        }
        if (new_state != self.requested_focus_state) {
            self.requested_focus_state = new_state;
            if (self.is_application) {
                self.has_focus_state_changed = true;
            }
            return true;
        }
        return false;
    }

    fn should_signal_system_event(self: *const LifecycleManager) bool {
        if (self.focus_state_changed_notification_enabled) {
            if (!self.is_application) {
                if (self.requested_focus_state != self.acknowledged_focus_state) {
                    return true;
                }
            } else if (self.has_focus_state_changed) {
                return true;
            }
        }
        return self.unordered_count != 0 or self.has_resume or
            (self.has_requested_exit != self.has_acknowledged_exit) or
            (self.has_requested_request_to_prepare_sleep != self.has_acknowledged_request_to_prepare_sleep) or
            self.has_operation_mode_changed or self.has_performance_mode_changed or
            self.has_sd_card_removed or self.has_sleep_required_by_high_temperature or
            self.has_sleep_required_by_low_battery or self.has_auto_power_down or
            (self.requested_request_to_display_state != self.acknowledged_request_to_display_state) or
            self.has_album_screen_shot_taken or self.has_album_recording_saved;
    }

    pub fn signal_system_event_if_needed(self: *LifecycleManager) void {
        const available = self.applet_message_available;
        if (available != self.should_signal_system_event()) {
            if (!available) {
                self.system_event.signal();
                self.applet_message_available = true;
            } else {
                self.system_event.clear();
                self.applet_message_available = false;
            }
        }
    }

    pub fn push_unordered_message(self: *LifecycleManager, message: u32) void {
        if (self.unordered_count < UNORDERED_CAPACITY) {
            self.unordered[(self.unordered_head + self.unordered_count) % UNORDERED_CAPACITY] = message;
            self.unordered_count = self.unordered_count + 1;
        }
        self.signal_system_event_if_needed();
    }

    fn pop_message_in_order_of_priority(self: *LifecycleManager) u32 {
        if (self.has_resume) {
            self.has_resume = false;
            return MESSAGE_RESUME;
        }
        if (self.has_acknowledged_exit != self.has_requested_exit) {
            self.has_acknowledged_exit = self.has_requested_exit;
            return MESSAGE_EXIT;
        }
        if (self.focus_state_changed_notification_enabled) {
            if (!self.is_application) {
                if (self.requested_focus_state != self.acknowledged_focus_state) {
                    self.acknowledged_focus_state = self.requested_focus_state;
                    if (self.requested_focus_state == FOCUS_IN) {
                        return MESSAGE_CHANGE_INTO_FOREGROUND;
                    }
                    if (self.requested_focus_state == FOCUS_NOT_IN) {
                        return MESSAGE_CHANGE_INTO_BACKGROUND;
                    }
                    @panic("applet focus state error");
                }
            } else if (self.has_focus_state_changed) {
                self.has_focus_state_changed = false;
                return MESSAGE_FOCUS_STATE_CHANGED;
            }
        }
        if (self.has_requested_request_to_prepare_sleep != self.has_acknowledged_request_to_prepare_sleep) {
            self.has_acknowledged_request_to_prepare_sleep = true;
            return MESSAGE_REQUEST_TO_PREPARE_SLEEP;
        }
        if (self.requested_request_to_display_state != self.acknowledged_request_to_display_state) {
            self.acknowledged_request_to_display_state = self.requested_request_to_display_state;
            return MESSAGE_REQUEST_TO_DISPLAY;
        }
        if (self.has_operation_mode_changed) {
            self.has_operation_mode_changed = false;
            return MESSAGE_OPERATION_MODE_CHANGED;
        }
        if (self.has_performance_mode_changed) {
            self.has_performance_mode_changed = false;
            return MESSAGE_PERFORMANCE_MODE_CHANGED;
        }
        if (self.has_sd_card_removed) {
            self.has_sd_card_removed = false;
            return MESSAGE_SD_CARD_REMOVED;
        }
        if (self.has_sleep_required_by_high_temperature) {
            self.has_sleep_required_by_high_temperature = false;
            return MESSAGE_SLEEP_REQUIRED_BY_HIGH_TEMPERATURE;
        }
        if (self.has_sleep_required_by_low_battery) {
            self.has_sleep_required_by_low_battery = false;
            return MESSAGE_SLEEP_REQUIRED_BY_LOW_BATTERY;
        }
        if (self.has_auto_power_down) {
            self.has_auto_power_down = false;
            return MESSAGE_AUTO_POWER_DOWN;
        }
        if (self.has_album_screen_shot_taken) {
            self.has_album_screen_shot_taken = false;
            return MESSAGE_ALBUM_SCREEN_SHOT_TAKEN;
        }
        if (self.has_album_recording_saved) {
            self.has_album_recording_saved = false;
            return MESSAGE_ALBUM_RECORDING_SAVED;
        }
        if (self.unordered_count != 0) {
            const message = self.unordered[self.unordered_head];
            self.unordered_head = (self.unordered_head + 1) % UNORDERED_CAPACITY;
            self.unordered_count = self.unordered_count - 1;
            return message;
        }
        return MESSAGE_NONE;
    }

    pub fn pop_message(self: *LifecycleManager, out_message: *u32) bool {
        const message = self.pop_message_in_order_of_priority();
        self.signal_system_event_if_needed();
        out_message.* = message;
        return message != MESSAGE_NONE;
    }

    pub fn reset_for_relaunch(self: *LifecycleManager) void {
        self.unordered_count = 0;
        self.unordered_head = 0;
        self.activity_state = ACTIVITY_BACKGROUND_VISIBLE;
        self.requested_focus_state = 0;
        self.acknowledged_focus_state = 0;
        self.has_focus_state_changed = true;
        self.suspend_mode = SUSPEND_NO_OVERRIDE;
        self.forced_suspend = false;
    }
};
