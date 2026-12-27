const gba = @import("gba.zig");
const io = @import("io.zig");
const timing = @import("timing.zig");

const MODE_NORMAL_8: u32 = 0;
const MODE_NORMAL_32: u32 = 1;
const MODE_MULTI: u32 = 2;
const MODE_UART: u32 = 3;
const MODE_GPIO: u32 = 8;
const MODE_JOYBUS: u32 = 12;
const MODE_NONE: u32 = 0xFFFFFFFF;

const RCNT_INITIAL: u32 = 0x8000;
const RCNT_SC: u32 = 0x0001;
const RCNT_SI: u32 = 0x0004;

const NORMAL_SC: u32 = 0x0001;
const NORMAL_INTERNAL_SC: u32 = 0x0002;
const NORMAL_SI: u32 = 0x0004;
const NORMAL_START: u32 = 0x0080;
const NORMAL_IRQ: u32 = 0x4000;

const MULTI_SLAVE: u32 = 0x0004;
const MULTI_READY: u32 = 0x0008;
const MULTI_ID: u32 = 0x0030;
const MULTI_BUSY: u32 = 0x0080;
const MULTI_IRQ: u32 = 0x4000;

const multi_cycles = [4]i32{ 31976, 8378, 5750, 3140 };

pub var siocnt: u32 = 0;
pub var rcnt: u32 = RCNT_INITIAL;
var mode: u32 = MODE_NONE;

pub var complete_event: timing.Event = .{ .callback = &finish, .priority = 0x80 };

pub fn reset() void {
    rcnt = RCNT_INITIAL;
    siocnt = 0;
    mode = MODE_NONE;
    switch_mode();
}

fn switch_mode() void {
    const value = ((rcnt & 0xC000) | (siocnt & 0x3000)) >> 12;

    var new_mode = value & 0xC;
    if (value < 8) {
        new_mode = value & 0x3;
    }

    if (new_mode == mode) {
        return;
    }

    mode = new_mode;

    if (mode == MODE_MULTI) {
        rcnt = rcnt & ~RCNT_SI;
    }
}

pub fn write_rcnt(value: u32) void {
    rcnt = rcnt & 0x1FF;
    rcnt = rcnt | (value & 0xC000);
    switch_mode();

    if (mode == MODE_GPIO) {
        rcnt = rcnt & 0xC000;
        rcnt = rcnt | (value & 0x1FF);
    } else {
        rcnt = rcnt & 0xC00F;
        rcnt = rcnt | (value & 0x1F0);
    }
}

fn get_transfer_cycles(value: u32) i32 {
    var clock: i32 = 256;
    if (value & NORMAL_INTERNAL_SC != 0) {
        clock = 2048;
    }

    if (mode == MODE_MULTI) {
        return multi_cycles[value & 3];
    }
    if (mode == MODE_NORMAL_8) {
        return @divTrunc(8 * gba.FREQUENCY, clock * 1024);
    }
    if (mode == MODE_NORMAL_32) {
        return @divTrunc(32 * gba.FREQUENCY, clock * 1024);
    }

    return 0;
}

fn start_transfer(value: u32) void {
    timing.deschedule(&gba.timing_state, &complete_event);
    timing.schedule(&gba.timing_state, &complete_event, get_transfer_cycles(value));
}

pub fn write_siocnt(input: u32) void {
    var value = input;

    if ((value ^ siocnt) & 0x3000 != 0) {
        siocnt = value & 0x3000;
        switch_mode();
    }

    if (mode == MODE_MULTI) {
        value = value & 0xFF83;
        value = value | MULTI_SLAVE;
        value = value & ~MULTI_ID;
        value = value | (siocnt & 0x00FC);
        rcnt = rcnt | RCNT_SC;

        if (value & MULTI_BUSY != 0 and siocnt & MULTI_BUSY == 0) {
            io.registers[io.REG_SIOMULTI0] = 0xFFFF;
            io.registers[io.REG_SIOMULTI0 + 1] = 0xFFFF;
            io.registers[io.REG_SIOMULTI0 + 2] = 0xFFFF;
            io.registers[io.REG_SIOMULTI0 + 3] = 0xFFFF;
            rcnt = rcnt & ~RCNT_SC;
            start_transfer(value);
        }

        value = value | MULTI_READY;
    } else if (mode == MODE_NORMAL_8 or mode == MODE_NORMAL_32) {
        if (value & NORMAL_SC != 0) {
            rcnt = rcnt | RCNT_SC;
        }
        if (value & NORMAL_START != 0 and siocnt & NORMAL_START == 0) {
            start_transfer(value);
        }

        value = value | NORMAL_SI;
    }

    siocnt = value;
}

pub fn write_register(address: u32, value: u32) u32 {
    const joycnt = (value & 0x0040) | (io.registers[io.REG_JOYCNT] & ~(value & 0x7) & ~@as(u32, 0x0040));

    if (mode == MODE_JOYBUS) {
        if (address == io.ADDRESS_SIODATA8 or address == io.ADDRESS_JOY_TRANS_LO or address == io.ADDRESS_JOY_TRANS_HI) {
            return value;
        }
        if (address == io.ADDRESS_JOYCNT) {
            return joycnt;
        }
        if (address == io.ADDRESS_JOYSTAT) {
            return (value & 0x0030) | (io.registers[io.REG_JOYSTAT] & ~@as(u32, 0x30));
        }
    } else if (mode == MODE_NORMAL_8 or mode == MODE_UART) {
        if (address == io.ADDRESS_SIODATA8) {
            return value;
        }
        if (address == io.ADDRESS_JOYCNT) {
            return joycnt;
        }
    } else if (mode == MODE_NORMAL_32) {
        if (address == io.ADDRESS_SIODATA32_LO or address == io.ADDRESS_SIODATA32_HI or address == io.ADDRESS_SIODATA8) {
            return value;
        }
        if (address == io.ADDRESS_JOYCNT) {
            return joycnt;
        }
    } else if (mode == MODE_MULTI) {
        if (address == io.ADDRESS_SIOMLT_SEND) {
            return value;
        }
        if (address == io.ADDRESS_JOYCNT) {
            return joycnt;
        }
    }

    return io.registers[address >> 1];
}

fn finish(_: *timing.Timing, _: ?*anyopaque, cycles_late: u32) void {
    if (mode == MODE_MULTI) {
        io.registers[io.REG_SIOMULTI0] = 0;
        io.registers[io.REG_SIOMULTI0 + 1] = 0;
        io.registers[io.REG_SIOMULTI0 + 2] = 0;
        io.registers[io.REG_SIOMULTI0 + 3] = 0;

        siocnt = siocnt & ~MULTI_BUSY;
        siocnt = siocnt & ~MULTI_ID;
        rcnt = rcnt | RCNT_SC;

        if (siocnt & MULTI_IRQ != 0) {
            gba.raise_irq(gba.IRQ_SIO, cycles_late);
        }
    } else if (mode == MODE_NORMAL_8) {
        siocnt = siocnt & ~NORMAL_START;
        io.registers[io.ADDRESS_SIODATA8 >> 1] = 0;

        if (siocnt & NORMAL_IRQ != 0) {
            gba.raise_irq(gba.IRQ_SIO, cycles_late);
        }
    } else if (mode == MODE_NORMAL_32) {
        siocnt = siocnt & ~NORMAL_START;
        io.registers[io.ADDRESS_SIODATA32_LO >> 1] = 0;
        io.registers[io.ADDRESS_SIODATA32_HI >> 1] = 0;

        if (siocnt & NORMAL_IRQ != 0) {
            gba.raise_irq(gba.IRQ_SIO, cycles_late);
        }
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &siocnt,
        &rcnt,
        &mode,
    });
}
