const ATTACK: u32 = 0;
const DECAY: u32 = 1;
const SUSTAIN: u32 = 2;
const RELEASE: u32 = 3;

const HOLD: u32 = 0x01;
const ALTERNATE: u32 = 0x02;
const INVERTED: u32 = 0x04;
const ENABLE: u32 = 0x08;

const increments = [64][8]u8{
    .{ 0, 0, 0, 0, 0, 0, 0, 0 }, .{ 0, 0, 0, 0, 0, 0, 0, 0 }, .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 0, 1, 0, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 0, 1, 0, 1, 0, 1, 0, 1 }, .{ 0, 1, 0, 1, 1, 1, 0, 1 }, .{ 0, 1, 1, 1, 0, 1, 1, 1 }, .{ 0, 1, 1, 1, 1, 1, 1, 1 },
    .{ 1, 1, 1, 1, 1, 1, 1, 1 }, .{ 1, 1, 1, 2, 1, 1, 1, 2 }, .{ 1, 2, 1, 2, 1, 2, 1, 2 }, .{ 1, 2, 2, 2, 1, 2, 2, 2 },
    .{ 2, 2, 2, 2, 2, 2, 2, 2 }, .{ 2, 2, 2, 4, 2, 2, 2, 4 }, .{ 2, 4, 2, 4, 2, 4, 2, 4 }, .{ 2, 4, 4, 4, 2, 4, 4, 4 },
    .{ 4, 4, 4, 4, 4, 4, 4, 4 }, .{ 4, 4, 4, 8, 4, 4, 4, 8 }, .{ 4, 8, 4, 8, 4, 8, 4, 8 }, .{ 4, 8, 8, 8, 4, 8, 8, 8 },
    .{ 8, 8, 8, 8, 8, 8, 8, 8 }, .{ 8, 8, 8, 8, 8, 8, 8, 8 }, .{ 8, 8, 8, 8, 8, 8, 8, 8 }, .{ 8, 8, 8, 8, 8, 8, 8, 8 },
};

pub const Envelope = struct {
    total_level: u32 = 0,
    sustain_level: u32 = 0,
    ssg: u32 = 0,
    rates: [4]u32 = .{ 0, 0, 0, 1 },
    phase: u32 = RELEASE,
    attenuation: i32 = 0x3FF,
    inverted: bool = false,
    key: bool = false,
    csm_key: bool = false,
    last_key: bool = false,
    full_key_on: bool = false,

    fn rate(self: *const Envelope, ksr: u32) u32 {
        const base = self.rates[self.phase];
        var value = base << 1;
        if (base != 0) {
            value = value + ksr;
        }
        return @min(value, 0x3F);
    }

    fn advance_phase(self: *Envelope) void {
        if (self.phase == ATTACK and self.attenuation == 0) {
            self.phase = DECAY;
        }
        if (self.phase == DECAY) {
            const level: i32 = if (self.sustain_level == 0x0F) 0x3FF else @intCast(self.sustain_level << 5);
            if (self.attenuation >= level) {
                self.phase = SUSTAIN;
            }
        }
    }

    fn restart(self: *Envelope, ksr: u32) void {
        self.phase = ATTACK;
        if (self.full_key_on) {
            self.attenuation = 0x3FF;
            self.full_key_on = false;
        }
        if (self.rate(ksr) >= 0x3E) {
            self.attenuation = 0;
        }
        self.advance_phase();
    }

    fn flipped(self: *const Envelope) bool {
        return self.inverted != ((self.ssg & INVERTED) != 0);
    }

    fn mirror(self: *const Envelope) i32 {
        return (0x200 - self.attenuation) & 0x3FF;
    }

    pub fn run(self: *Envelope, clock_envelope: bool, counter: u32, ksr: u32) bool {
        var running = true;
        const key = self.key or self.csm_key;
        if (key != self.last_key) {
            if (key) {
                running = false;
                self.inverted = false;
                self.restart(ksr);
            } else {
                self.phase = RELEASE;
                if ((self.ssg & ENABLE) != 0 and self.flipped()) {
                    self.attenuation = self.mirror();
                }
            }
        }
        self.last_key = key;
        if ((self.ssg & ENABLE) != 0 and self.attenuation >= 0x200) {
            if ((self.ssg & ALTERNATE) != 0 and ((self.ssg & HOLD) == 0 or !self.inverted)) {
                self.inverted = !self.inverted;
            }
            if ((self.ssg & (ALTERNATE | HOLD)) == 0) {
                running = false;
            }
            if (self.phase != ATTACK) {
                if (self.phase != RELEASE and (self.ssg & HOLD) == 0) {
                    running = false;
                    self.restart(ksr);
                } else if (self.phase == RELEASE or !self.flipped()) {
                    self.attenuation = 0x3FF;
                    self.advance_phase();
                }
            }
        }
        if (clock_envelope) {
            self.step(counter, ksr);
        }
        return running;
    }

    fn step(self: *Envelope, counter: u32, ksr: u32) void {
        const current = self.rate(ksr);
        const group = current >> 2;
        const shift: u5 = if (group < 11) @intCast(11 - group) else 0;
        if ((counter & ((@as(u32, 1) << shift) - 1)) != 0) {
            return;
        }
        const increment: i32 = increments[current][(counter >> shift) & 7];
        if (self.phase == ATTACK) {
            if (current < 0x3E) {
                self.attenuation = self.attenuation + ((~self.attenuation * increment) >> 4);
                self.attenuation = @max(self.attenuation, 0);
            }
        } else if ((self.ssg & ENABLE) != 0) {
            if (self.attenuation < 0x200) {
                self.attenuation = self.attenuation + increment * 4;
            }
        } else {
            self.attenuation = self.attenuation + increment;
        }
        self.attenuation = @min(self.attenuation, 0x3FF);
        self.advance_phase();
    }

    pub fn output(self: *const Envelope) u32 {
        var value: i32 = self.attenuation & 0x3FF;
        if ((self.ssg & ENABLE) != 0 and self.phase != RELEASE and self.flipped()) {
            value = self.mirror();
        }
        const total: u32 = @as(u32, @intCast(value)) + (self.total_level << 3);
        return @min(total, 0x3FF);
    }
};
