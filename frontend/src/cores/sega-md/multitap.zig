pub const TeamPlayer = struct {
    phase: u32 = 0,
    previous_tr: bool = false,
    bb: [4][5]u8 = @splat(@splat(0)),
    data_out: u64 = 0,
    data_out_offset: u32 = 0,
    nybble: u8 = 0,

    pub fn update(self: *TeamPlayer, first: usize, bus: u8, lines: *const fn (usize, u8) u8) u8 {
        const th = bus & 0x40 != 0;
        const tr = bus & 0x20 != 0;
        const tr_bit: u8 = @as(u8, @intFromBool(tr)) << 4;
        var result = bus;

        if (th) {
            self.phase = 0;
            result = (bus & ~@as(u8, 0x1F)) | 0x03 | tr_bit;
            self.nybble = 0x0F;
            self.data_out_offset = 0;
            self.data_out = 0;
        } else if (self.phase < 18) {
            if (tr != self.previous_tr) {
                self.transfer(first, lines);
            }
            result = (bus & ~@as(u8, 0x1F)) | tr_bit | self.nybble;
        }

        self.previous_tr = tr;
        return result;
    }

    fn transfer(self: *TeamPlayer, first: usize, lines: *const fn (usize, u8) u8) void {
        if (self.phase == 0) {
            for (0..7) |step| {
                for (0..4) |pad| {
                    const select: u8 = if (step % 2 == 0) 0x40 else 0;
                    const value = lines(first + pad, select | 0x3F);
                    if (step >= 2) {
                        self.bb[pad][step - 2] = value;
                    }
                }
            }
        }

        if (self.phase <= 1) {
            self.nybble = 0;
        } else if (self.phase <= 5) {
            self.collect(&self.bb[self.phase - 2]);
            if (self.phase == 5 and self.data_out_offset < 64) {
                self.data_out = self.data_out | (~@as(u64, 0) << @intCast(self.data_out_offset));
            }
        } else {
            self.nybble = @intCast(self.data_out & 0xF);
            self.data_out = self.data_out >> 4;
        }
        self.phase = self.phase + 1;
    }

    fn collect(self: *TeamPlayer, cb: *const [5]u8) void {
        const buttons: u64 = (cb[0] & 0x3F) | ((cb[1] << 2) & 0xC0);
        switch (cb[3] & 0xF) {
            0x1, 0x2, 0x3 => {
                self.nybble = 0;
                self.data_out = self.data_out | (buttons << @intCast(self.data_out_offset));
                self.data_out_offset = self.data_out_offset + 8;
            },
            0x0 => {
                self.nybble = 1;
                const extra: u64 = cb[4] & 0xF;
                self.data_out = self.data_out | ((buttons | (extra << 8)) << @intCast(self.data_out_offset));
                self.data_out_offset = self.data_out_offset + 12;
            },
            else => self.nybble = 0xF,
        }
    }
};

pub const FourWay = struct {
    index: u32 = 8,

    pub fn update(self: *FourWay, port: usize, bus: u8, lines: *const fn (usize, u8) u8) u8 {
        var result = bus;

        if (port != 0) {
            if ((bus & 0xF) == 0xC) {
                self.index = (bus >> 4) & 0x7;
            } else {
                self.index = 8;
            }
        } else if (self.index & 4 != 0) {
            result = result & ~@as(u8, 0x3);
        }

        for (0..4) |pad| {
            if (pad == self.index) {
                result = lines(pad, result);
            } else {
                _ = lines(pad, 0x7F);
            }
        }

        return result;
    }
};
