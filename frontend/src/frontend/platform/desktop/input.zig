const std = @import("std");
const api = @import("platform");
const glfw = api.global.glfw;
const repeat = @import("repeat");

pub const JOYPAD_B: u5 = 0;
pub const JOYPAD_Y: u5 = 1;
pub const JOYPAD_SELECT: u5 = 2;
pub const JOYPAD_START: u5 = 3;
pub const JOYPAD_UP: u5 = 4;
pub const JOYPAD_DOWN: u5 = 5;
pub const JOYPAD_LEFT: u5 = 6;
pub const JOYPAD_RIGHT: u5 = 7;
pub const JOYPAD_A: u5 = 8;
pub const JOYPAD_X: u5 = 9;
pub const JOYPAD_L: u5 = 10;
pub const JOYPAD_R: u5 = 11;
pub const JOYPAD_L2: u5 = 12;
pub const JOYPAD_R2: u5 = 13;
pub const JOYPAD_L3: u5 = 14;
pub const JOYPAD_R3: u5 = 15;

const Button = struct { name: []const u8, key: []const u8, pad: []const u8 };

const buttons_table = [16]Button{
    .{ .name = "B", .key = "Z", .pad = "A" },
    .{ .name = "Y", .key = "A", .pad = "X" },
    .{ .name = "SELECT", .key = "RIGHT-SHIFT", .pad = "BACK" },
    .{ .name = "START", .key = "ENTER", .pad = "START" },
    .{ .name = "UP", .key = "UP", .pad = "UP" },
    .{ .name = "DOWN", .key = "DOWN", .pad = "DOWN" },
    .{ .name = "LEFT", .key = "LEFT", .pad = "LEFT" },
    .{ .name = "RIGHT", .key = "RIGHT", .pad = "RIGHT" },
    .{ .name = "A", .key = "X", .pad = "B" },
    .{ .name = "X", .key = "S", .pad = "Y" },
    .{ .name = "L", .key = "Q", .pad = "LB" },
    .{ .name = "R", .key = "W", .pad = "RB" },
    .{ .name = "L2", .key = "1", .pad = "LT" },
    .{ .name = "R2", .key = "2", .pad = "RT" },
    .{ .name = "L3", .key = "E", .pad = "L3" },
    .{ .name = "R3", .key = "D", .pad = "R3" },
};

const key_names = [_]struct { []const u8, i32 }{
    .{ "UP", glfw.GLFW_KEY_UP },
    .{ "DOWN", glfw.GLFW_KEY_DOWN },
    .{ "LEFT", glfw.GLFW_KEY_LEFT },
    .{ "RIGHT", glfw.GLFW_KEY_RIGHT },
    .{ "ENTER", glfw.GLFW_KEY_ENTER },
    .{ "SPACE", glfw.GLFW_KEY_SPACE },
    .{ "TAB", glfw.GLFW_KEY_TAB },
    .{ "BACKSPACE", glfw.GLFW_KEY_BACKSPACE },
    .{ "LEFT-SHIFT", glfw.GLFW_KEY_LEFT_SHIFT },
    .{ "RIGHT-SHIFT", glfw.GLFW_KEY_RIGHT_SHIFT },
    .{ "LEFT-CONTROL", glfw.GLFW_KEY_LEFT_CONTROL },
    .{ "RIGHT-CONTROL", glfw.GLFW_KEY_RIGHT_CONTROL },
    .{ "LEFT-ALT", glfw.GLFW_KEY_LEFT_ALT },
    .{ "RIGHT-ALT", glfw.GLFW_KEY_RIGHT_ALT },
};

const trigger_left: i32 = 100;
const trigger_right: i32 = 101;

const pad_names = [_]struct { []const u8, i32 }{
    .{ "A", glfw.GLFW_GAMEPAD_BUTTON_A },
    .{ "B", glfw.GLFW_GAMEPAD_BUTTON_B },
    .{ "X", glfw.GLFW_GAMEPAD_BUTTON_X },
    .{ "Y", glfw.GLFW_GAMEPAD_BUTTON_Y },
    .{ "LB", glfw.GLFW_GAMEPAD_BUTTON_LEFT_BUMPER },
    .{ "RB", glfw.GLFW_GAMEPAD_BUTTON_RIGHT_BUMPER },
    .{ "BACK", glfw.GLFW_GAMEPAD_BUTTON_BACK },
    .{ "START", glfw.GLFW_GAMEPAD_BUTTON_START },
    .{ "UP", glfw.GLFW_GAMEPAD_BUTTON_DPAD_UP },
    .{ "DOWN", glfw.GLFW_GAMEPAD_BUTTON_DPAD_DOWN },
    .{ "LEFT", glfw.GLFW_GAMEPAD_BUTTON_DPAD_LEFT },
    .{ "RIGHT", glfw.GLFW_GAMEPAD_BUTTON_DPAD_RIGHT },
    .{ "L3", glfw.GLFW_GAMEPAD_BUTTON_LEFT_THUMB },
    .{ "R3", glfw.GLFW_GAMEPAD_BUTTON_RIGHT_THUMB },
    .{ "LT", trigger_left },
    .{ "RT", trigger_right },
};

const actions_maximum = 32;

var action_count: usize = 0;
var action_names: [actions_maximum][]const u8 = undefined;
var action_buttons: [actions_maximum]u4 = undefined;
var action_keys: [actions_maximum]i32 = undefined;
var action_pads: [actions_maximum]i32 = undefined;

fn find_code(names: []const struct { []const u8, i32 }, value: []const u8, is_key: bool) ?i32 {
    if (std.ascii.eqlIgnoreCase(value, "NONE")) {
        return -1;
    }

    for (names) |entry| {
        if (std.ascii.eqlIgnoreCase(value, entry[0])) {
            return entry[1];
        }
    }

    if (is_key and value.len == 1 and std.ascii.isAlphanumeric(value[0])) {
        return std.ascii.toUpper(value[0]);
    }

    return null;
}

fn find_button(name: []const u8) ?u4 {
    for (buttons_table, 0..) |entry, bit| {
        if (std.ascii.eqlIgnoreCase(name, entry.name)) {
            return @intCast(bit);
        }
    }

    return null;
}

fn add_action(name: []const u8, button: []const u8) void {
    const bit = if (find_button(button)) |found| found else {
        api.global.print(button);
        return;
    };

    if (action_count == actions_maximum) {
        api.global.print(name);
        return;
    }

    action_names[action_count] = name;
    action_buttons[action_count] = bit;
    action_keys[action_count] = find_code(&key_names, buttons_table[bit].key, true) orelse -1;
    action_pads[action_count] = find_code(&pad_names, buttons_table[bit].pad, false) orelse -1;
    action_count = action_count + 1;
}

fn next_line(remaining: *[]const u8) []const u8 {
    var line = remaining.*;
    remaining.* = "";

    if (std.mem.indexOfScalar(u8, line, '\n')) |end| {
        remaining.* = line[end + 1 ..];
        line = line[0..end];
    }

    return std.mem.trim(u8, line, " \t\r");
}

fn load_actions(actions: []const u8) void {
    action_count = 0;

    if (actions.len == 0) {
        for (buttons_table) |entry| {
            add_action(entry.name, entry.name);
        }
        return;
    }

    var remaining = actions;
    for (0..actions_maximum) |_| {
        if (remaining.len == 0) {
            break;
        }

        const line = next_line(&remaining);
        if (std.mem.indexOfScalar(u8, line, ' ')) |separator| {
            add_action(line[0..separator], std.mem.trim(u8, line[separator + 1 ..], " "));
        }
    }
}

fn apply_line(line: []const u8) void {
    const separator = if (std.mem.indexOfScalar(u8, line, '=')) |found| found else return;
    var key = std.mem.trim(u8, line[0..separator], " \t");
    const value = std.mem.trim(u8, line[separator + 1 ..], " \t");

    const is_pad = key.len > 4 and std.ascii.eqlIgnoreCase(key[0..4], "PAD-");
    if (is_pad) {
        key = key[4..];
    }

    for (0..action_count) |index| {
        if (!std.ascii.eqlIgnoreCase(key, action_names[index])) {
            continue;
        }

        if (find_code(if (is_pad) &pad_names else &key_names, value, !is_pad)) |code| {
            if (is_pad) {
                action_pads[index] = code;
            } else {
                action_keys[index] = code;
            }
        } else {
            api.global.print(line);
        }
        return;
    }

    api.global.print(line);
}

fn apply_contents(contents: []const u8) void {
    var remaining = contents;

    for (0..256) |_| {
        if (remaining.len == 0) {
            break;
        }

        apply_line(next_line(&remaining));
    }
}

pub fn start(core_path: []const u8, actions: []const u8) void {
    load_actions(actions);

    var default_buffer: [4096]u8 = undefined;
    var length: usize = 0;
    for (0..action_count) |index| {
        const line = if (std.fmt.bufPrint(default_buffer[length..], "{s} = {s}\n", .{ action_names[index], buttons_table[action_buttons[index]].key })) |unwrapped| unwrapped else |_| @panic("keybinds default error");
        length = length + line.len;
    }
    for (0..action_count) |index| {
        const line = if (std.fmt.bufPrint(default_buffer[length..], "PAD-{s} = {s}\n", .{ action_names[index], buttons_table[action_buttons[index]].pad })) |unwrapped| unwrapped else |_| @panic("keybinds default error");
        length = length + line.len;
    }

    const slash = if (std.mem.lastIndexOfScalar(u8, core_path, '/')) |found| found + 1 else 0;
    const file_name = core_path[slash..];
    const stem = file_name[0 .. std.mem.lastIndexOfScalar(u8, file_name, '.') orelse file_name.len];

    const home = api.file.get_home();
    var directory_buffer: [1024]u8 = undefined;
    const directories = [_][]const u8{ "/.config", "/.config/frontend", "/.config/frontend/keybinds" };
    for (directories) |directory| {
        if (std.fmt.bufPrint(&directory_buffer, "{s}{s}", .{ home, directory })) |path| {
            api.file.make_directory(path);
        } else |_| {
            @panic("keybinds directory error");
        }
    }

    var path_buffer: [1024]u8 = undefined;
    const path = if (std.fmt.bufPrint(&path_buffer, "{s}/.config/frontend/keybinds/{s}.ini", .{ home, stem })) |unwrapped| unwrapped else |_| @panic("keybinds path error");

    if (!api.file.exists(path)) {
        api.file.write(path, default_buffer[0..length]);
    }

    const contents = api.file.read(path);
    defer api.file.free(contents);
    apply_contents(contents);
}

pub const PLAYERS = 16;

const no_joystick: i32 = -1;

var joysticks: [PLAYERS]i32 = @splat(no_joystick);

const analog_threshold: f32 = 0.5;
const stick_deadzone: f32 = 0.15;

var escape_last = false;
var next_repeat: repeat.State = .{};
var previous_repeat: repeat.State = .{};

fn is_assigned(joystick: i32) bool {
    for (joysticks) |assigned| {
        if (assigned == joystick) {
            return true;
        }
    }

    return false;
}

fn assign(joystick: i32) void {
    for (&joysticks) |*slot| {
        if (slot.* == no_joystick) {
            slot.* = joystick;
            return;
        }
    }
}

pub fn update_gamepads() u32 {
    for (&joysticks) |*slot| {
        if (slot.* != no_joystick and glfw.glfwJoystickIsGamepad(slot.*) != glfw.GLFW_TRUE) {
            slot.* = no_joystick;
        }
    }

    for (0..PLAYERS) |index| {
        const joystick = glfw.GLFW_JOYSTICK_1 + @as(i32, @intCast(index));
        if (glfw.glfwJoystickIsGamepad(joystick) == glfw.GLFW_TRUE and !is_assigned(joystick)) {
            assign(joystick);
        }
    }

    var players: u32 = 1;
    for (joysticks, 0..) |joystick, port| {
        if (joystick != no_joystick) {
            players = @intCast(port + 1);
        }
    }

    return players;
}

fn get_state(port: usize, state: *glfw.GLFWgamepadstate) bool {
    if (joysticks[port] == no_joystick) {
        return false;
    }

    return glfw.glfwGetGamepadState(joysticks[port], state) == glfw.GLFW_TRUE;
}

pub fn get_joypad(window: api.api, port: usize) u16 {
    return read_joypad(window, port, true);
}

/// The buttons only: the left stick does not become D-pad bits (for cores that read it as an axis)
pub fn get_joypad_digital(window: api.api, port: usize) u16 {
    return read_joypad(window, port, false);
}

fn read_joypad(window: api.api, port: usize, stick_as_dpad: bool) u16 {
    var buttons: u16 = 0;

    var state: glfw.GLFWgamepadstate = undefined;
    const has_pad = get_state(port, &state);

    for (0..action_count) |index| {
        var pressed = port == 0 and action_keys[index] >= 0 and glfw.glfwGetKey(window, action_keys[index]) == glfw.GLFW_PRESS;

        const code = action_pads[index];
        if (has_pad and code >= 0) {
            if (code == trigger_left) {
                pressed = pressed or state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_TRIGGER] > 0;
            } else if (code == trigger_right) {
                pressed = pressed or state.axes[glfw.GLFW_GAMEPAD_AXIS_RIGHT_TRIGGER] > 0;
            } else {
                pressed = pressed or state.buttons[@intCast(code)] == glfw.GLFW_PRESS;
            }
        }

        if (pressed) {
            buttons = buttons | (@as(u16, 1) << action_buttons[index]);
        }
    }

    if (has_pad and stick_as_dpad) {
        if (state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_Y] < -analog_threshold) {
            buttons = buttons | (@as(u16, 1) << JOYPAD_UP);
        }
        if (state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_Y] > analog_threshold) {
            buttons = buttons | (@as(u16, 1) << JOYPAD_DOWN);
        }
        if (state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_X] < -analog_threshold) {
            buttons = buttons | (@as(u16, 1) << JOYPAD_LEFT);
        }
        if (state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_X] > analog_threshold) {
            buttons = buttons | (@as(u16, 1) << JOYPAD_RIGHT);
        }
    }

    return buttons;
}

fn stick_axis(value: f32) i8 {
    if (value > -stick_deadzone and value < stick_deadzone) {
        return 0;
    }

    return @intFromFloat(@round(std.math.clamp(value, -1, 1) * 127));
}

pub fn get_stick(port: usize) [2]i8 {
    var state: glfw.GLFWgamepadstate = undefined;
    if (get_state(port, &state)) {
        return .{ stick_axis(state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_X]), stick_axis(-state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_Y]) };
    }

    return .{ 0, 0 };
}

pub fn get_stick_right(port: usize) [2]i8 {
    var state: glfw.GLFWgamepadstate = undefined;
    if (get_state(port, &state)) {
        return .{ stick_axis(state.axes[glfw.GLFW_GAMEPAD_AXIS_RIGHT_X]), stick_axis(-state.axes[glfw.GLFW_GAMEPAD_AXIS_RIGHT_Y]) };
    }

    return .{ 0, 0 };
}

pub fn get_escape_pressed(window: api.api) bool {
    const pressed = glfw.glfwGetKey(window, glfw.GLFW_KEY_ESCAPE) == glfw.GLFW_PRESS;
    const result = pressed and !escape_last;
    escape_last = pressed;

    return result;
}

fn control_down(window: api.api) bool {
    return glfw.glfwGetKey(window, glfw.GLFW_KEY_LEFT_CONTROL) == glfw.GLFW_PRESS or glfw.glfwGetKey(window, glfw.GLFW_KEY_RIGHT_CONTROL) == glfw.GLFW_PRESS;
}

pub fn get_next_pressed(window: api.api) bool {
    const pressed = control_down(window) and glfw.glfwGetKey(window, glfw.GLFW_KEY_L) == glfw.GLFW_PRESS;
    return repeat.update(&next_repeat, pressed);
}

pub fn get_previous_pressed(window: api.api) bool {
    const pressed = control_down(window) and glfw.glfwGetKey(window, glfw.GLFW_KEY_J) == glfw.GLFW_PRESS;
    return repeat.update(&previous_repeat, pressed);
}
