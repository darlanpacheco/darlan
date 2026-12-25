pub const N_FLAG: u8 = 0x80;
pub const V_FLAG: u8 = 0x40;
pub const P_FLAG: u8 = 0x20;
pub const B_FLAG: u8 = 0x10;
pub const H_FLAG: u8 = 0x08;
pub const I_FLAG: u8 = 0x04;
pub const Z_FLAG: u8 = 0x02;
pub const C_FLAG: u8 = 0x01;

pub const Bus = struct {
    read: *const fn (u16) u8,
    write: *const fn (u16, u8) void,
    io: *const fn () void,
};

const Alu = enum { adc, and_, cmp, eor, mov, or_, sbc };
const Reg = enum { a, x, y, sp };
const SOp = enum { asl, lsr, rol, ror, dec, inc, clr1, set1, tclr1, tset1 };
const BitOp = enum { and1, eor1, mov1, or1 };
const WordOp = enum { addw, cmpw, movw, subw };

const Hle = enum(u8) {
    start,
    mi_loop,
    mi_dummy,
    mi_write,
    mi_dec,
    skip_init,
    f4_dummy,
    f4_write,
    f5_suck,
    f5_dummy,
    f5_write,
    pre_cc,
    cc_suck2,
    cc_read,
    cc_suck6,
    cc_check,
    big_loop,
    bl2,
    bl3,
    bl4,
    bl5,
    bl6,
    bl7,
    bl8,
    bl9,
    bl10,
    bl11,
    bl12,
    go_suck,
    go_r0,
    go_r1,
    go_final,
    cnt_read,
    cnt_check,
    small_loop,
    sl_read,
    sl_check,
    sl_after,
    eq_suck4,
    eq_r5,
    eq_suck2,
    eq_r4,
    eq_w4,
    eq_suck2b,
    eq_r00,
    eq_r01,
    eq_suck1,
    eq_dr,
    eq_w,
    eq_post,
    wrap_suck6,
    wrap_r1,
    wrap_w1,
    suck4_sl,
    suck,
};

const cycle_table: [256]u8 = .{
    0x01, 0x01, 0x03, 0x04, 0x02, 0x03, 0x02, 0x05, 0x01, 0x05, 0x04, 0x03, 0x04, 0x01, 0x05, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x03, 0x04, 0x04, 0x05, 0x04, 0x04, 0x05, 0x04, 0x01, 0x01, 0x03, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x02, 0x03, 0x02, 0x05, 0x01, 0x05, 0x04, 0x03, 0x04, 0x01, 0x04, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x03, 0x04, 0x04, 0x05, 0x04, 0x04, 0x05, 0x04, 0x01, 0x01, 0x02, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x02, 0x03, 0x02, 0x05, 0x01, 0x05, 0x03, 0x03, 0x04, 0x01, 0x05, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x03, 0x04, 0x04, 0x05, 0x04, 0x04, 0x03, 0x04, 0x01, 0x01, 0x03, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x02, 0x03, 0x02, 0x05, 0x01, 0x05, 0x03, 0x03, 0x04, 0x01, 0x04, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x03, 0x04, 0x04, 0x05, 0x04, 0x04, 0x04, 0x04, 0x01, 0x01, 0x02, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x02, 0x03, 0x02, 0x05, 0x01, 0x05, 0x04, 0x03, 0x04, 0x01, 0x01, 0x04,
    0x01, 0x01, 0x03, 0x04, 0x03, 0x04, 0x04, 0x05, 0x04, 0x04, 0x04, 0x04, 0x01, 0x01, 0x01, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x02, 0x03, 0x02, 0x05, 0x01, 0x05, 0x03, 0x03, 0x04, 0x01, 0x01, 0x03,
    0x01, 0x01, 0x03, 0x04, 0x03, 0x04, 0x04, 0x05, 0x04, 0x04, 0x04, 0x04, 0x01, 0x01, 0x01, 0x03,
    0x01, 0x01, 0x03, 0x04, 0x03, 0x04, 0x03, 0x06, 0x01, 0x04, 0x05, 0x03, 0x04, 0x01, 0x01, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x04, 0x05, 0x05, 0x06, 0x03, 0x04, 0x04, 0x04, 0x01, 0x01, 0x05, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x02, 0x03, 0x02, 0x05, 0x01, 0x03, 0x04, 0x02, 0x03, 0x01, 0x01, 0x01,
    0x01, 0x01, 0x03, 0x04, 0x03, 0x04, 0x04, 0x05, 0x02, 0x03, 0x02, 0x03, 0x01, 0x01, 0x01, 0x01,
};

fn rel(value: u8) u16 {
    const signed: i8 = @bitCast(value);
    const wide: i16 = signed;
    return @bitCast(wide);
}

pub const Core = struct {
    bus: *const Bus,
    pc: u16 = 0,
    psw: u8 = 0,
    a: u8 = 0,
    x: u8 = 0,
    y: u8 = 0,
    sp: u8 = 0,
    halted: u8 = 0,
    opcode_saver: i32 = -1,
    cycle_counter: i32 = 0,
    hle_phase: Hle = .start,
    hle_next: Hle = .start,
    hle_load_addr: u16 = 0,
    hle_counter: u8 = 0,
    hle_hs: u8 = 0,
    hle_suck: u32 = 0,
    hle_temp: u8 = 0,

    pub fn reset(self: *Core) void {
        self.pc = 0xFFC0;
        self.a = 0;
        self.x = 0;
        self.y = 0;
        self.psw = I_FLAG;
        self.sp = 0xFF;
        self.halted = 0;
        self.opcode_saver = -1;
        self.cycle_counter = 0;
        self.hle_phase = .start;
        self.hle_next = .start;
        self.hle_load_addr = 0;
        self.hle_counter = 0;
        self.hle_hs = 0;
        self.hle_suck = 0;
        self.hle_temp = 0;
    }

    fn io(self: *Core) void {
        self.cycle_counter = self.cycle_counter -% 1;
        self.bus.io();
    }

    fn read_mem(self: *Core, address: u16) u8 {
        self.cycle_counter = self.cycle_counter -% 1;
        return self.bus.read(address);
    }

    fn write_mem(self: *Core, address: u16, value: u8) void {
        self.cycle_counter = self.cycle_counter -% 1;
        self.bus.write(address, value);
    }

    fn read_at_pc(self: *Core) u8 {
        self.cycle_counter = self.cycle_counter -% 1;
        return self.bus.read(self.pc);
    }

    fn fetch(self: *Core) u8 {
        const value = self.read_at_pc();
        self.pc = self.pc +% 1;
        return value;
    }

    fn dp_base(self: *Core) u16 {
        return @as(u16, self.psw & P_FLAG) << 3;
    }

    fn read_dp(self: *Core, address: u8) u8 {
        return self.read_mem(self.dp_base() | address);
    }

    fn write_dp(self: *Core, address: u8, value: u8) void {
        self.write_mem(self.dp_base() | address, value);
    }

    fn push(self: *Core, value: u8) void {
        self.write_mem(0x100 | @as(u16, self.sp), value);
        self.sp = self.sp -% 1;
    }

    fn pop(self: *Core) u8 {
        self.sp = self.sp +% 1;
        return self.read_mem(0x100 | @as(u16, self.sp));
    }

    fn set_zn(self: *Core, value: u8) void {
        self.psw = self.psw & ~(Z_FLAG | N_FLAG);
        self.psw = self.psw | (value & N_FLAG);
        if (value == 0) {
            self.psw = self.psw | Z_FLAG;
        }
    }

    fn set_zn16(self: *Core, value: u16) void {
        self.psw = self.psw & ~(Z_FLAG | N_FLAG);
        self.psw = self.psw | (@as(u8, @truncate(value >> 8)) & N_FLAG);
        if (value == 0) {
            self.psw = self.psw | Z_FLAG;
        }
    }

    fn get_reg(self: *Core, reg: Reg) u8 {
        return switch (reg) {
            .a => self.a,
            .x => self.x,
            .y => self.y,
            .sp => self.sp,
        };
    }

    fn set_reg(self: *Core, reg: Reg, value: u8) void {
        switch (reg) {
            .a => self.a = value,
            .x => self.x = value,
            .y => self.y = value,
            .sp => self.sp = value,
        }
    }

    fn alu(self: *Core, op: Alu, dest: u8, src: u8, flags: bool) u8 {
        const d: u32 = dest;
        const s: u32 = src;
        switch (op) {
            .adc => {
                const tmp: u32 = d +% s +% (self.psw & C_FLAG);
                self.psw = self.psw & ~(C_FLAG | V_FLAG | H_FLAG);
                self.psw = self.psw | (@as(u8, @truncate(tmp >> 8)) & C_FLAG);
                self.psw = self.psw | (@as(u8, @truncate(((~(d ^ s) & (d ^ tmp)) >> 1))) & V_FLAG);
                self.psw = self.psw | (@as(u8, @truncate((((d ^ s) ^ tmp) >> 1))) & H_FLAG);
                const result: u8 = @truncate(tmp);
                self.set_zn(result);
                return result;
            },
            .and_ => {
                const result = dest & src;
                self.set_zn(result);
                return result;
            },
            .cmp => {
                const tmp: u32 = d -% s;
                self.psw = self.psw & ~C_FLAG;
                self.psw = self.psw | (@as(u8, @truncate(~tmp >> 8)) & C_FLAG);
                self.set_zn(@truncate(tmp));
                return dest;
            },
            .eor => {
                const result = dest ^ src;
                self.set_zn(result);
                return result;
            },
            .mov => {
                if (flags) {
                    self.set_zn(src);
                }
                return src;
            },
            .or_ => {
                const result = dest | src;
                self.set_zn(result);
                return result;
            },
            .sbc => {
                const tmp: u32 = d -% s -% (~self.psw & C_FLAG);
                self.psw = self.psw & ~(C_FLAG | V_FLAG | H_FLAG);
                self.psw = self.psw | (@as(u8, @truncate(~tmp >> 8)) & C_FLAG);
                self.psw = self.psw | (@as(u8, @truncate((((d ^ s) & (d ^ tmp)) >> 1))) & V_FLAG);
                self.psw = self.psw | (@as(u8, @truncate((~((d ^ s) ^ tmp) >> 1))) & H_FLAG);
                const result: u8 = @truncate(tmp);
                self.set_zn(result);
                return result;
            },
        }
    }

    fn reg_apply(self: *Core, reg: Reg, op: Alu, src: u8) void {
        const value = self.alu(op, self.get_reg(reg), src, reg != .sp);
        self.set_reg(reg, value);
    }

    fn sop(self: *Core, op: SOp, arg: u8, mask: u8) u8 {
        switch (op) {
            .asl => {
                self.psw = self.psw & ~C_FLAG;
                self.psw = self.psw | (arg >> 7);
                const result = arg << 1;
                self.set_zn(result);
                return result;
            },
            .lsr => {
                self.psw = self.psw & ~C_FLAG;
                self.psw = self.psw | (arg & C_FLAG);
                const result = arg >> 1;
                self.set_zn(result);
                return result;
            },
            .rol => {
                const result = (arg << 1) | (self.psw & C_FLAG);
                self.psw = self.psw & ~C_FLAG;
                self.psw = self.psw | (arg >> 7);
                self.set_zn(result);
                return result;
            },
            .ror => {
                const result = (arg >> 1) | (self.psw << 7);
                self.psw = self.psw & ~C_FLAG;
                self.psw = self.psw | (arg & C_FLAG);
                self.set_zn(result);
                return result;
            },
            .dec => {
                const result = arg -% 1;
                self.set_zn(result);
                return result;
            },
            .inc => {
                const result = arg +% 1;
                self.set_zn(result);
                return result;
            },
            .clr1 => return arg & ~mask,
            .set1 => return arg | mask,
            .tclr1 => {
                self.set_zn(self.a -% arg);
                return arg & ~self.a;
            },
            .tset1 => {
                self.set_zn(self.a -% arg);
                return arg | self.a;
            },
        }
    }

    fn get_ead_dir(self: *Core) u8 {
        return self.fetch();
    }

    fn get_ead_dir_idx(self: *Core, index: u8) u8 {
        var d = self.fetch();
        d = d +% index;
        self.io();
        return d;
    }

    fn get_ea_indir_idx(self: *Core) u16 {
        var ead = self.get_ead_dir();
        var ea: u16 = self.read_dp(ead);
        ead = ead +% 1;
        ea = ea | (@as(u16, self.read_dp(ead)) << 8);
        ea = ea +% self.y;
        self.io();
        return ea;
    }

    fn get_ea_idx_indir(self: *Core) u16 {
        var ead = self.get_ead_dir();
        ead = ead +% self.x;
        self.io();
        var ea: u16 = self.read_dp(ead);
        ead = ead +% 1;
        ea = ea | (@as(u16, self.read_dp(ead)) << 8);
        return ea;
    }

    fn get_ea_abs(self: *Core) u16 {
        var ea: u16 = self.fetch();
        ea = ea | (@as(u16, self.fetch()) << 8);
        return ea;
    }

    fn get_ea_abs_idx(self: *Core, index: u8) u16 {
        var ea = self.get_ea_abs();
        ea = ea +% index;
        self.io();
        return ea;
    }

    fn instr_indir_indir(self: *Core, op: Alu) void {
        self.io();
        const src = self.read_dp(self.y);
        var tmp = self.read_dp(self.x);
        tmp = self.alu(op, tmp, src, false);
        if (op == .cmp) {
            self.io();
        } else {
            self.write_dp(self.x, tmp);
        }
    }

    fn instr_a_indir(self: *Core, op: Alu) void {
        self.io();
        const src = self.read_dp(self.x);
        self.reg_apply(.a, op, src);
    }

    fn instr_a_indir_idx(self: *Core, op: Alu) void {
        const ea = self.get_ea_indir_idx();
        const src = self.read_mem(ea);
        self.reg_apply(.a, op, src);
    }

    fn instr_a_idx_indir(self: *Core, op: Alu) void {
        const ea = self.get_ea_idx_indir();
        const src = self.read_mem(ea);
        self.reg_apply(.a, op, src);
    }

    fn instr_reg_abs(self: *Core, reg: Reg, op: Alu) void {
        const ea = self.get_ea_abs();
        const src = self.read_mem(ea);
        self.reg_apply(reg, op, src);
    }

    fn instr_reg_abs_idx(self: *Core, reg: Reg, index: u8, op: Alu) void {
        const ea = self.get_ea_abs_idx(index);
        const src = self.read_mem(ea);
        self.reg_apply(reg, op, src);
    }

    fn instr_reg_imm(self: *Core, reg: Reg, op: Alu) void {
        const src = self.fetch();
        self.reg_apply(reg, op, src);
    }

    fn instr_reg_reg(self: *Core, reg: Reg, src: u8, op: Alu) void {
        self.io();
        self.reg_apply(reg, op, src);
    }

    fn instr_reg_dir(self: *Core, reg: Reg, op: Alu) void {
        const ead = self.get_ead_dir();
        const src = self.read_dp(ead);
        self.reg_apply(reg, op, src);
    }

    fn instr_reg_dir_idx(self: *Core, reg: Reg, index: u8, op: Alu) void {
        const ead = self.get_ead_dir_idx(index);
        const src = self.read_dp(ead);
        self.reg_apply(reg, op, src);
    }

    fn instr_dir_dir(self: *Core, op: Alu) bool {
        var ead = self.get_ead_dir();
        const src = self.read_dp(ead);
        ead = self.get_ead_dir();
        var tmp: u8 = 0;
        if (op != .mov) {
            tmp = self.read_dp(ead);
        }
        tmp = self.alu(op, tmp, src, false);
        if (op == .mov) {
            if (self.cycle_counter < 1) {
                const faddr: u32 = self.dp_base() | ead;
                if ((faddr & 0x1FC) == 0xF4) {
                    self.opcode_saver = (@as(i32, ead) << 8) | @as(i32, tmp);
                    self.halted = 2;
                    return true;
                }
            }
        }
        if (op == .cmp) {
            self.io();
        } else {
            self.write_dp(ead, tmp);
        }
        return false;
    }

    fn instr_dir_idx_reg(self: *Core, index: u8, src: u8) void {
        const ead = self.get_ead_dir_idx(index);
        _ = self.read_dp(ead);
        self.write_dp(ead, src);
    }

    fn instr_dir_imm(self: *Core, op: Alu) void {
        const src = self.fetch();
        const ead = self.get_ead_dir();
        var tmp = self.read_dp(ead);
        tmp = self.alu(op, tmp, src, false);
        if (op == .cmp) {
            self.io();
        } else {
            self.write_dp(ead, tmp);
        }
    }

    fn instr_dir_reg(self: *Core, src: u8) void {
        const ead = self.get_ead_dir();
        _ = self.read_dp(ead);
        self.write_dp(ead, src);
    }

    fn instr_abs_idx_a(self: *Core, index: u8) void {
        const ea = self.get_ea_abs_idx(index);
        _ = self.read_mem(ea);
        self.write_mem(ea, self.a);
    }

    fn instr_abs_reg(self: *Core, src: u8) void {
        const ea = self.get_ea_abs();
        _ = self.read_mem(ea);
        self.write_mem(ea, src);
    }

    fn instr_sreg(self: *Core, reg: Reg, op: SOp) void {
        const value = self.sop(op, self.get_reg(reg), 0);
        self.set_reg(reg, value);
        self.io();
    }

    fn instr_sdir(self: *Core, op: SOp, mask: u8) void {
        const ead = self.get_ead_dir();
        var tmp = self.read_dp(ead);
        tmp = self.sop(op, tmp, mask);
        self.write_dp(ead, tmp);
    }

    fn instr_sdir_idx(self: *Core, op: SOp) void {
        const ead = self.get_ead_dir_idx(self.x);
        var tmp = self.read_dp(ead);
        tmp = self.sop(op, tmp, 0);
        self.write_dp(ead, tmp);
    }

    fn instr_sabs(self: *Core, op: SOp, dummy_read: bool) void {
        const ea = self.get_ea_abs();
        var tmp = self.read_mem(ea);
        if (dummy_read) {
            _ = self.read_mem(ea);
        }
        tmp = self.sop(op, tmp, 0);
        self.write_mem(ea, tmp);
    }

    fn bit_op(self: *Core, op: BitOp, bv: u8) void {
        switch (op) {
            .and1 => self.psw = self.psw & (0xFE | bv),
            .eor1 => self.psw = self.psw ^ bv,
            .mov1 => {
                self.psw = self.psw & ~C_FLAG;
                self.psw = self.psw | bv;
            },
            .or1 => self.psw = self.psw | bv,
        }
    }

    fn instr_c_mb(self: *Core, op: BitOp, invert: bool, dummy_io: bool) void {
        var ea: u16 = self.fetch();
        ea = ea | (@as(u16, self.fetch()) << 8);
        const wb: u3 = @intCast(ea >> 13);
        ea = ea & 0x1FFF;
        var data = self.read_mem(ea);
        if (invert) {
            data = ~data;
        }
        self.bit_op(op, (data >> wb) & 1);
        if (dummy_io) {
            self.io();
        }
    }

    fn instr_mb_c_mov1(self: *Core) void {
        var ea: u16 = self.fetch();
        ea = ea | (@as(u16, self.fetch()) << 8);
        const wb: u3 = @intCast(ea >> 13);
        ea = ea & 0x1FFF;
        var data = self.read_mem(ea);
        data = data & ~(@as(u8, 1) << wb);
        data = data | ((self.psw & C_FLAG) << wb);
        self.io();
        self.write_mem(ea, data);
    }

    fn instr_mb_not1(self: *Core) void {
        var ea: u16 = self.fetch();
        ea = ea | (@as(u16, self.fetch()) << 8);
        const wb: u3 = @intCast(ea >> 13);
        ea = ea & 0x1FFF;
        var data = self.read_mem(ea);
        data = data ^ (@as(u8, 1) << wb);
        self.write_mem(ea, data);
    }

    fn word_op(self: *Core, op: WordOp, dest: u16, src: u16) u16 {
        const d: u32 = dest;
        const s: u32 = src;
        switch (op) {
            .addw => {
                const tmp: u32 = d +% s;
                self.psw = self.psw & ~(C_FLAG | V_FLAG | H_FLAG);
                self.psw = self.psw | (@as(u8, @truncate(tmp >> 16)) & C_FLAG);
                self.psw = self.psw | (@as(u8, @truncate((~(d ^ s) & (d ^ tmp)) >> 9)) & V_FLAG);
                self.psw = self.psw | (@as(u8, @truncate(((d ^ s) ^ tmp) >> 9)) & H_FLAG);
                const result: u16 = @truncate(tmp);
                self.set_zn16(result);
                return result;
            },
            .cmpw => {
                const tmp: u32 = d -% s;
                self.psw = self.psw & ~C_FLAG;
                self.psw = self.psw | (@as(u8, @truncate(~tmp >> 16)) & C_FLAG);
                self.set_zn16(@truncate(tmp));
                return dest;
            },
            .movw => {
                self.set_zn16(src);
                return src;
            },
            .subw => {
                const tmp: u32 = d -% s;
                self.psw = self.psw & ~(C_FLAG | V_FLAG | H_FLAG);
                self.psw = self.psw | (@as(u8, @truncate(~tmp >> 16)) & C_FLAG);
                self.psw = self.psw | (@as(u8, @truncate(((d ^ s) & (d ^ tmp)) >> 9)) & V_FLAG);
                self.psw = self.psw | (@as(u8, @truncate(~((d ^ s) ^ tmp) >> 9)) & H_FLAG);
                const result: u16 = @truncate(tmp);
                self.set_zn16(result);
                return result;
            },
        }
    }

    fn instr_ya_dir(self: *Core, op: WordOp) void {
        var ead = self.get_ead_dir();
        var src: u16 = self.read_dp(ead);
        ead = ead +% 1;
        if (op != .cmpw) {
            self.io();
        }
        src = src | (@as(u16, self.read_dp(ead)) << 8);
        var ya: u16 = (@as(u16, self.y) << 8) | self.a;
        ya = self.word_op(op, ya, src);
        if (op != .cmpw) {
            self.a = @truncate(ya);
            self.y = @truncate(ya >> 8);
        }
    }

    fn instr_dir_ya_movw(self: *Core) void {
        var ead = self.get_ead_dir();
        _ = self.read_dp(ead);
        self.write_dp(ead, self.a);
        ead = ead +% 1;
        self.write_dp(ead, self.y);
    }

    fn instr_decw_incw(self: *Core, increment: bool) void {
        var ead = self.get_ead_dir();
        var tmp: u16 = self.read_dp(ead);
        if (increment) {
            tmp = tmp +% 1;
        } else {
            tmp = tmp -% 1;
        }
        self.write_dp(ead, @truncate(tmp));
        ead = ead +% 1;
        tmp = tmp +% (@as(u16, self.read_dp(ead)) << 8);
        self.write_dp(ead, @truncate(tmp >> 8));
        self.set_zn16(tmp);
    }

    fn branch(self: *Core, taken: bool) void {
        const r = self.fetch();
        if (taken) {
            self.io();
            self.io();
            self.pc = self.pc +% rel(r);
        }
    }

    fn instr_cbne(self: *Core, indexed: bool) void {
        var ead: u8 = 0;
        if (indexed) {
            ead = self.get_ead_dir_idx(self.x);
        } else {
            ead = self.get_ead_dir();
        }
        const tmp = self.read_dp(ead);
        const r = self.fetch();
        self.io();
        if (self.a != tmp) {
            self.io();
            self.io();
            self.pc = self.pc +% rel(r);
        }
    }

    fn instr_dbnz_y(self: *Core) void {
        const r = self.fetch();
        self.io();
        self.io();
        self.y = self.y -% 1;
        if (self.y != 0) {
            self.io();
            self.io();
            self.pc = self.pc +% rel(r);
        }
    }

    fn instr_dbnz_dir(self: *Core) void {
        const ead = self.get_ead_dir();
        var tmp = self.read_dp(ead);
        tmp = tmp -% 1;
        self.write_dp(ead, tmp);
        const r = self.fetch();
        if (tmp != 0) {
            self.io();
            self.io();
            self.pc = self.pc +% rel(r);
        }
    }

    fn instr_bbx(self: *Core, bit: u3, value: bool) void {
        const d = self.fetch();
        const tmp = self.read_dp(d);
        const r = self.fetch();
        self.io();
        const mask: u8 = @as(u8, 1) << bit;
        const expect: u8 = if (value) mask else 0;
        if ((tmp & mask) == expect) {
            self.io();
            self.io();
            self.pc = self.pc +% rel(r);
        }
    }

    fn instr_brk(self: *Core) void {
        self.push(@truncate(self.pc >> 8));
        self.push(@truncate(self.pc));
        self.push(self.psw);
        var target: u16 = self.read_mem(0xFFDE);
        target = target | (@as(u16, self.read_mem(0xFFDF)) << 8);
        self.pc = target;
        self.psw = (self.psw | B_FLAG) & ~I_FLAG;
        self.io();
        self.io();
    }

    fn instr_jmp(self: *Core) void {
        var target: u16 = self.fetch();
        target = target | (@as(u16, self.fetch()) << 8);
        self.pc = target;
    }

    fn instr_jmpii(self: *Core) void {
        var addr: u16 = self.fetch();
        addr = addr | (@as(u16, self.fetch()) << 8);
        self.io();
        addr = addr +% self.x;
        var target: u16 = self.read_mem(addr);
        addr = addr +% 1;
        target = target | (@as(u16, self.read_mem(addr)) << 8);
        self.pc = target;
    }

    fn instr_call(self: *Core) void {
        var target: u16 = self.fetch();
        target = target | (@as(u16, self.fetch()) << 8);
        self.io();
        self.push(@truncate(self.pc >> 8));
        self.push(@truncate(self.pc));
        self.io();
        self.io();
        self.pc = target;
    }

    fn instr_pcall(self: *Core) void {
        const target: u16 = 0xFF00 | @as(u16, self.fetch());
        self.io();
        self.io();
        self.push(@truncate(self.pc >> 8));
        self.push(@truncate(self.pc));
        self.pc = target;
    }

    fn instr_tcall(self: *Core, which: u16) void {
        const vec: u16 = 0xFFDE -% (which *% 2);
        self.push(@truncate(self.pc >> 8));
        self.push(@truncate(self.pc));
        self.io();
        var target: u16 = self.read_mem(vec);
        target = target | (@as(u16, self.read_mem(vec +% 1)) << 8);
        self.pc = target;
        self.io();
        self.io();
    }

    fn instr_ret(self: *Core) void {
        var target: u16 = self.pop();
        target = target | (@as(u16, self.pop()) << 8);
        self.pc = target;
        self.io();
        self.io();
    }

    fn instr_reti(self: *Core) void {
        self.psw = self.pop();
        self.instr_ret();
    }

    fn instr_pop(self: *Core, reg: ?Reg) void {
        self.io();
        const value = self.pop();
        if (reg) |r| {
            self.set_reg(r, value);
        } else {
            self.psw = value;
        }
        self.io();
    }

    fn instr_push(self: *Core, value: u8) void {
        self.io();
        self.push(value);
        self.io();
    }

    fn instr_xcn(self: *Core) void {
        self.a = (self.a >> 4) | (self.a << 4);
        self.set_zn(self.a);
        self.io();
        self.io();
        self.io();
        self.io();
    }

    fn instr_daa(self: *Core) void {
        if (self.a > 0x99 or (self.psw & C_FLAG) != 0) {
            self.a = self.a +% 0x60;
            self.psw = self.psw | C_FLAG;
        }
        if ((self.a & 0x0F) > 0x09 or (self.psw & H_FLAG) != 0) {
            self.a = self.a +% 0x06;
        }
        self.set_zn(self.a);
        self.io();
        self.io();
    }

    fn instr_das(self: *Core) void {
        if (self.a > 0x99 or (self.psw & C_FLAG) == 0) {
            self.a = self.a -% 0x60;
            self.psw = self.psw & ~C_FLAG;
        }
        if ((self.a & 0x0F) > 0x09 or (self.psw & H_FLAG) == 0) {
            self.a = self.a -% 0x06;
        }
        self.set_zn(self.a);
        self.io();
        self.io();
    }

    fn instr_div(self: *Core) void {
        const divisor_adj: u32 = @as(u32, self.x) << 24;
        var result: u32 = ((@as(u32, self.y) << 8) | self.a) << 15;
        self.psw = self.psw & ~H_FLAG;
        const diff: i32 = @as(i32, self.y & 0xF) - @as(i32, self.x & 0xF);
        const hbits: i32 = (~diff >> 1) & @as(i32, H_FLAG);
        self.psw = self.psw | @as(u8, @intCast(hbits));
        for (0..9) |_| {
            const c = (result >> 31) != 0;
            result = result << 1;
            if ((result >= divisor_adj) != c) {
                result = result -% (divisor_adj -% 1);
            }
        }
        self.a = @truncate(result);
        self.y = @truncate(result >> 24);
        self.set_zn(self.a);
        self.psw = self.psw & ~V_FLAG;
        self.psw = self.psw | (@as(u8, @truncate(result >> 2)) & V_FLAG);
        for (0..11) |_| {
            self.io();
        }
    }

    fn instr_mul(self: *Core) void {
        const result: u16 = @as(u16, self.y) *% self.a;
        self.a = @truncate(result);
        self.y = @truncate(result >> 8);
        self.set_zn(self.y);
        for (0..8) |_| {
            self.io();
        }
    }

    fn instr_flag(self: *Core, mask: u8, set: bool) void {
        self.io();
        if (set) {
            self.psw = self.psw | mask;
        } else {
            self.psw = self.psw & ~mask;
        }
    }

    fn math(self: *Core, op: Alu, low: u8) bool {
        switch (low) {
            0x19 => self.instr_indir_indir(op),
            0x08 => self.instr_reg_imm(.a, op),
            0x06 => self.instr_a_indir(op),
            0x17 => self.instr_a_indir_idx(op),
            0x07 => self.instr_a_idx_indir(op),
            0x04 => self.instr_reg_dir(.a, op),
            0x14 => self.instr_reg_dir_idx(.a, self.x, op),
            0x05 => self.instr_reg_abs(.a, op),
            0x15 => self.instr_reg_abs_idx(.a, self.x, op),
            0x16 => self.instr_reg_abs_idx(.a, self.y, op),
            0x09 => return self.instr_dir_dir(op),
            0x18 => self.instr_dir_imm(op),
            else => {},
        }
        return false;
    }

    fn is_math(low: u8) bool {
        return switch (low) {
            0x19, 0x08, 0x06, 0x17, 0x07, 0x04, 0x14, 0x05, 0x15, 0x16, 0x09, 0x18 => true,
            else => false,
        };
    }

    fn execute(self: *Core, opcode: u8) bool {
        if (opcode < 0xC0 and is_math(opcode & 0x1F)) {
            const op: Alu = switch (opcode >> 5) {
                0 => .or_,
                1 => .and_,
                2 => .eor,
                3 => .cmp,
                4 => .adc,
                else => .sbc,
            };
            return self.math(op, opcode & 0x1F);
        }
        switch (opcode) {
            0x00 => self.io(),
            0x20 => self.instr_flag(P_FLAG, false),
            0x60 => self.instr_flag(C_FLAG, false),
            0xE0 => self.instr_flag(V_FLAG | H_FLAG, false),
            0x40 => self.instr_flag(P_FLAG, true),
            0x80 => self.instr_flag(C_FLAG, true),
            0xED => {
                self.io();
                self.psw = self.psw ^ C_FLAG;
                self.io();
            },
            0xA0 => {
                self.io();
                self.psw = self.psw | I_FLAG;
                self.io();
            },
            0xC0 => {
                self.io();
                self.psw = self.psw & ~I_FLAG;
                self.io();
            },
            0x2F => self.branch(true),
            0x10 => self.branch((self.psw & N_FLAG) == 0),
            0x30 => self.branch((self.psw & N_FLAG) != 0),
            0x50 => self.branch((self.psw & V_FLAG) == 0),
            0x70 => self.branch((self.psw & V_FLAG) != 0),
            0x90 => self.branch((self.psw & C_FLAG) == 0),
            0xB0 => self.branch((self.psw & C_FLAG) != 0),
            0xD0 => self.branch((self.psw & Z_FLAG) == 0),
            0xF0 => self.branch((self.psw & Z_FLAG) != 0),
            0x03 => self.instr_bbx(0, true),
            0x23 => self.instr_bbx(1, true),
            0x43 => self.instr_bbx(2, true),
            0x63 => self.instr_bbx(3, true),
            0x83 => self.instr_bbx(4, true),
            0xA3 => self.instr_bbx(5, true),
            0xC3 => self.instr_bbx(6, true),
            0xE3 => self.instr_bbx(7, true),
            0x13 => self.instr_bbx(0, false),
            0x33 => self.instr_bbx(1, false),
            0x53 => self.instr_bbx(2, false),
            0x73 => self.instr_bbx(3, false),
            0x93 => self.instr_bbx(4, false),
            0xB3 => self.instr_bbx(5, false),
            0xD3 => self.instr_bbx(6, false),
            0xF3 => self.instr_bbx(7, false),
            0xDE => self.instr_cbne(true),
            0x2E => self.instr_cbne(false),
            0xFE => self.instr_dbnz_y(),
            0x6E => self.instr_dbnz_dir(),
            0x01, 0x11, 0x21, 0x31, 0x41, 0x51, 0x61, 0x71, 0x81, 0x91, 0xA1, 0xB1, 0xC1, 0xD1, 0xE1, 0xF1 => self.instr_tcall(opcode >> 4),
            0x3F => self.instr_call(),
            0x4F => self.instr_pcall(),
            0x6F => self.instr_ret(),
            0x7F => self.instr_reti(),
            0x0F => self.instr_brk(),
            0x1F => self.instr_jmpii(),
            0x5F => self.instr_jmp(),
            0xC8 => self.instr_reg_imm(.x, .cmp),
            0x3E => self.instr_reg_dir(.x, .cmp),
            0x1E => self.instr_reg_abs(.x, .cmp),
            0xAD => self.instr_reg_imm(.y, .cmp),
            0x7E => self.instr_reg_dir(.y, .cmp),
            0x5E => self.instr_reg_abs(.y, .cmp),
            0xAF => {
                self.io();
                self.io();
                self.write_dp(self.x, self.a);
                self.x = self.x +% 1;
            },
            0xC6 => {
                self.io();
                _ = self.read_dp(self.x);
                self.write_dp(self.x, self.a);
            },
            0xD7 => {
                const ea = self.get_ea_indir_idx();
                _ = self.read_mem(ea);
                self.write_mem(ea, self.a);
            },
            0xC7 => {
                const ea = self.get_ea_idx_indir();
                _ = self.read_mem(ea);
                self.write_mem(ea, self.a);
            },
            0xE8 => self.instr_reg_imm(.a, .mov),
            0xE6 => self.instr_a_indir(.mov),
            0xBF => {
                self.io();
                const src = self.read_dp(self.x);
                self.reg_apply(.a, .mov, src);
                self.io();
                self.x = self.x +% 1;
            },
            0xF7 => self.instr_a_indir_idx(.mov),
            0xE7 => self.instr_a_idx_indir(.mov),
            0x7D => self.instr_reg_reg(.a, self.x, .mov),
            0xDD => self.instr_reg_reg(.a, self.y, .mov),
            0xE4 => self.instr_reg_dir(.a, .mov),
            0xF4 => self.instr_reg_dir_idx(.a, self.x, .mov),
            0xE5 => self.instr_reg_abs(.a, .mov),
            0xF5 => self.instr_reg_abs_idx(.a, self.x, .mov),
            0xF6 => self.instr_reg_abs_idx(.a, self.y, .mov),
            0xBD => self.instr_reg_reg(.sp, self.x, .mov),
            0xCD => self.instr_reg_imm(.x, .mov),
            0x5D => self.instr_reg_reg(.x, self.a, .mov),
            0x9D => self.instr_reg_reg(.x, self.sp, .mov),
            0xF8 => self.instr_reg_dir(.x, .mov),
            0xF9 => self.instr_reg_dir_idx(.x, self.y, .mov),
            0xE9 => self.instr_reg_abs(.x, .mov),
            0x8D => self.instr_reg_imm(.y, .mov),
            0xFD => self.instr_reg_reg(.y, self.a, .mov),
            0xEB => self.instr_reg_dir(.y, .mov),
            0xFB => self.instr_reg_dir_idx(.y, self.x, .mov),
            0xEC => self.instr_reg_abs(.y, .mov),
            0xFA => return self.instr_dir_dir(.mov),
            0xD4 => self.instr_dir_idx_reg(self.x, self.a),
            0xDB => self.instr_dir_idx_reg(self.x, self.y),
            0xD9 => self.instr_dir_idx_reg(self.y, self.x),
            0x8F => {
                const src = self.fetch();
                const ead = self.get_ead_dir();
                _ = self.read_dp(ead);
                self.write_dp(ead, src);
            },
            0xC4 => self.instr_dir_reg(self.a),
            0xD8 => self.instr_dir_reg(self.x),
            0xCB => self.instr_dir_reg(self.y),
            0xD5 => self.instr_abs_idx_a(self.x),
            0xD6 => self.instr_abs_idx_a(self.y),
            0xC5 => self.instr_abs_reg(self.a),
            0xC9 => self.instr_abs_reg(self.x),
            0xCC => self.instr_abs_reg(self.y),
            0x7A => self.instr_ya_dir(.addw),
            0x5A => self.instr_ya_dir(.cmpw),
            0xBA => self.instr_ya_dir(.movw),
            0xDA => self.instr_dir_ya_movw(),
            0x9A => self.instr_ya_dir(.subw),
            0x1A => self.instr_decw_incw(false),
            0x3A => self.instr_decw_incw(true),
            0xAE => self.instr_pop(.a),
            0x8E => self.instr_pop(null),
            0xCE => self.instr_pop(.x),
            0xEE => self.instr_pop(.y),
            0x2D => self.instr_push(self.a),
            0x0D => self.instr_push(self.psw),
            0x4D => self.instr_push(self.x),
            0x6D => self.instr_push(self.y),
            0x0A => self.instr_c_mb(.or1, false, true),
            0x2A => self.instr_c_mb(.or1, true, true),
            0x4A => self.instr_c_mb(.and1, false, false),
            0x6A => self.instr_c_mb(.and1, true, false),
            0x8A => self.instr_c_mb(.eor1, false, true),
            0xAA => self.instr_c_mb(.mov1, false, false),
            0xCA => self.instr_mb_c_mov1(),
            0xEA => self.instr_mb_not1(),
            0x1C => self.instr_sreg(.a, .asl),
            0x0B => self.instr_sdir(.asl, 0),
            0x1B => self.instr_sdir_idx(.asl),
            0x0C => self.instr_sabs(.asl, false),
            0x3C => self.instr_sreg(.a, .rol),
            0x2B => self.instr_sdir(.rol, 0),
            0x3B => self.instr_sdir_idx(.rol),
            0x2C => self.instr_sabs(.rol, false),
            0x5C => self.instr_sreg(.a, .lsr),
            0x4B => self.instr_sdir(.lsr, 0),
            0x5B => self.instr_sdir_idx(.lsr),
            0x4C => self.instr_sabs(.lsr, false),
            0x7C => self.instr_sreg(.a, .ror),
            0x6B => self.instr_sdir(.ror, 0),
            0x7B => self.instr_sdir_idx(.ror),
            0x6C => self.instr_sabs(.ror, false),
            0x9C => self.instr_sreg(.a, .dec),
            0x1D => self.instr_sreg(.x, .dec),
            0xDC => self.instr_sreg(.y, .dec),
            0x8B => self.instr_sdir(.dec, 0),
            0x9B => self.instr_sdir_idx(.dec),
            0x8C => self.instr_sabs(.dec, false),
            0xBC => self.instr_sreg(.a, .inc),
            0x3D => self.instr_sreg(.x, .inc),
            0xFC => self.instr_sreg(.y, .inc),
            0xAB => self.instr_sdir(.inc, 0),
            0xBB => self.instr_sdir_idx(.inc),
            0xAC => self.instr_sabs(.inc, false),
            0x12 => self.instr_sdir(.clr1, 0x01),
            0x32 => self.instr_sdir(.clr1, 0x02),
            0x52 => self.instr_sdir(.clr1, 0x04),
            0x72 => self.instr_sdir(.clr1, 0x08),
            0x92 => self.instr_sdir(.clr1, 0x10),
            0xB2 => self.instr_sdir(.clr1, 0x20),
            0xD2 => self.instr_sdir(.clr1, 0x40),
            0xF2 => self.instr_sdir(.clr1, 0x80),
            0x02 => self.instr_sdir(.set1, 0x01),
            0x22 => self.instr_sdir(.set1, 0x02),
            0x42 => self.instr_sdir(.set1, 0x04),
            0x62 => self.instr_sdir(.set1, 0x08),
            0x82 => self.instr_sdir(.set1, 0x10),
            0xA2 => self.instr_sdir(.set1, 0x20),
            0xC2 => self.instr_sdir(.set1, 0x40),
            0xE2 => self.instr_sdir(.set1, 0x80),
            0x4E => self.instr_sabs(.tclr1, true),
            0x0E => self.instr_sabs(.tset1, true),
            0x9F => self.instr_xcn(),
            0xDF => self.instr_daa(),
            0xBE => self.instr_das(),
            0x9E => self.instr_div(),
            0xCF => self.instr_mul(),
            else => {},
        }
        return false;
    }

    fn begin_suck(self: *Core, count: u32, next: Hle) void {
        self.hle_suck = count;
        self.hle_next = next;
        self.hle_phase = .suck;
    }

    fn ipl_step(self: *Core) void {
        for (0..64) |_| {
            switch (self.hle_phase) {
                .start => {
                    if (self.pc == 0xFFCA) {
                        self.hle_phase = .skip_init;
                    } else {
                        self.psw = 0;
                        self.sp = 0xEF;
                        self.a = 0xEF;
                        self.hle_phase = .mi_loop;
                    }
                },
                .mi_loop => {
                    self.begin_suck(if (self.a == 0xEF) 7 else 8, .mi_dummy);
                },
                .suck => {
                    self.io();
                    self.hle_suck = self.hle_suck -% 1;
                    if (self.hle_suck == 0) {
                        self.hle_phase = self.hle_next;
                    }
                    return;
                },
                .mi_dummy => {
                    _ = self.read_mem(self.a);
                    self.hle_phase = .mi_write;
                    return;
                },
                .mi_write => {
                    self.write_mem(self.a, 0);
                    self.hle_phase = .mi_dec;
                    return;
                },
                .mi_dec => {
                    self.a = self.a -% 1;
                    if (self.a >= 1) {
                        self.hle_phase = .mi_loop;
                    } else {
                        self.hle_phase = .skip_init;
                    }
                },
                .skip_init => self.begin_suck(7, .f4_dummy),
                .f4_dummy => {
                    _ = self.read_mem(0xF4);
                    self.hle_phase = .f4_write;
                    return;
                },
                .f4_write => {
                    self.write_mem(0xF4, 0xAA);
                    self.hle_phase = .f5_suck;
                    return;
                },
                .f5_suck => self.begin_suck(3, .f5_dummy),
                .f5_dummy => {
                    _ = self.read_mem(0xF5);
                    self.hle_phase = .f5_write;
                    return;
                },
                .f5_write => {
                    self.write_mem(0xF5, 0xBB);
                    self.hle_phase = .pre_cc;
                    return;
                },
                .pre_cc => self.begin_suck(1, .cc_suck2),
                .cc_suck2 => self.begin_suck(2, .cc_read),
                .cc_read => {
                    self.a = self.read_mem(0xF4);
                    self.hle_phase = .cc_suck6;
                    return;
                },
                .cc_suck6 => self.begin_suck(6, .cc_check),
                .cc_check => {
                    if (self.a != 0xCC) {
                        self.hle_phase = .cc_suck2;
                    } else {
                        self.hle_phase = .big_loop;
                    }
                },
                .big_loop => {
                    self.a = self.read_mem(0xF6);
                    self.hle_load_addr = self.a;
                    self.hle_phase = .bl2;
                    return;
                },
                .bl2 => self.begin_suck(1, .bl3),
                .bl3 => {
                    self.a = self.read_mem(0xF7);
                    self.hle_load_addr = self.hle_load_addr | (@as(u16, self.a) << 8);
                    self.hle_phase = .bl4;
                    return;
                },
                .bl4 => self.begin_suck(2, .bl5),
                .bl5 => {
                    _ = self.read_mem(0x00);
                    self.hle_phase = .bl6;
                    return;
                },
                .bl6 => {
                    self.write_mem(0x00, @truncate(self.hle_load_addr));
                    self.hle_phase = .bl7;
                    return;
                },
                .bl7 => {
                    self.write_mem(0x01, @truncate(self.hle_load_addr >> 8));
                    self.hle_phase = .bl8;
                    return;
                },
                .bl8 => {
                    self.a = self.read_mem(0xF4);
                    self.hle_phase = .bl9;
                    return;
                },
                .bl9 => {
                    self.hle_hs = self.read_mem(0xF5);
                    self.hle_phase = .bl10;
                    return;
                },
                .bl10 => {
                    self.a = self.read_mem(0xF4);
                    self.hle_phase = .bl11;
                    return;
                },
                .bl11 => {
                    self.write_mem(0xF4, self.a);
                    self.hle_phase = .bl12;
                    return;
                },
                .bl12 => {
                    if (self.hle_hs == 0) {
                        self.hle_phase = .go_suck;
                    } else {
                        self.hle_phase = .cnt_read;
                    }
                },
                .go_suck => self.begin_suck(9, .go_r0),
                .go_r0 => {
                    self.hle_temp = self.read_mem(0x0000);
                    self.hle_phase = .go_r1;
                    return;
                },
                .go_r1 => {
                    self.hle_temp = self.read_mem(0x0001);
                    self.hle_phase = .go_final;
                    return;
                },
                .go_final => {
                    self.a = 0;
                    self.x = 0;
                    self.y = 0;
                    self.psw = (self.psw & H_FLAG) | 0x06;
                    self.pc = self.hle_load_addr;
                    self.halted = 0;
                    self.hle_phase = .start;
                    return;
                },
                .cnt_read => {
                    self.hle_counter = self.read_mem(0xF4);
                    self.hle_phase = .cnt_check;
                    return;
                },
                .cnt_check => {
                    if (self.hle_counter != 0) {
                        self.hle_phase = .cnt_read;
                    } else {
                        self.hle_phase = .small_loop;
                    }
                },
                .small_loop => self.begin_suck(4, .sl_read),
                .sl_read => {
                    self.a = self.read_mem(0xF4);
                    self.hle_phase = .sl_check;
                    return;
                },
                .sl_check => {
                    const diff = self.hle_counter -% self.a -% 1;
                    if ((diff & 0x80) == 0) {
                        self.hle_phase = .small_loop;
                    } else {
                        self.hle_phase = .sl_after;
                    }
                },
                .sl_after => {
                    if (self.hle_counter == self.a) {
                        self.hle_phase = .eq_suck4;
                    } else {
                        self.hle_phase = .big_loop;
                    }
                },
                .eq_suck4 => self.begin_suck(4, .eq_r5),
                .eq_r5 => {
                    self.a = self.read_mem(0xF5);
                    self.hle_phase = .eq_suck2;
                    return;
                },
                .eq_suck2 => self.begin_suck(2, .eq_r4),
                .eq_r4 => {
                    self.hle_temp = self.read_mem(0xF4);
                    self.hle_phase = .eq_w4;
                    return;
                },
                .eq_w4 => {
                    self.write_mem(0xF4, self.hle_temp);
                    self.hle_phase = .eq_suck2b;
                    return;
                },
                .eq_suck2b => self.begin_suck(2, .eq_r00),
                .eq_r00 => {
                    self.hle_temp = self.read_mem(0x00);
                    self.hle_load_addr = self.hle_temp;
                    self.hle_phase = .eq_r01;
                    return;
                },
                .eq_r01 => {
                    self.hle_temp = self.read_mem(0x01);
                    self.hle_load_addr = self.hle_load_addr | (@as(u16, self.hle_temp) << 8);
                    self.hle_phase = .eq_suck1;
                    return;
                },
                .eq_suck1 => self.begin_suck(1, .eq_dr),
                .eq_dr => {
                    _ = self.read_mem(self.hle_load_addr +% self.hle_counter);
                    self.hle_phase = .eq_w;
                    return;
                },
                .eq_w => {
                    self.write_mem(self.hle_load_addr +% self.hle_counter, self.a);
                    self.hle_counter = self.hle_counter +% 1;
                    self.hle_phase = .eq_post;
                    return;
                },
                .eq_post => {
                    if (self.hle_counter == 0) {
                        self.hle_phase = .wrap_suck6;
                    } else {
                        self.hle_phase = .suck4_sl;
                    }
                },
                .wrap_suck6 => self.begin_suck(6, .wrap_r1),
                .wrap_r1 => {
                    self.hle_temp = self.read_mem(0x01) +% 1;
                    self.hle_phase = .wrap_w1;
                    return;
                },
                .wrap_w1 => {
                    self.write_mem(0x01, self.hle_temp);
                    self.hle_phase = .suck4_sl;
                    return;
                },
                .suck4_sl => self.begin_suck(4, .small_loop),
            }
        }
    }

    fn halted_loop(self: *Core) bool {
        for (0..0x7FFFFFFF) |_| {
            if (self.cycle_counter <= 0) {
                return false;
            }
            if (self.pc >= 0xFFC0) {
                self.ipl_step();
                if (self.halted == 0) {
                    return true;
                }
            } else {
                self.io();
            }
        }
        return false;
    }

    fn run_real(self: *Core) void {
        var opcode: u8 = 0;
        var have_opcode = false;
        var resumed = false;
        if (self.halted != 0) {
            if ((self.halted & 2) != 0) {
                if (self.cycle_counter < 1) {
                    return;
                }
                const saved: u32 = @bitCast(self.opcode_saver);
                self.write_mem(@truncate(saved >> 8), @truncate(saved));
                self.halted = 0;
                self.opcode_saver = -1;
            } else {
                if (!self.halted_loop()) {
                    return;
                }
                resumed = true;
            }
        }
        if (!resumed and self.opcode_saver >= 0) {
            opcode = @intCast(self.opcode_saver);
            self.opcode_saver = -1;
            have_opcode = true;
        }
        for (0..0x7FFFFFFF) |_| {
            if (!have_opcode) {
                opcode = self.fetch();
            }
            have_opcode = false;
            if (self.cycle_counter < cycle_table[opcode]) {
                self.opcode_saver = opcode;
                return;
            }
            if (opcode == 0xEF or opcode == 0xFF) {
                self.halted = 1;
                if (!self.halted_loop()) {
                    return;
                }
                continue;
            }
            if (self.execute(opcode)) {
                return;
            }
        }
    }

    pub fn run(self: *Core, cycles: i32) void {
        self.cycle_counter = self.cycle_counter +% cycles;
        self.run_real();
    }
};
