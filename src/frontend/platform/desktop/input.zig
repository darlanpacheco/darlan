const std = @import("std");
const api = @import("platform");
const glfw = api.global.glfw;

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

const keyboard_map = [_]struct { i32, u5 }{
    .{ glfw.GLFW_KEY_Z, JOYPAD_B },
    .{ glfw.GLFW_KEY_A, JOYPAD_Y },
    .{ glfw.GLFW_KEY_RIGHT_SHIFT, JOYPAD_SELECT },
    .{ glfw.GLFW_KEY_ENTER, JOYPAD_START },
    .{ glfw.GLFW_KEY_UP, JOYPAD_UP },
    .{ glfw.GLFW_KEY_DOWN, JOYPAD_DOWN },
    .{ glfw.GLFW_KEY_LEFT, JOYPAD_LEFT },
    .{ glfw.GLFW_KEY_RIGHT, JOYPAD_RIGHT },
    .{ glfw.GLFW_KEY_X, JOYPAD_A },
    .{ glfw.GLFW_KEY_S, JOYPAD_X },
    .{ glfw.GLFW_KEY_Q, JOYPAD_L },
    .{ glfw.GLFW_KEY_W, JOYPAD_R },
    .{ glfw.GLFW_KEY_1, JOYPAD_L2 },
    .{ glfw.GLFW_KEY_2, JOYPAD_R2 },
};

const gamepad_map = [_]struct { i32, u5 }{
    .{ glfw.GLFW_GAMEPAD_BUTTON_A, JOYPAD_B },
    .{ glfw.GLFW_GAMEPAD_BUTTON_X, JOYPAD_Y },
    .{ glfw.GLFW_GAMEPAD_BUTTON_BACK, JOYPAD_SELECT },
    .{ glfw.GLFW_GAMEPAD_BUTTON_START, JOYPAD_START },
    .{ glfw.GLFW_GAMEPAD_BUTTON_DPAD_UP, JOYPAD_UP },
    .{ glfw.GLFW_GAMEPAD_BUTTON_DPAD_DOWN, JOYPAD_DOWN },
    .{ glfw.GLFW_GAMEPAD_BUTTON_DPAD_LEFT, JOYPAD_LEFT },
    .{ glfw.GLFW_GAMEPAD_BUTTON_DPAD_RIGHT, JOYPAD_RIGHT },
    .{ glfw.GLFW_GAMEPAD_BUTTON_B, JOYPAD_A },
    .{ glfw.GLFW_GAMEPAD_BUTTON_Y, JOYPAD_X },
    .{ glfw.GLFW_GAMEPAD_BUTTON_LEFT_BUMPER, JOYPAD_L },
    .{ glfw.GLFW_GAMEPAD_BUTTON_RIGHT_BUMPER, JOYPAD_R },
    .{ glfw.GLFW_GAMEPAD_BUTTON_LEFT_THUMB, JOYPAD_L3 },
    .{ glfw.GLFW_GAMEPAD_BUTTON_RIGHT_THUMB, JOYPAD_R3 },
};

const analog_threshold: f32 = 0.5;
const stick_deadzone: f32 = 0.15;

var escape_last = false;

pub fn get_joypad(window: api.api) u16 {
    var buttons: u16 = 0;

    for (keyboard_map) |entry| {
        if (glfw.glfwGetKey(window, entry[0]) == glfw.GLFW_PRESS) {
            buttons = buttons | (@as(u16, 1) << @intCast(entry[1]));
        }
    }

    var state: glfw.GLFWgamepadstate = undefined;
    if (glfw.glfwGetGamepadState(glfw.GLFW_JOYSTICK_1, &state) == glfw.GLFW_TRUE) {
        for (gamepad_map) |entry| {
            if (state.buttons[@intCast(entry[0])] == glfw.GLFW_PRESS) {
                buttons = buttons | (@as(u16, 1) << @intCast(entry[1]));
            }
        }

        if (state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_TRIGGER] > 0) {
            buttons = buttons | (@as(u16, 1) << JOYPAD_L2);
        }
        if (state.axes[glfw.GLFW_GAMEPAD_AXIS_RIGHT_TRIGGER] > 0) {
            buttons = buttons | (@as(u16, 1) << JOYPAD_R2);
        }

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

pub fn get_stick(window: api.api) [2]i8 {
    _ = window;

    var state: glfw.GLFWgamepadstate = undefined;
    if (glfw.glfwGetGamepadState(glfw.GLFW_JOYSTICK_1, &state) == glfw.GLFW_TRUE) {
        return .{ stick_axis(state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_X]), stick_axis(-state.axes[glfw.GLFW_GAMEPAD_AXIS_LEFT_Y]) };
    }

    return .{ 0, 0 };
}

pub fn get_escape_pressed(window: api.api) bool {
    const pressed = glfw.glfwGetKey(window, glfw.GLFW_KEY_ESCAPE) == glfw.GLFW_PRESS;
    const result = pressed and !escape_last;
    escape_last = pressed;

    return result;
}
