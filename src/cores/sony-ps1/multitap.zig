const card = @import("card.zig");
const Controller = @import("controller.zig").Controller;

const NO_DEVICE: u32 = 0xff;
const STOPPED: u32 = 255;
const FULL_BYTES: u32 = 3 + 8 * 4;

pub const Multitap = struct {
    pads: []Controller,
    has_card: bool = false,
    dtr: bool = false,
    selected_device: u32 = NO_DEVICE,
    bit_counter: u32 = 0,
    receive_buffer: u32 = 0,
    byte_counter: u32 = 0,
    mc_mode: bool = false,
    full_mode: bool = false,
    full_mode_setting: bool = false,
    previous_full_success: bool = false,
    sb: [4][8]u8 = @splat(@splat(0)),
    fm_ready: u32 = 0,
    fm_buffer: [4][8]u8 = @splat(@splat(0)),
    fm_command_error: bool = false,

    pub fn power(self: *Multitap) void {
        const pads = self.pads;
        const has_card = self.has_card;
        self.* = .{ .pads = pads, .has_card = has_card };
    }

    pub fn select(self: *Multitap, state: bool) void {
        const previous = self.dtr;
        self.dtr = state;

        if (!state) {
            self.bit_counter = 0;
            self.receive_buffer = 0;
            self.selected_device = NO_DEVICE;
            self.mc_mode = false;
            self.full_mode = false;
        }

        if (!previous and state) {
            self.full_mode = self.full_mode_setting;
            if (!self.previous_full_success) {
                self.sb = @splat(@splat(0));
                for (&self.sb) |*bytes| {
                    bytes[0] = 0x42;
                }
            }
            self.previous_full_success = false;
            self.byte_counter = 0;
        }

        for (self.pads) |*pad| {
            pad.select(state);
        }
        if (self.has_card) {
            card.select(state);
        }
    }

    pub fn clock(self: *Multitap, line: u32, delay: *i32) u32 {
        if (!self.dtr) {
            return 1;
        }

        var result: u32 = 1;
        var pad_delays: [4]i32 = @splat(0);
        var card_delay: i32 = 0;
        const shift: u5 = @intCast(self.bit_counter);

        self.receive_buffer = (self.receive_buffer & ~(@as(u32, 1) << shift)) | (line << shift);

        if (self.byte_counter == 0) {
            var mangled = line;
            if (self.bit_counter < 4) {
                mangled = (@as(u32, 0x01) >> shift) & 1;
            }
            for (self.pads, 0..) |*pad, index| {
                _ = pad.clock(mangled, &pad_delays[index]);
            }
            if (self.has_card) {
                _ = card.clock(mangled, &card_delay);
            }
        } else if (self.full_mode) {
            if (self.byte_counter == 1) {
                result = (@as(u32, 0x80) >> shift) & 1;
            } else if (self.byte_counter == 2) {
                result = (@as(u32, 0x5a) >> shift) & 1;
            } else if (self.byte_counter < FULL_BYTES) {
                const offset = self.byte_counter - 3;
                if (!self.fm_command_error and offset < 8) {
                    for (self.pads, 0..) |*pad, index| {
                        const sent = (@as(u32, self.sb[index][offset]) >> shift) & 1;
                        const answer: u8 = @intCast(pad.clock(sent, &pad_delays[index]));
                        const keep: u8 = ~(@as(u8, 1) << @intCast(shift));
                        self.fm_buffer[index][offset] = self.fm_buffer[index][offset] & ((answer << @intCast(shift)) | keep);
                    }
                }
                result = result & ((@as(u32, self.fm_buffer[offset >> 3][offset & 0x7]) >> shift) & 1);
            }
        } else if (self.selected_device < self.pads.len) {
            result = result & self.pads[self.selected_device].clock(line, &pad_delays[self.selected_device]);
            if (self.has_card and self.selected_device == 0) {
                result = result & card.clock(line, &card_delay);
            }
        }

        self.bit_counter = (self.bit_counter + 1) & 0x7;
        if (self.bit_counter == 0) {
            self.end_byte(&pad_delays, card_delay, delay);
        }

        return result;
    }

    fn end_byte(self: *Multitap, pad_delays: *const [4]i32, card_delay: i32, delay: *i32) void {
        if (self.byte_counter == 0) {
            self.mc_mode = self.receive_buffer & 0xf0 != 0;
            if (self.mc_mode) {
                self.full_mode = false;
            }
            if (self.full_mode) {
                self.fm_buffer = @splat(@splat(0xff));
                self.selected_device = 0;
            } else {
                self.selected_device = ((self.receive_buffer & 0xf) -% 1) & 0xff;
            }
        }

        if (self.byte_counter == 1) {
            self.fm_command_error = self.full_mode and self.receive_buffer != 0x42;
        }

        if ((!self.mc_mode or self.full_mode) and self.byte_counter == 2) {
            self.full_mode_setting = self.receive_buffer & 0x01 != 0;
        }

        if (self.full_mode) {
            if (self.byte_counter >= 3 and self.byte_counter < FULL_BYTES) {
                const offset = self.byte_counter - 3;
                self.sb[offset >> 3][offset & 0x7] = @truncate(self.receive_buffer);
            }
            if (self.byte_counter == 33) {
                self.previous_full_success = true;
            }
            self.full_mode_delay(pad_delays, delay);
        } else if (self.selected_device < 4) {
            var longest = pad_delays[self.selected_device];
            if (self.selected_device == 0) {
                longest = @max(longest, card_delay);
            }
            delay.* = longest;
        }

        if (self.byte_counter < STOPPED) {
            self.byte_counter = self.byte_counter + 1;
        }
    }

    fn full_mode_delay(self: *Multitap, pad_delays: *const [4]i32, delay: *i32) void {
        if (self.byte_counter == 0) {
            delay.* = 1000;
            self.fm_ready = 0;
            for (pad_delays, 0..) |pad_delay, index| {
                if (pad_delay != 0) {
                    self.fm_ready = self.fm_ready | (@as(u32, 1) << @intCast(index));
                }
            }
        } else if (self.byte_counter == 1) {
            delay.* = 0x40;
        } else if (self.byte_counter == 2) {
            if (self.fm_ready != 0) {
                delay.* = 0x40;
            } else {
                self.byte_counter = STOPPED;
                delay.* = 0;
            }
        } else if (self.byte_counter < 34) {
            if (self.byte_counter < 10) {
                var longest: i32 = 0x40;
                for (pad_delays, 0..) |pad_delay, index| {
                    const expected = self.fm_ready & (@as(u32, 1) << @intCast(index)) != 0;
                    if (self.byte_counter == 3 and expected and pad_delay == 0) {
                        self.fm_command_error = true;
                    }
                    longest = @max(longest, pad_delay);
                }
                delay.* = longest;
            } else {
                delay.* = 0x20;
            }
            if (self.byte_counter == 3 and self.fm_command_error) {
                self.byte_counter = STOPPED;
                delay.* = 0;
            }
        }
    }
};
