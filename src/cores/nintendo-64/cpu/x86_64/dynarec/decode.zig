pub const NOP: u8 = 0;
pub const LOAD: u8 = 1;
pub const STORE: u8 = 2;
pub const LOADLR: u8 = 3;
pub const STORELR: u8 = 4;
pub const MOV: u8 = 5;
pub const ALU: u8 = 6;
pub const MULTDIV: u8 = 7;
pub const SHIFT: u8 = 8;
pub const SHIFTIMM: u8 = 9;
pub const IMM16: u8 = 10;
pub const RJUMP: u8 = 11;
pub const UJUMP: u8 = 12;
pub const CJUMP: u8 = 13;
pub const SJUMP: u8 = 14;
pub const COP0: u8 = 15;
pub const COP1: u8 = 16;
pub const C1LS: u8 = 17;
pub const FJUMP: u8 = 18;
pub const FLOAT: u8 = 19;
pub const FCONV: u8 = 20;
pub const FCOMP: u8 = 21;
pub const SYSCALL: u8 = 22;
pub const OTHER: u8 = 23;
pub const SPAN: u8 = 24;
pub const NI: u8 = 25;

pub const HIREG: u8 = 32;
pub const LOREG: u8 = 33;
pub const FSREG: u8 = 34;
pub const CSREG: u8 = 35;
pub const CCREG: u8 = 36;

pub const MAXBLOCK: usize = 4096;

pub var itype: [MAXBLOCK]u8 = undefined;
pub var opcode: [MAXBLOCK]u8 = undefined;
pub var opcode2: [MAXBLOCK]u8 = undefined;
pub var bt: [MAXBLOCK]u8 = undefined;
pub var rs1: [MAXBLOCK]u8 = undefined;
pub var rs2: [MAXBLOCK]u8 = undefined;
pub var rt1: [MAXBLOCK]u8 = undefined;
pub var rt2: [MAXBLOCK]u8 = undefined;
pub var us1: [MAXBLOCK]u8 = undefined;
pub var us2: [MAXBLOCK]u8 = undefined;
pub var dep1: [MAXBLOCK]u8 = undefined;
pub var dep2: [MAXBLOCK]u8 = undefined;
pub var lt1: [MAXBLOCK]u8 = undefined;
pub var imm: [MAXBLOCK]i32 = undefined;
pub var ba: [MAXBLOCK]u32 = undefined;
pub var likely: [MAXBLOCK]u8 = undefined;
pub var ooo: [MAXBLOCK]u8 = undefined;
pub var minimum_free_regs: [MAXBLOCK]i8 = undefined;
pub var slen: usize = 0;
pub var stop_after_jal: bool = false;

fn special_type(op2: u32) u8 {
    return switch (op2) {
        0x00, 0x02, 0x03, 0x38, 0x3A, 0x3B, 0x3C, 0x3E, 0x3F => SHIFTIMM,
        0x04, 0x06, 0x07, 0x14, 0x16, 0x17 => SHIFT,
        0x08, 0x09 => RJUMP,
        0x0C => SYSCALL,
        0x0D, 0x0F => OTHER,
        0x10...0x13 => MOV,
        0x18...0x1F => MULTDIV,
        0x20...0x27, 0x2A...0x2F => ALU,
        else => NI,
    };
}

fn regimm_type(op2: u32) u8 {
    return switch (op2) {
        0x00...0x03, 0x10...0x13 => SJUMP,
        else => NI,
    };
}

fn cop1_type(op2: u32, word: u32) u8 {
    const function = word & 0x3f;
    return switch (op2) {
        0x00, 0x01, 0x02, 0x04, 0x05, 0x06 => COP1,
        0x08 => FJUMP,
        0x10 => switch (function) {
            0x00...0x07 => FLOAT,
            0x08...0x0F, 0x21, 0x24, 0x25 => FCONV,
            0x30...0x3F => FCOMP,
            else => NI,
        },
        0x11 => switch (function) {
            0x00...0x07 => FLOAT,
            0x08...0x0F, 0x20, 0x24, 0x25 => FCONV,
            0x30...0x3F => FCOMP,
            else => NI,
        },
        0x14, 0x15 => switch (function) {
            0x20, 0x21 => FCONV,
            else => NI,
        },
        else => NI,
    };
}

fn main_type(op: u32) u8 {
    return switch (op) {
        0x02, 0x03 => UJUMP,
        0x04...0x07, 0x14...0x17 => CJUMP,
        0x08...0x0F, 0x18, 0x19 => IMM16,
        0x1A, 0x1B, 0x22, 0x26 => LOADLR,
        0x20, 0x21, 0x23, 0x24, 0x25, 0x27, 0x37 => LOAD,
        0x28, 0x29, 0x2B, 0x3F => STORE,
        0x2A, 0x2C, 0x2D, 0x2E => STORELR,
        0x2F => NOP,
        0x31, 0x35, 0x39, 0x3D => C1LS,
        else => NI,
    };
}

fn field(word: u32, shift: u5) u8 {
    return @truncate((word >> shift) & 0x1f);
}

fn signed_immediate(word: u32) i32 {
    return @as(i16, @bitCast(@as(u16, @truncate(word))));
}

fn registers(i: usize, word: u32, kind: u8, op: u32, op2: u32) void {
    lt1[i] = 0;
    us1[i] = 0;
    us2[i] = 0;
    dep1[i] = 0;
    dep2[i] = 0;
    rs1[i] = 0;
    rs2[i] = 0;
    rt1[i] = 0;
    rt2[i] = 0;
    switch (kind) {
        LOAD => {
            rs1[i] = field(word, 21);
            rt1[i] = field(word, 16);
            imm[i] = signed_immediate(word);
        },
        STORE, STORELR => {
            rs1[i] = field(word, 21);
            rs2[i] = field(word, 16);
            imm[i] = signed_immediate(word);
            if (op == 0x2c or op == 0x2d or op == 0x3f) {
                us1[i] = rs2[i];
            }
        },
        LOADLR => {
            rs1[i] = field(word, 21);
            rs2[i] = field(word, 16);
            rt1[i] = field(word, 16);
            imm[i] = signed_immediate(word);
            if (op == 0x1a or op == 0x1b) {
                us1[i] = rs2[i];
            }
            if (op == 0x26) {
                dep1[i] = rt1[i];
            }
        },
        IMM16 => {
            if (op != 0x0f) {
                rs1[i] = field(word, 21);
            }
            rt1[i] = field(word, 16);
            if (op >= 0x0c and op <= 0x0e) {
                imm[i] = @intCast(word & 0xffff);
            } else {
                imm[i] = signed_immediate(word);
            }
            if (op == 0x18 or op == 0x19) {
                us1[i] = rs1[i];
            }
            if (op == 0x0a or op == 0x0b) {
                us1[i] = rs1[i];
            }
            if (op == 0x0d or op == 0x0e) {
                dep1[i] = rs1[i];
            }
        },
        UJUMP => {
            if ((op & 1) != 0) {
                rt1[i] = 31;
            }
            rs2[i] = CCREG;
        },
        RJUMP => {
            rs1[i] = field(word, 21);
            if ((op2 & 1) != 0) {
                rt1[i] = field(word, 11);
            }
            rs2[i] = CCREG;
        },
        CJUMP => {
            rs1[i] = field(word, 21);
            rs2[i] = field(word, 16);
            if ((op & 2) != 0) {
                rs2[i] = 0;
            }
            us1[i] = rs1[i];
            us2[i] = rs2[i];
            likely[i] = @truncate(op >> 4);
        },
        SJUMP => {
            rs1[i] = field(word, 21);
            rs2[i] = CCREG;
            us1[i] = rs1[i];
            if ((op2 & 0x10) != 0) {
                rt1[i] = 31;
            }
            likely[i] = @truncate((op2 & 2) >> 1);
        },
        FJUMP => {
            rs1[i] = FSREG;
            rs2[i] = CSREG;
            likely[i] = @truncate((word >> 17) & 1);
        },
        ALU => {
            rs1[i] = field(word, 21);
            rs2[i] = field(word, 16);
            rt1[i] = field(word, 11);
            if (op2 == 0x2a or op2 == 0x2b) {
                us1[i] = rs1[i];
                us2[i] = rs2[i];
            } else if ((op2 >= 0x24 and op2 <= 0x27) or (op2 >= 0x2c and op2 <= 0x2f)) {
                dep1[i] = rs1[i];
                dep2[i] = rs2[i];
            }
        },
        MULTDIV => {
            rs1[i] = field(word, 21);
            rs2[i] = field(word, 16);
            rt1[i] = HIREG;
            rt2[i] = LOREG;
            if (op2 >= 0x1c and op2 <= 0x1f) {
                us1[i] = rs1[i];
                us2[i] = rs2[i];
            }
        },
        MOV => {
            if (op2 == 0x10) {
                rs1[i] = HIREG;
            }
            if (op2 == 0x11) {
                rt1[i] = HIREG;
            }
            if (op2 == 0x12) {
                rs1[i] = LOREG;
            }
            if (op2 == 0x13) {
                rt1[i] = LOREG;
            }
            if ((op2 & 0x1d) == 0x10) {
                rt1[i] = field(word, 11);
            }
            if ((op2 & 0x1d) == 0x11) {
                rs1[i] = field(word, 21);
            }
            dep1[i] = rs1[i];
        },
        SHIFT => {
            rs1[i] = field(word, 16);
            rs2[i] = field(word, 21);
            rt1[i] = field(word, 11);
            if (op2 >= 0x14 and op2 <= 0x17) {
                us1[i] = rs1[i];
            }
        },
        SHIFTIMM => {
            rs1[i] = field(word, 16);
            rt1[i] = field(word, 11);
            imm[i] = field(word, 6);
            if (op2 >= 0x3c) {
                imm[i] = imm[i] | 0x20;
            }
            if (op2 >= 0x38 and op2 != 0x3c) {
                us1[i] = rs1[i];
            }
        },
        COP0 => {
            if (op2 == 0) {
                rt1[i] = field(word, 16);
            }
            if (op2 == 4) {
                rs1[i] = field(word, 16);
            }
            if (op2 == 4 and field(word, 11) == 12) {
                rt2[i] = CSREG;
            }
            if (op2 == 16 and (word & 0x3f) == 0x18) {
                rs2[i] = CCREG;
            }
        },
        COP1 => {
            if (op2 < 3) {
                rt1[i] = field(word, 16);
            }
            if (op2 > 3) {
                rs1[i] = field(word, 16);
            }
            if (op2 == 5) {
                us1[i] = rs1[i];
            }
            rs2[i] = CSREG;
        },
        C1LS => {
            rs1[i] = field(word, 21);
            rs2[i] = CSREG;
            imm[i] = signed_immediate(word);
        },
        FLOAT, FCONV => {
            rs2[i] = CSREG;
        },
        FCOMP => {
            rs1[i] = FSREG;
            rs2[i] = CSREG;
            rt1[i] = FSREG;
        },
        SYSCALL => {
            rs1[i] = CCREG;
        },
        else => {},
    }
}

fn is_jump(kind: u8) bool {
    return kind == UJUMP or kind == CJUMP or kind == SJUMP or kind == RJUMP or kind == FJUMP;
}

fn branch_target(i: usize, word: u32, kind: u8, op: u32, op2: u32, address: u32) u32 {
    const offset: u32 = @bitCast(@as(i32, @bitCast(word << 16)) >> 14);
    if (kind == UJUMP) {
        return ((address +% 4) & 0xF0000000) | ((word << 6) >> 4);
    }
    if (kind == CJUMP and rs1[i] == rs2[i] and (op & 1) != 0) {
        return address +% 8;
    }
    if (kind == SJUMP and rs1[i] == 0 and (op2 & 1) == 0) {
        return address +% 8;
    }
    if (kind == CJUMP or kind == SJUMP or kind == FJUMP) {
        return address +% 4 +% offset;
    }
    return 0xFFFFFFFF;
}

pub fn disassemble(start: u32, source: [*]const u32, pagelimit: u32, compiled: *const fn (u32) bool) void {
    var done = false;
    var i: usize = 0;

    for (0..MAXBLOCK) |_| {
        if (done) {
            break;
        }

        const word = source[i];
        const address = start +% @as(u32, @intCast(i)) *% 4;
        bt[i] = 0;
        likely[i] = 0;
        ooo[i] = 0;
        minimum_free_regs[i] = 0;

        const op = word >> 26;
        var op2: u32 = 0;
        var kind: u8 = NI;
        opcode[i] = @truncate(op);
        switch (op) {
            0x00 => {
                op2 = word & 0x3f;
                kind = special_type(op2);
            },
            0x01 => {
                op2 = (word >> 16) & 0x1f;
                kind = regimm_type(op2);
            },
            0x10 => {
                op2 = (word >> 21) & 0x1f;
                if (op2 == 0x00 or op2 == 0x04) {
                    kind = COP0;
                }
                if (op2 == 0x10) {
                    kind = switch (word & 0x3f) {
                        0x01, 0x02, 0x06, 0x08, 0x18 => COP0,
                        else => NI,
                    };
                }
            },
            0x11 => {
                op2 = (word >> 21) & 0x1f;
                kind = cop1_type(op2, word);
            },
            else => kind = main_type(op),
        }
        itype[i] = kind;
        opcode2[i] = @truncate(op2);

        registers(i, word, kind, op, op2);
        ba[i] = branch_target(i, word, kind, op, op2, address);

        if (i > 0 and (itype[i - 1] == UJUMP or itype[i - 1] == RJUMP or (source[i - 1] >> 16) == 0x1000)) {
            if (rt1[i - 1] == 0) {
                done = true;
                for (0..i) |j| {
                    if (ba[j] == address or ba[j] == address +% 4 or ba[j] == address +% 8) {
                        done = false;
                        break;
                    }
                }

                if (is_jump(kind)) {
                    done = true;
                    stop_after_jal = true;
                    itype[i] = NOP;
                }
            } else {
                if (stop_after_jal) {
                    done = true;
                }
                if ((source[i + 1] & 0xfc00003f) == 0x0d) {
                    done = true;
                }
            }
            if (compiled(address +% 4)) {
                done = true;
            }
            if (i > MAXBLOCK / 2) {
                done = true;
            }
        }
        if (i > 0 and itype[i] == SYSCALL and stop_after_jal) {
            done = true;
        }
        if (address == pagelimit -% 4) {
            done = true;
        }
        if (i == MAXBLOCK - 1) {
            done = true;
        }
        if (itype[i] == NI and opcode[i] == 0x11) {
            done = true;
            stop_after_jal = true;
        }

        i = i + 1;
    }

    slen = i;
    const last = itype[i - 1];
    if (is_jump(last) and start +% @as(u32, @intCast(i)) *% 4 == pagelimit) {
        itype[i - 1] = SPAN;
    }
}
