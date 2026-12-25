pub const delay: u32 = 48;
pub const interval: u32 = 12;

pub const State = struct {
    last: bool = false,
    held: u32 = 0,
};

pub fn update(state: *State, pressed: bool) bool {
    var result = false;

    if (!pressed) {
        state.held = 0;
    } else if (!state.last) {
        result = true;
        state.held = 0;
    } else {
        state.held = state.held + 1;
        if (state.held >= delay and (state.held - delay) % interval == 0) {
            result = true;
        }
    }

    state.last = pressed;
    return result;
}
