const std = @import("std");

pub const ReadFn = *const fn (u32) u8;
pub const WriteFn = *const fn (u32, u8) void;

const N_FLAG: u8 = 0x80;
const V_FLAG: u8 = 0x40;
const M_FLAG: u8 = 0x20;
const X_FLAG: u8 = 0x10;
const D_FLAG: u8 = 0x08;
const I_FLAG: u8 = 0x04;
const Z_FLAG: u8 = 0x02;
const C_FLAG: u8 = 0x01;

pub const HALTED_WAI: u8 = 1;
pub const HALTED_STP: u8 = 2;
pub const HALTED_DMA: u8 = 4;

pub const IRQ_SOURCE_PPU: u8 = 0;
pub const IRQ_SOURCE_CART: u8 = 1;

fn empty_read(address: u32) u8 {
    _ = address;
    return 0;
}

fn empty_write(address: u32, value: u8) void {
    _ = address;
    _ = value;
}

pub const Misc = struct {
    timestamp: u32 = 0,
    next_event_ts: u32 = 0,
    running_mask: u32 = 0,
    pin_delay: u32 = 0,
    halted: u8 = 0,
    mdr: u8 = 0,
    combined_ni_state: u8 = 0,
    nmi_line_state: bool = false,
    previous_nmi_line_state: bool = false,
    multi_irq_state: u8 = 0,
    mem_select_cycles: u8 = 8,
    io_cycles: u32 = 6,
    vector_pull: bool = false,
    alt_read: ?ReadFn = null,
    alt_write: ?WriteFn = null,
    read_funcs: [256]ReadFn = @splat(&empty_read),
    write_funcs: [256]WriteFn = @splat(&empty_write),
    read_funcs_a: [256]ReadFn = @splat(&empty_read),
    write_funcs_a: [256]WriteFn = @splat(&empty_write),
    dm_read_funcs_b: [256]ReadFn = @splat(&empty_read),
    dm_write_funcs_b: [256]WriteFn = @splat(&empty_write),
    rw_index: *[256 * 65536 + 1]u8,
    run_dma: *const fn () void = &empty_run,
    handle_events: *const fn () void = &empty_run,

    pub fn read_a(self: *Misc, address: u32) u8 {
        const value = self.read_funcs_a[self.rw_index[address]](address);
        self.mdr = value;
        return value;
    }

    pub fn write_a(self: *Misc, address: u32, value: u8) void {
        self.mdr = value;
        self.write_funcs_a[self.rw_index[address]](address, value);
    }

    pub fn read_b(self: *Misc, address: u8) u8 {
        const value = self.dm_read_funcs_b[address](address);
        self.mdr = value;
        return value;
    }

    pub fn write_b(self: *Misc, address: u8, value: u8) void {
        self.mdr = value;
        self.dm_write_funcs_b[address](address, value);
    }

    pub fn cpu_read(self: *Misc, address: u32) u8 {
        if (self.alt_read) |f| {
            const alt = f(address);
            self.mdr = alt;
            return alt;
        }
        const value = self.read_funcs[self.rw_index[address]](address);
        self.mdr = value;
        return value;
    }

    pub fn cpu_write(self: *Misc, address: u32, value: u8) void {
        self.mdr = value;
        if (self.alt_write) |f| {
            f(address, value);
            return;
        }
        self.write_funcs[self.rw_index[address]](address, value);
    }

    pub fn cpu_io(self: *Misc) void {
        self.timestamp = self.timestamp +% self.io_cycles;
    }

    pub fn set_irq(self: *Misc, active: bool, source: u8) void {
        const bit: u8 = @as(u8, 1) << @intCast(source);
        self.multi_irq_state = self.multi_irq_state & ~bit;
        if (active) {
            self.multi_irq_state = self.multi_irq_state | bit;
        }
        self.combined_ni_state = self.combined_ni_state & ~@as(u8, 0x04);
        if (self.multi_irq_state != 0) {
            self.combined_ni_state = self.combined_ni_state | 0x04;
        }
    }

    pub fn set_nmi(self: *Misc, active: bool) void {
        if (active and !self.nmi_line_state) {
            self.combined_ni_state = self.combined_ni_state | 0x01;
        }
        self.nmi_line_state = active;
    }

    pub fn trigger_irq_nmi_delay_kludge(self: *Misc) void {
        self.pin_delay = self.pin_delay | 0x80;
    }

    pub fn exit(self: *Misc) void {
        self.running_mask = 0;
        self.next_event_ts = 0;
    }
};

fn empty_run() void {}

pub const Core = struct {
    pc: u16 = 0,
    pbr: u8 = 0,
    dbr_sl16: u32 = 0,
    s: u16 = 0,
    d: u16 = 0,
    c: u16 = 0,
    x: u16 = 0,
    y: u16 = 0,
    p: u8 = 0,
    e: bool = true,
    bus: *Misc,

    fn pcpbr(self: *const Core) u32 {
        return (@as(u32, self.pbr) << 16) | self.pc;
    }

    fn mem_read8(self: *Core, address: u32) u32 {
        return self.bus.cpu_read(address);
    }

    fn mem_write8(self: *Core, address: u32, value: u32) void {
        self.bus.cpu_write(address, @truncate(value));
    }

    fn mem_read(self: *Core, address: u32, wide: bool) u32 {
        var value: u32 = self.bus.cpu_read(address);
        if (wide) {
            value = value | (@as(u32, self.bus.cpu_read(address +% 1)) << 8);
        }
        return value;
    }

    fn mem_write(self: *Core, address: u32, value: u32, wide: bool) void {
        self.bus.cpu_write(address, @truncate(value));
        if (wide) {
            self.bus.cpu_write(address +% 1, @truncate(value >> 8));
        }
    }

    fn io(self: *Core) void {
        self.bus.cpu_io();
    }

    fn op_read(self: *Core, address: u32) u32 {
        return self.bus.cpu_read(address);
    }

    fn sample_irq(self: *Core) void {
        self.bus.pin_delay = ((@as(u32, self.p ^ I_FLAG)) | 0x01) & self.bus.combined_ni_state;
    }

    fn set_zn(self: *Core, value: u32, wide: bool) void {
        self.p = self.p & ~(Z_FLAG | N_FLAG);
        if (wide) {
            const word = value & 0xFFFF;
            if (word == 0) {
                self.p = self.p | Z_FLAG;
            }
            self.p = self.p | @as(u8, @truncate((word >> 8) & N_FLAG));
        } else {
            const byte = value & 0xFF;
            if (byte == 0) {
                self.p = self.p | Z_FLAG;
            }
            self.p = self.p | @as(u8, @truncate(byte & N_FLAG));
        }
    }

    fn push8(self: *Core, value: u32) void {
        self.mem_write8(self.s, value);
        self.s = self.s -% 1;
    }

    fn push(self: *Core, value: u32, wide: bool) void {
        if (wide) {
            self.mem_write8(self.s, value >> 8);
            self.s = self.s -% 1;
        }
        self.mem_write8(self.s, value);
        self.s = self.s -% 1;
    }

    fn pull8(self: *Core) u32 {
        self.s = self.s +% 1;
        return self.mem_read8(self.s);
    }

    fn pull(self: *Core, wide: bool) u32 {
        self.s = self.s +% 1;
        var value = self.mem_read8(self.s);
        if (wide) {
            self.s = self.s +% 1;
            value = value | (self.mem_read8(self.s) << 8);
        }
        return value;
    }

    fn accumulator(self: *const Core, wide: bool) u32 {
        if (wide) {
            return self.c;
        }
        return self.c & 0xFF;
    }

    fn set_accumulator(self: *Core, value: u32, wide: bool) void {
        if (wide) {
            self.c = @truncate(value);
        } else {
            self.c = (self.c & 0xFF00) | @as(u16, @truncate(value & 0xFF));
        }
    }

    fn vec_read(self: *Core, address: u32) u16 {
        self.bus.vector_pull = true;
        const value: u16 = @truncate(self.mem_read(address, true));
        self.bus.vector_pull = false;
        return value;
    }

    fn i_sequence(self: *Core, vector: u32) void {
        self.push8(self.pbr);
        self.push(self.pc, true);
        self.push8(self.p);
        self.p = (self.p & ~D_FLAG) | I_FLAG;
        self.pbr = 0;
        self.pc = self.vec_read(vector);
    }

    fn op_adc(self: *Core, arg: u32, wide: bool) void {
        const aa = self.accumulator(wide);
        var tmp: u32 = 0;
        const bits: u5 = if (wide) 16 else 8;
        if ((self.p & D_FLAG) != 0) {
            var a: u32 = (aa & 0x000F) + (arg & 0x000F) + (self.p & 1);
            var b: u32 = (aa & 0x00F0) + (arg & 0x00F0);
            self.p = self.p & ~(C_FLAG | V_FLAG);
            if (wide) {
                var c: u32 = (aa & 0x0F00) + (arg & 0x0F00);
                var d: u32 = (aa & 0xF000) + (arg & 0xF000);
                if (a > 0x0009) {
                    b = b + 0x0010;
                    a = a + 0x0006;
                }
                if (b > 0x0090) {
                    c = c + 0x0100;
                    b = b + 0x0060;
                }
                if (c > 0x0900) {
                    d = d + 0x1000;
                    c = c + 0x0600;
                }
                self.p = self.p | @as(u8, @truncate((((~(aa ^ arg)) & (aa ^ d)) >> (bits - 7)) & 0x40));
                if (d > 0x9000) {
                    self.p = self.p | C_FLAG;
                    d = d + 0x6000;
                }
                tmp = (a & 0x000F) | (b & 0x00F0) | (c & 0x0F00) | (d & 0xF000);
            } else {
                if (a > 0x0009) {
                    b = b + 0x0010;
                    a = a + 0x0006;
                }
                self.p = self.p | @as(u8, @truncate((((~(aa ^ arg)) & (aa ^ b)) >> (bits - 7)) & 0x40));
                if (b > 0x0090) {
                    self.p = self.p | C_FLAG;
                    b = b + 0x0060;
                }
                tmp = (a & 0x000F) | (b & 0x00F0);
            }
        } else {
            tmp = aa + arg + (self.p & 1);
            self.p = self.p & ~(C_FLAG | V_FLAG);
            self.p = self.p | @as(u8, @truncate((tmp >> bits) & 1));
            self.p = self.p | @as(u8, @truncate((((~(aa ^ arg)) & (aa ^ tmp)) >> (bits - 7)) & 0x40));
        }
        self.set_accumulator(tmp, wide);
        self.set_zn(self.accumulator(wide), wide);
    }

    fn op_sbc(self: *Core, arg_in: u32, wide: bool) void {
        const aa = self.accumulator(wide);
        const mask: u32 = if (wide) 0xFFFF else 0xFF;
        const arg = (~arg_in) & mask;
        const bits: u5 = if (wide) 16 else 8;
        var tmp: u32 = 0;
        if ((self.p & D_FLAG) != 0) {
            var a: u32 = (aa & 0x000F) + (arg & 0x000F) + (self.p & 1);
            var b: u32 = (aa & 0x00F0) + (arg & 0x00F0) + (a & 0x0010);
            self.p = self.p & ~(C_FLAG | V_FLAG);
            if (wide) {
                var c: u32 = (aa & 0x0F00) + (arg & 0x0F00) + (b & 0x0100);
                var d: u32 = (aa & 0xF000) + (arg & 0xF000) + (c & 0x1000);
                self.p = self.p | @as(u8, @truncate((d >> bits) & 1));
                if (a < 0x00010) {
                    a = a -% 0x0006;
                }
                if (b < 0x00100) {
                    b = b -% 0x0060;
                }
                if (c < 0x01000) {
                    c = c -% 0x0600;
                }
                self.p = self.p | @as(u8, @truncate((((~(aa ^ arg)) & (aa ^ d)) >> (bits - 7)) & 0x40));
                if (d < 0x10000) {
                    d = d -% 0x6000;
                }
                tmp = (a & 0x000F) | (b & 0x00F0) | (c & 0x0F00) | (d & 0xF000);
            } else {
                self.p = self.p | @as(u8, @truncate((b >> bits) & 1));
                if (a < 0x0010) {
                    a = a -% 0x0006;
                }
                self.p = self.p | @as(u8, @truncate((((~(aa ^ arg)) & (aa ^ b)) >> (bits - 7)) & 0x40));
                if (b < 0x0100) {
                    b = b -% 0x0060;
                }
                tmp = (a & 0x000F) | (b & 0x00F0);
            }
        } else {
            tmp = aa + arg + (self.p & 1);
            self.p = self.p & ~(C_FLAG | V_FLAG);
            self.p = self.p | @as(u8, @truncate((tmp >> bits) & 1));
            self.p = self.p | @as(u8, @truncate((((~(aa ^ arg)) & (aa ^ tmp)) >> (bits - 7)) & 0x40));
        }
        self.set_accumulator(tmp, wide);
        self.set_zn(self.accumulator(wide), wide);
    }

    fn op_compare(self: *Core, register: u32, arg: u32, wide: bool) void {
        const mask: u32 = if (wide) 0xFFFF else 0xFF;
        const tmp = (register & mask) -% arg;
        self.set_zn(tmp, wide);
        const bits: u5 = if (wide) 16 else 8;
        self.p = self.p & ~C_FLAG;
        self.p = self.p | @as(u8, @truncate(((tmp >> bits) & 1) ^ 1));
    }

    fn op_bit(self: *Core, arg: u32, wide: bool, immediate: bool) void {
        const aa = self.accumulator(wide);
        self.p = self.p & ~Z_FLAG;
        if ((aa & arg) == 0) {
            self.p = self.p | Z_FLAG;
        }
        if (!immediate) {
            self.p = self.p & ~(N_FLAG | V_FLAG);
            const shift: u5 = if (wide) 8 else 0;
            self.p = self.p | @as(u8, @truncate((arg >> shift) & (N_FLAG | V_FLAG)));
        }
    }

    fn rmw_asl(self: *Core, value: u32, wide: bool) u32 {
        const shift: u5 = if (wide) 15 else 7;
        self.p = self.p & ~C_FLAG;
        self.p = self.p | @as(u8, @truncate((value >> shift) & 1));
        const result = (value << 1) & (if (wide) @as(u32, 0xFFFF) else 0xFF);
        self.set_zn(result, wide);
        return result;
    }

    fn rmw_dec(self: *Core, value: u32, wide: bool) u32 {
        const result = (value -% 1) & (if (wide) @as(u32, 0xFFFF) else 0xFF);
        self.set_zn(result, wide);
        return result;
    }

    fn rmw_inc(self: *Core, value: u32, wide: bool) u32 {
        const result = (value +% 1) & (if (wide) @as(u32, 0xFFFF) else 0xFF);
        self.set_zn(result, wide);
        return result;
    }

    fn rmw_lsr(self: *Core, value: u32, wide: bool) u32 {
        self.p = self.p & ~C_FLAG;
        self.p = self.p | @as(u8, @truncate(value & 1));
        const result = value >> 1;
        self.set_zn(result, wide);
        return result;
    }

    fn rmw_rol(self: *Core, value: u32, wide: bool) u32 {
        const shift: u5 = if (wide) 15 else 7;
        const new_carry: u8 = @truncate((value >> shift) & 1);
        const result = ((value << 1) | (self.p & 1)) & (if (wide) @as(u32, 0xFFFF) else 0xFF);
        self.p = self.p & ~C_FLAG;
        self.p = self.p | new_carry;
        self.set_zn(result, wide);
        return result;
    }

    fn rmw_ror(self: *Core, value: u32, wide: bool) u32 {
        const shift: u5 = if (wide) 15 else 7;
        const new_carry: u8 = @truncate(value & 1);
        const result = (value >> 1) | ((@as(u32, self.p & 1)) << shift);
        self.p = self.p & ~C_FLAG;
        self.p = self.p | new_carry;
        self.set_zn(result, wide);
        return result;
    }

    fn rmw_trb(self: *Core, value: u32, wide: bool) u32 {
        const aa = self.accumulator(wide);
        self.p = self.p & ~Z_FLAG;
        if ((value & aa) == 0) {
            self.p = self.p | Z_FLAG;
        }
        return value & ~aa;
    }

    fn rmw_tsb(self: *Core, value: u32, wide: bool) u32 {
        const aa = self.accumulator(wide);
        self.p = self.p & ~Z_FLAG;
        if ((value & aa) == 0) {
            self.p = self.p | Z_FLAG;
        }
        return value | aa;
    }

    fn ea_ab(self: *Core) u32 {
        var ea = self.dbr_sl16;
        ea = ea | self.op_read(self.pcpbr());
        self.pc = self.pc +% 1;
        ea = ea | (self.op_read(self.pcpbr()) << 8);
        self.pc = self.pc +% 1;
        return ea;
    }

    fn ea_abi(self: *Core, index: u16, unconditional: bool) u32 {
        var ea = self.ea_ab();
        if (unconditional or (((ea +% index) ^ ea) & 0x100) != 0) {
            self.io();
        }
        ea = (ea +% index) & 0xFFFFFF;
        return ea;
    }

    fn ea_abl(self: *Core) u32 {
        var ea = self.op_read(self.pcpbr());
        self.pc = self.pc +% 1;
        ea = ea | (self.op_read(self.pcpbr()) << 8);
        self.pc = self.pc +% 1;
        ea = ea | (self.op_read(self.pcpbr()) << 16);
        self.pc = self.pc +% 1;
        return ea;
    }

    fn ea_dp(self: *Core) u16 {
        var ea: u16 = @truncate(self.op_read(self.pcpbr()));
        self.pc = self.pc +% 1;
        if ((self.d & 0xFF) != 0) {
            self.io();
        }
        ea = ea +% self.d;
        return ea;
    }

    fn ea_dpi(self: *Core, index: u16) u16 {
        var ea = self.ea_dp();
        self.io();
        ea = ea +% index;
        return ea;
    }

    fn ea_ind(self: *Core) u32 {
        var eadp = self.ea_dp();
        var ea = self.dbr_sl16;
        ea = ea | self.mem_read8(eadp);
        eadp = eadp +% 1;
        ea = ea | (self.mem_read8(eadp) << 8);
        return ea;
    }

    fn ea_indl(self: *Core) u32 {
        var eadp = self.ea_dp();
        var ea = self.mem_read8(eadp);
        eadp = eadp +% 1;
        ea = ea | (self.mem_read8(eadp) << 8);
        eadp = eadp +% 1;
        ea = ea | (self.mem_read8(eadp) << 16);
        return ea;
    }

    fn ea_ix(self: *Core) u32 {
        var eadp = self.ea_dpi(self.x);
        var ea = self.dbr_sl16;
        ea = ea | self.mem_read8(eadp);
        eadp = eadp +% 1;
        ea = ea | (self.mem_read8(eadp) << 8);
        return ea;
    }

    fn ea_iy(self: *Core, unconditional: bool) u32 {
        var ea = self.ea_ind();
        if (unconditional or (((ea +% self.y) ^ ea) & 0x100) != 0) {
            self.io();
        }
        ea = (ea +% self.y) & 0xFFFFFF;
        return ea;
    }

    fn ea_ily(self: *Core) u32 {
        var ea = self.ea_indl();
        ea = (ea +% self.y) & 0xFFFFFF;
        return ea;
    }

    fn ea_sr(self: *Core) u16 {
        var ea: u16 = @truncate(self.op_read(self.pcpbr()));
        self.pc = self.pc +% 1;
        self.io();
        ea = ea +% self.s;
        return ea;
    }

    fn ea_sriy(self: *Core) u32 {
        var easp = self.ea_sr();
        var ea = self.dbr_sl16;
        ea = ea | self.mem_read8(easp);
        easp = easp +% 1;
        ea = ea | (self.mem_read8(easp) << 8);
        self.io();
        ea = (ea +% self.y) & 0xFFFFFF;
        return ea;
    }

    fn effective_address(self: *Core, mode: Mode, wide_index: bool) u32 {
        switch (mode) {
            .dp => return self.ea_dp(),
            .dpx => return self.ea_dpi(self.x),
            .dpy => return self.ea_dpi(self.y),
            .ab => return self.ea_ab(),
            .abl => return self.ea_abl(),
            .abx => return self.ea_abi(self.x, wide_index),
            .abx_forced => return self.ea_abi(self.x, true),
            .ablx => return (self.ea_abl() +% self.x) & 0xFFFFFF,
            .aby => return self.ea_abi(self.y, wide_index),
            .aby_forced => return self.ea_abi(self.y, true),
            .ind => return self.ea_ind(),
            .indl => return self.ea_indl(),
            .ix => return self.ea_ix(),
            .iy => return self.ea_iy(wide_index),
            .iy_forced => return self.ea_iy(true),
            .ily => return self.ea_ily(),
            .sr => return self.ea_sr(),
            .sriy => return self.ea_sriy(),
        }
    }

    fn alu(self: *Core, kind: Alu, arg: u32, wide: bool) void {
        switch (kind) {
            .adc => self.op_adc(arg, wide),
            .and_op => {
                self.set_accumulator(self.accumulator(wide) & arg, wide);
                self.set_zn(self.accumulator(wide), wide);
            },
            .bit => self.op_bit(arg, wide, false),
            .bit_immediate => self.op_bit(arg, wide, true),
            .cmp => self.op_compare(self.c, arg, wide),
            .cpx => self.op_compare(self.x, arg, wide),
            .cpy => self.op_compare(self.y, arg, wide),
            .eor => {
                self.set_accumulator(self.accumulator(wide) ^ arg, wide);
                self.set_zn(self.accumulator(wide), wide);
            },
            .lda => {
                self.set_accumulator(arg, wide);
                self.set_zn(self.accumulator(wide), wide);
            },
            .ldx => {
                self.x = @truncate(arg);
                self.set_zn(self.x, wide);
            },
            .ldy => {
                self.y = @truncate(arg);
                self.set_zn(self.y, wide);
            },
            .ora => {
                self.set_accumulator(self.accumulator(wide) | arg, wide);
                self.set_zn(self.accumulator(wide), wide);
            },
            .sbc => self.op_sbc(arg, wide),
        }
    }

    fn is_index_kind(kind: Alu) bool {
        return kind == .cpx or kind == .cpy or kind == .ldx or kind == .ldy;
    }

    fn instr_load_immediate(self: *Core, kind: Alu) void {
        const wide = self.width_of(kind);
        var value = self.op_read(self.pcpbr());
        self.pc = self.pc +% 1;
        if (wide) {
            value = value | (self.op_read(self.pcpbr()) << 8);
            self.pc = self.pc +% 1;
        }
        self.alu(kind, value, wide);
    }

    fn width_of(self: *const Core, kind: Alu) bool {
        if (is_index_kind(kind)) {
            return (self.p & X_FLAG) == 0;
        }
        return (self.p & M_FLAG) == 0;
    }

    fn instr_load(self: *Core, mode: Mode, kind: Alu) void {
        const wide_index = (self.p & X_FLAG) == 0;
        const ea = self.effective_address(mode, wide_index);
        const wide = self.width_of(kind);
        const value = self.mem_read(ea, wide);
        self.alu(kind, value, wide);
    }

    fn instr_store(self: *Core, mode: Mode, kind: Store) void {
        const ea = self.effective_address(mode, true);
        var wide = (self.p & M_FLAG) == 0;
        var value: u32 = 0;
        switch (kind) {
            .sta => value = self.c,
            .stx => {
                value = self.x;
                wide = (self.p & X_FLAG) == 0;
            },
            .sty => {
                value = self.y;
                wide = (self.p & X_FLAG) == 0;
            },
            .stz => value = 0,
        }
        self.mem_write(ea, value, wide);
    }

    fn rmw_op(self: *Core, kind: Rmw, value: u32, wide: bool) u32 {
        switch (kind) {
            .asl => return self.rmw_asl(value, wide),
            .dec => return self.rmw_dec(value, wide),
            .inc => return self.rmw_inc(value, wide),
            .lsr => return self.rmw_lsr(value, wide),
            .rol => return self.rmw_rol(value, wide),
            .ror => return self.rmw_ror(value, wide),
            .trb => return self.rmw_trb(value, wide),
            .tsb => return self.rmw_tsb(value, wide),
        }
    }

    fn instr_rmw_accumulator(self: *Core, kind: Rmw) void {
        const wide = (self.p & M_FLAG) == 0;
        self.io();
        const result = self.rmw_op(kind, self.accumulator(wide), wide);
        self.set_accumulator(result, wide);
    }

    fn instr_rmw(self: *Core, mode: Mode, kind: Rmw) void {
        const wide = (self.p & M_FLAG) == 0;
        const ea = self.effective_address(mode, true);
        const value = self.mem_read(ea, wide);
        self.io();
        const result = self.rmw_op(kind, value, wide);
        if (wide) {
            self.mem_write8(ea +% 1, result >> 8);
        }
        self.mem_write8(ea, result);
    }

    fn instr_branch(self: *Core, condition: bool) void {
        const disp: u8 = @truncate(self.op_read(self.pcpbr()));
        self.pc = self.pc +% 1;
        if (condition) {
            self.io();
            const extended: u16 = @bitCast(@as(i16, @as(i8, @bitCast(disp))));
            self.pc = self.pc +% extended;
        }
    }

    fn truncate_indexes(self: *Core) void {
        if ((self.p & X_FLAG) != 0) {
            self.x = self.x & 0xFF;
            self.y = self.y & 0xFF;
        }
    }

    fn instr_block_move(self: *Core, increment: i16) void {
        self.dbr_sl16 = self.op_read(self.pcpbr()) << 16;
        self.pc = self.pc +% 1;
        const source_bank = self.op_read(self.pcpbr());
        self.pc = self.pc +% 1;
        const value = self.mem_read8((source_bank << 16) | self.x);
        self.mem_write8(self.dbr_sl16 | self.y, value);
        if ((self.p & X_FLAG) != 0) {
            self.x = @as(u16, @truncate(@as(u8, @truncate(self.x)) +% @as(u8, @truncate(@as(u16, @bitCast(increment))))));
            self.y = @as(u16, @truncate(@as(u8, @truncate(self.y)) +% @as(u8, @truncate(@as(u16, @bitCast(increment))))));
        } else {
            self.x = self.x +% @as(u16, @bitCast(increment));
            self.y = self.y +% @as(u16, @bitCast(increment));
        }
        self.io();
        self.io();
        self.c = self.c -% 1;
        if (self.c != 0xFFFF) {
            self.pc = self.pc -% 3;
        }
    }

    fn transfer_to_index(self: *Core, source: u16, destination: *u16) void {
        const wide = (self.p & X_FLAG) == 0;
        self.io();
        if (wide) {
            destination.* = source;
        } else {
            destination.* = source & 0xFF;
        }
        self.set_zn(destination.*, wide);
    }

    fn instr_stp(self: *Core) void {
        self.bus.halted = self.bus.halted | HALTED_STP;
        if (self.bus.timestamp < self.bus.next_event_ts) {
            self.bus.timestamp = self.bus.next_event_ts;
        }
    }

    fn instr_wai(self: *Core) void {
        self.sample_irq();
        if (self.bus.combined_ni_state == 0) {
            self.bus.halted = self.bus.halted | HALTED_WAI;
            if (self.bus.timestamp < self.bus.next_event_ts) {
                self.bus.timestamp = self.bus.next_event_ts;
            }
        }
    }

    fn execute(self: *Core, opcode: u32) void {
        const wide_m = (self.p & M_FLAG) == 0;
        const wide_x = (self.p & X_FLAG) == 0;
        switch (opcode) {
            0x00 => {
                _ = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                _ = self.op_read(self.pcpbr());
                self.i_sequence(0xFFE6);
                self.sample_irq();
            },
            0x02 => {
                _ = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                _ = self.op_read(self.pcpbr());
                self.i_sequence(0xFFE4);
                self.sample_irq();
            },
            0xEA => self.io(),
            0xDB => self.instr_stp(),
            0xCB => self.instr_wai(),
            0x42 => {
                _ = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
            },
            0x44 => self.instr_block_move(-1),
            0x54 => self.instr_block_move(1),
            0xF4 => {
                const ea: u32 = self.ea_ab() & 0xFFFF;
                self.push(ea, true);
            },
            0xD4 => {
                const ea: u32 = self.ea_ind() & 0xFFFF;
                self.push(ea, true);
            },
            0x62 => {
                var ea: u32 = self.ea_ab() & 0xFFFF;
                self.io();
                ea = (ea +% self.pc) & 0xFFFF;
                self.push(ea, true);
            },
            0x48 => {
                self.io();
                self.push(self.accumulator(wide_m), wide_m);
            },
            0x8B => {
                self.io();
                self.push8(self.dbr_sl16 >> 16);
            },
            0x0B => {
                self.io();
                self.push(self.d, true);
            },
            0x4B => {
                self.io();
                self.push8(self.pbr);
            },
            0x08 => {
                self.io();
                self.push8(self.p);
            },
            0xDA => {
                self.io();
                self.push(self.x, wide_x);
            },
            0x5A => {
                self.io();
                self.push(self.y, wide_x);
            },
            0x68 => {
                self.io();
                self.io();
                const value = self.pull(wide_m);
                self.set_accumulator(value, wide_m);
                self.set_zn(self.accumulator(wide_m), wide_m);
            },
            0xAB => {
                self.io();
                self.io();
                const value = self.pull8();
                self.set_zn(value, false);
                self.dbr_sl16 = value << 16;
            },
            0x2B => {
                self.io();
                self.io();
                self.d = @truncate(self.pull(true));
                self.set_zn(self.d, true);
            },
            0x28 => {
                self.io();
                self.io();
                self.p = @truncate(self.pull8());
                self.truncate_indexes();
            },
            0xFA => {
                self.io();
                self.io();
                self.x = @truncate(self.pull(wide_x));
                self.set_zn(self.x, wide_x);
            },
            0x7A => {
                self.io();
                self.io();
                self.y = @truncate(self.pull(wide_x));
                self.set_zn(self.y, wide_x);
            },
            0x4C => {
                var npc: u32 = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                npc = npc | (self.op_read(self.pcpbr()) << 8);
                self.pc = @truncate(npc);
            },
            0x6C => {
                var ea: u32 = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                ea = ea | (self.op_read(self.pcpbr()) << 8);
                self.pc = @truncate(self.mem_read(ea, true));
            },
            0x7C => {
                var ea: u16 = @truncate(self.op_read(self.pcpbr()));
                self.pc = self.pc +% 1;
                ea = ea | @as(u16, @truncate(self.op_read(self.pcpbr()) << 8));
                self.io();
                ea = ea +% self.x;
                var npc: u32 = self.mem_read8((@as(u32, self.pbr) << 16) | ea);
                ea = ea +% 1;
                npc = npc | (self.mem_read8((@as(u32, self.pbr) << 16) | ea) << 8);
                self.pc = @truncate(npc);
            },
            0x5C => {
                var npc: u32 = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                npc = npc | (self.op_read(self.pcpbr()) << 8);
                self.pc = self.pc +% 1;
                self.pbr = @truncate(self.op_read(self.pcpbr()));
                self.pc = @truncate(npc);
            },
            0xDC => {
                var ea: u32 = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                ea = ea | (self.op_read(self.pcpbr()) << 8);
                self.pc = @truncate(self.mem_read(ea, true));
                self.pbr = @truncate(self.mem_read8((ea +% 2) & 0xFFFFFF));
            },
            0x22 => {
                var npc: u32 = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                npc = npc | (self.op_read(self.pcpbr()) << 8);
                self.pc = self.pc +% 1;
                self.push8(self.pbr);
                self.io();
                self.pbr = @truncate(self.op_read(self.pcpbr()));
                self.push(self.pc, true);
                self.pc = @truncate(npc);
            },
            0x20 => {
                var npc: u32 = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                npc = npc | (self.op_read(self.pcpbr()) << 8);
                self.io();
                self.push(self.pc, true);
                self.pc = @truncate(npc);
            },
            0xFC => {
                var ea: u16 = @truncate(self.op_read(self.pcpbr()));
                self.pc = self.pc +% 1;
                self.push(self.pc, true);
                ea = ea | @as(u16, @truncate(self.op_read(self.pcpbr()) << 8));
                self.io();
                ea = ea +% self.x;
                var npc: u32 = self.mem_read8((@as(u32, self.pbr) << 16) | ea);
                ea = ea +% 1;
                npc = npc | (self.mem_read8((@as(u32, self.pbr) << 16) | ea) << 8);
                self.pc = @truncate(npc);
            },
            0x40 => {
                self.io();
                self.io();
                self.p = @truncate(self.pull8());
                self.pc = @truncate(self.pull(true));
                self.pbr = @truncate(self.pull8());
                self.truncate_indexes();
                self.sample_irq();
            },
            0x6B => {
                self.io();
                self.io();
                self.pc = @truncate(self.pull(true) +% 1);
                self.pbr = @truncate(self.pull8());
            },
            0x60 => {
                self.io();
                self.io();
                self.pc = @truncate(self.pull(true) +% 1);
                self.io();
            },
            0x69 => self.instr_load_immediate(.adc),
            0x29 => self.instr_load_immediate(.and_op),
            0xC9 => self.instr_load_immediate(.cmp),
            0x49 => self.instr_load_immediate(.eor),
            0xA9 => self.instr_load_immediate(.lda),
            0x09 => self.instr_load_immediate(.ora),
            0xE9 => self.instr_load_immediate(.sbc),
            0x89 => self.instr_load_immediate(.bit_immediate),
            0xE0 => self.instr_load_immediate(.cpx),
            0xC0 => self.instr_load_immediate(.cpy),
            0xA2 => self.instr_load_immediate(.ldx),
            0xA0 => self.instr_load_immediate(.ldy),
            else => self.execute_memory(opcode),
        }
    }

    fn execute_memory(self: *Core, opcode: u32) void {
        switch (opcode) {
            0x65 => self.instr_load(.dp, .adc),
            0x75 => self.instr_load(.dpx, .adc),
            0x6D => self.instr_load(.ab, .adc),
            0x6F => self.instr_load(.abl, .adc),
            0x7D => self.instr_load(.abx, .adc),
            0x7F => self.instr_load(.ablx, .adc),
            0x79 => self.instr_load(.aby, .adc),
            0x72 => self.instr_load(.ind, .adc),
            0x67 => self.instr_load(.indl, .adc),
            0x61 => self.instr_load(.ix, .adc),
            0x71 => self.instr_load(.iy, .adc),
            0x77 => self.instr_load(.ily, .adc),
            0x63 => self.instr_load(.sr, .adc),
            0x73 => self.instr_load(.sriy, .adc),
            0x25 => self.instr_load(.dp, .and_op),
            0x35 => self.instr_load(.dpx, .and_op),
            0x2D => self.instr_load(.ab, .and_op),
            0x2F => self.instr_load(.abl, .and_op),
            0x3D => self.instr_load(.abx, .and_op),
            0x3F => self.instr_load(.ablx, .and_op),
            0x39 => self.instr_load(.aby, .and_op),
            0x32 => self.instr_load(.ind, .and_op),
            0x27 => self.instr_load(.indl, .and_op),
            0x21 => self.instr_load(.ix, .and_op),
            0x31 => self.instr_load(.iy, .and_op),
            0x37 => self.instr_load(.ily, .and_op),
            0x23 => self.instr_load(.sr, .and_op),
            0x33 => self.instr_load(.sriy, .and_op),
            0xC5 => self.instr_load(.dp, .cmp),
            0xD5 => self.instr_load(.dpx, .cmp),
            0xCD => self.instr_load(.ab, .cmp),
            0xCF => self.instr_load(.abl, .cmp),
            0xDD => self.instr_load(.abx, .cmp),
            0xDF => self.instr_load(.ablx, .cmp),
            0xD9 => self.instr_load(.aby, .cmp),
            0xD2 => self.instr_load(.ind, .cmp),
            0xC7 => self.instr_load(.indl, .cmp),
            0xC1 => self.instr_load(.ix, .cmp),
            0xD1 => self.instr_load(.iy, .cmp),
            0xD7 => self.instr_load(.ily, .cmp),
            0xC3 => self.instr_load(.sr, .cmp),
            0xD3 => self.instr_load(.sriy, .cmp),
            0x45 => self.instr_load(.dp, .eor),
            0x55 => self.instr_load(.dpx, .eor),
            0x4D => self.instr_load(.ab, .eor),
            0x4F => self.instr_load(.abl, .eor),
            0x5D => self.instr_load(.abx, .eor),
            0x5F => self.instr_load(.ablx, .eor),
            0x59 => self.instr_load(.aby, .eor),
            0x52 => self.instr_load(.ind, .eor),
            0x47 => self.instr_load(.indl, .eor),
            0x41 => self.instr_load(.ix, .eor),
            0x51 => self.instr_load(.iy, .eor),
            0x57 => self.instr_load(.ily, .eor),
            0x43 => self.instr_load(.sr, .eor),
            0x53 => self.instr_load(.sriy, .eor),
            0xA5 => self.instr_load(.dp, .lda),
            0xB5 => self.instr_load(.dpx, .lda),
            0xAD => self.instr_load(.ab, .lda),
            0xAF => self.instr_load(.abl, .lda),
            0xBD => self.instr_load(.abx, .lda),
            0xBF => self.instr_load(.ablx, .lda),
            0xB9 => self.instr_load(.aby, .lda),
            0xB2 => self.instr_load(.ind, .lda),
            0xA7 => self.instr_load(.indl, .lda),
            0xA1 => self.instr_load(.ix, .lda),
            0xB1 => self.instr_load(.iy, .lda),
            0xB7 => self.instr_load(.ily, .lda),
            0xA3 => self.instr_load(.sr, .lda),
            0xB3 => self.instr_load(.sriy, .lda),
            0x05 => self.instr_load(.dp, .ora),
            0x15 => self.instr_load(.dpx, .ora),
            0x0D => self.instr_load(.ab, .ora),
            0x0F => self.instr_load(.abl, .ora),
            0x1D => self.instr_load(.abx, .ora),
            0x1F => self.instr_load(.ablx, .ora),
            0x19 => self.instr_load(.aby, .ora),
            0x12 => self.instr_load(.ind, .ora),
            0x07 => self.instr_load(.indl, .ora),
            0x01 => self.instr_load(.ix, .ora),
            0x11 => self.instr_load(.iy, .ora),
            0x17 => self.instr_load(.ily, .ora),
            0x03 => self.instr_load(.sr, .ora),
            0x13 => self.instr_load(.sriy, .ora),
            0xE5 => self.instr_load(.dp, .sbc),
            0xF5 => self.instr_load(.dpx, .sbc),
            0xED => self.instr_load(.ab, .sbc),
            0xEF => self.instr_load(.abl, .sbc),
            0xFD => self.instr_load(.abx, .sbc),
            0xFF => self.instr_load(.ablx, .sbc),
            0xF9 => self.instr_load(.aby, .sbc),
            0xF2 => self.instr_load(.ind, .sbc),
            0xE7 => self.instr_load(.indl, .sbc),
            0xE1 => self.instr_load(.ix, .sbc),
            0xF1 => self.instr_load(.iy, .sbc),
            0xF7 => self.instr_load(.ily, .sbc),
            0xE3 => self.instr_load(.sr, .sbc),
            0xF3 => self.instr_load(.sriy, .sbc),
            0x85 => self.instr_store(.dp, .sta),
            0x95 => self.instr_store(.dpx, .sta),
            0x8D => self.instr_store(.ab, .sta),
            0x8F => self.instr_store(.abl, .sta),
            0x9D => self.instr_store(.abx_forced, .sta),
            0x9F => self.instr_store(.ablx, .sta),
            0x99 => self.instr_store(.aby_forced, .sta),
            0x92 => self.instr_store(.ind, .sta),
            0x87 => self.instr_store(.indl, .sta),
            0x81 => self.instr_store(.ix, .sta),
            0x91 => self.instr_store(.iy_forced, .sta),
            0x97 => self.instr_store(.ily, .sta),
            0x83 => self.instr_store(.sr, .sta),
            0x93 => self.instr_store(.sriy, .sta),
            0x24 => self.instr_load(.dp, .bit),
            0x34 => self.instr_load(.dpx, .bit),
            0x2C => self.instr_load(.ab, .bit),
            0x3C => self.instr_load(.abx, .bit),
            0xE4 => self.instr_load(.dp, .cpx),
            0xEC => self.instr_load(.ab, .cpx),
            0xC4 => self.instr_load(.dp, .cpy),
            0xCC => self.instr_load(.ab, .cpy),
            0xA6 => self.instr_load(.dp, .ldx),
            0xB6 => self.instr_load(.dpy, .ldx),
            0xAE => self.instr_load(.ab, .ldx),
            0xBE => self.instr_load(.aby, .ldx),
            0xA4 => self.instr_load(.dp, .ldy),
            0xB4 => self.instr_load(.dpx, .ldy),
            0xAC => self.instr_load(.ab, .ldy),
            0xBC => self.instr_load(.abx, .ldy),
            0x86 => self.instr_store(.dp, .stx),
            0x96 => self.instr_store(.dpy, .stx),
            0x8E => self.instr_store(.ab, .stx),
            0x84 => self.instr_store(.dp, .sty),
            0x94 => self.instr_store(.dpx, .sty),
            0x8C => self.instr_store(.ab, .sty),
            0x64 => self.instr_store(.dp, .stz),
            0x74 => self.instr_store(.dpx, .stz),
            0x9C => self.instr_store(.ab, .stz),
            0x9E => self.instr_store(.abx_forced, .stz),
            0x0A => self.instr_rmw_accumulator(.asl),
            0x06 => self.instr_rmw(.dp, .asl),
            0x16 => self.instr_rmw(.dpx, .asl),
            0x0E => self.instr_rmw(.ab, .asl),
            0x1E => self.instr_rmw(.abx_forced, .asl),
            0x3A => self.instr_rmw_accumulator(.dec),
            0xC6 => self.instr_rmw(.dp, .dec),
            0xD6 => self.instr_rmw(.dpx, .dec),
            0xCE => self.instr_rmw(.ab, .dec),
            0xDE => self.instr_rmw(.abx_forced, .dec),
            0x1A => self.instr_rmw_accumulator(.inc),
            0xE6 => self.instr_rmw(.dp, .inc),
            0xF6 => self.instr_rmw(.dpx, .inc),
            0xEE => self.instr_rmw(.ab, .inc),
            0xFE => self.instr_rmw(.abx_forced, .inc),
            0x4A => self.instr_rmw_accumulator(.lsr),
            0x46 => self.instr_rmw(.dp, .lsr),
            0x56 => self.instr_rmw(.dpx, .lsr),
            0x4E => self.instr_rmw(.ab, .lsr),
            0x5E => self.instr_rmw(.abx_forced, .lsr),
            0x2A => self.instr_rmw_accumulator(.rol),
            0x26 => self.instr_rmw(.dp, .rol),
            0x36 => self.instr_rmw(.dpx, .rol),
            0x2E => self.instr_rmw(.ab, .rol),
            0x3E => self.instr_rmw(.abx_forced, .rol),
            0x6A => self.instr_rmw_accumulator(.ror),
            0x66 => self.instr_rmw(.dp, .ror),
            0x76 => self.instr_rmw(.dpx, .ror),
            0x6E => self.instr_rmw(.ab, .ror),
            0x7E => self.instr_rmw(.abx_forced, .ror),
            0x14 => self.instr_rmw(.dp, .trb),
            0x1C => self.instr_rmw(.ab, .trb),
            0x04 => self.instr_rmw(.dp, .tsb),
            0x0C => self.instr_rmw(.ab, .tsb),
            else => self.execute_register(opcode),
        }
    }

    fn execute_register(self: *Core, opcode: u32) void {
        const wide_m = (self.p & M_FLAG) == 0;
        const wide_x = (self.p & X_FLAG) == 0;
        switch (opcode) {
            0xE8 => {
                self.io();
                self.x = @truncate(if (wide_x) self.x +% 1 else (self.x +% 1) & 0xFF);
                self.set_zn(self.x, wide_x);
            },
            0xC8 => {
                self.io();
                self.y = @truncate(if (wide_x) self.y +% 1 else (self.y +% 1) & 0xFF);
                self.set_zn(self.y, wide_x);
            },
            0xCA => {
                self.io();
                self.x = @truncate(if (wide_x) self.x -% 1 else (self.x -% 1) & 0xFF);
                self.set_zn(self.x, wide_x);
            },
            0x88 => {
                self.io();
                self.y = @truncate(if (wide_x) self.y -% 1 else (self.y -% 1) & 0xFF);
                self.set_zn(self.y, wide_x);
            },
            0x90 => self.instr_branch((self.p & C_FLAG) == 0),
            0xB0 => self.instr_branch((self.p & C_FLAG) != 0),
            0xF0 => self.instr_branch((self.p & Z_FLAG) != 0),
            0x30 => self.instr_branch((self.p & N_FLAG) != 0),
            0xD0 => self.instr_branch((self.p & Z_FLAG) == 0),
            0x10 => self.instr_branch((self.p & N_FLAG) == 0),
            0x80 => self.instr_branch(true),
            0x50 => self.instr_branch((self.p & V_FLAG) == 0),
            0x70 => self.instr_branch((self.p & V_FLAG) != 0),
            0x82 => {
                var disp: u16 = @truncate(self.op_read(self.pcpbr()));
                self.pc = self.pc +% 1;
                disp = disp | @as(u16, @truncate(self.op_read(self.pcpbr()) << 8));
                self.pc = self.pc +% 1;
                self.io();
                self.pc = self.pc +% disp;
            },
            0xAA => self.transfer_to_index(self.c, &self.x),
            0xA8 => self.transfer_to_index(self.c, &self.y),
            0x5B => {
                self.io();
                self.d = self.c;
                self.set_zn(self.d, true);
            },
            0x1B => {
                self.io();
                if (self.e) {
                    self.s = 0x100 | (self.c & 0xFF);
                } else {
                    self.s = self.c;
                }
            },
            0x7B => {
                self.io();
                self.c = self.d;
                self.set_zn(self.c, true);
            },
            0x3B => {
                self.io();
                self.c = self.s;
                self.set_zn(self.c, true);
            },
            0xBA => self.transfer_to_index(self.s, &self.x),
            0x8A => {
                self.io();
                self.set_accumulator(self.x, wide_m);
                self.set_zn(self.accumulator(wide_m), wide_m);
            },
            0x9A => {
                self.io();
                if (self.e) {
                    self.s = 0x100 | (self.x & 0xFF);
                } else {
                    self.s = self.x;
                }
            },
            0x9B => self.transfer_to_index(self.x, &self.y),
            0x98 => {
                self.io();
                self.set_accumulator(self.y, wide_m);
                self.set_zn(self.accumulator(wide_m), wide_m);
            },
            0xBB => self.transfer_to_index(self.y, &self.x),
            0xEB => {
                const tmp = self.c >> 8;
                self.io();
                self.io();
                self.c = (self.c << 8) | tmp;
                self.set_zn(self.c, false);
            },
            0xFB => {
                const new_e = (self.p & C_FLAG) != 0;
                self.p = self.p & ~C_FLAG;
                if (self.e) {
                    self.p = self.p | 1;
                }
                self.e = new_e;
                self.io();
            },
            0x18 => {
                self.io();
                self.p = self.p & ~C_FLAG;
            },
            0xD8 => {
                self.io();
                self.p = self.p & ~D_FLAG;
            },
            0x58 => {
                self.io();
                self.p = self.p & ~I_FLAG;
            },
            0xB8 => {
                self.io();
                self.p = self.p & ~V_FLAG;
            },
            0x38 => {
                self.io();
                self.p = self.p | C_FLAG;
            },
            0xF8 => {
                self.io();
                self.p = self.p | D_FLAG;
            },
            0x78 => {
                self.io();
                self.p = self.p | I_FLAG;
            },
            0xC2 => {
                const tmp: u8 = @truncate(self.op_read(self.pcpbr()));
                self.pc = self.pc +% 1;
                self.io();
                self.p = self.p & ~tmp;
            },
            0xE2 => {
                const tmp: u8 = @truncate(self.op_read(self.pcpbr()));
                self.pc = self.pc +% 1;
                self.io();
                self.p = self.p | tmp;
                self.truncate_indexes();
            },
            else => {},
        }
    }

    pub fn power(self: *Core) void {
        self.e = true;
        self.d = 0;
        self.dbr_sl16 = 0;
        self.pc = 0;
        self.pbr = 0;
        self.s = 0;
        self.p = 0;
        self.x = 0;
        self.y = 0;
        self.c = 0;
    }

    pub fn reset(self: *Core) void {
        self.e = true;
        self.d = 0;
        self.dbr_sl16 = 0;
        self.pbr = 0;
        self.s = 0x01FD;
        self.p = M_FLAG | X_FLAG | I_FLAG;
        self.pc = self.vec_read(0xFFFC);
    }

    pub fn cpu_reset(self: *Core, powering_up: bool) void {
        self.bus.halted = 0;
        self.bus.mdr = 0;
        self.bus.combined_ni_state = self.bus.combined_ni_state & ~@as(u8, 0x01);
        if (powering_up) {
            self.power();
        }
        self.bus.pin_delay = 0x40;
    }

    pub fn run(self: *Core) void {
        const bus = self.bus;
        bus.running_mask = 0xFFFFFFFF;
        for (0..std.math.maxInt(usize)) |_| {
            if (bus.running_mask == 0) {
                break;
            }
            if (bus.halted != 0) {
                if ((bus.halted & HALTED_DMA) != 0) {
                    bus.run_dma();
                }
                if (bus.halted != 0 and (bus.halted & HALTED_DMA) == 0) {
                    if ((bus.halted & HALTED_WAI) != 0 and bus.combined_ni_state != 0) {
                        self.sample_irq();
                        self.io();
                        self.io();
                        self.io();
                        bus.halted = 0;
                    } else if (bus.timestamp < bus.next_event_ts) {
                        bus.timestamp = bus.next_event_ts;
                    }
                }
            }
            for (0..std.math.maxInt(usize)) |_| {
                if (bus.timestamp >= bus.next_event_ts) {
                    break;
                }
                const pin = bus.pin_delay;
                if (pin != 0) {
                    if ((pin & 0xC1) == 0) {
                        _ = self.op_read(self.pcpbr());
                        self.io();
                        self.i_sequence(0xFFEE);
                        bus.pin_delay = 0;
                    } else if ((pin & 0x40) != 0) {
                        self.reset();
                        bus.pin_delay = 0;
                    } else if ((pin & 0x01) != 0) {
                        _ = self.op_read(self.pcpbr());
                        self.io();
                        self.i_sequence(0xFFEA);
                        bus.combined_ni_state = bus.combined_ni_state & ~@as(u8, 0x01);
                        bus.pin_delay = 0;
                    } else {
                        self.sample_irq();
                        const opcode = self.op_read(self.pcpbr());
                        self.pc = self.pc +% 1;
                        if ((self.p & M_FLAG) != 0 and opcode == 0xA9) {
                            bus.pin_delay = 0;
                        }
                        if ((self.p & X_FLAG) != 0 and opcode == 0xA2) {
                            bus.pin_delay = 0;
                        }
                        self.execute(opcode);
                    }
                    continue;
                }
                self.sample_irq();
                const opcode = self.op_read(self.pcpbr());
                self.pc = self.pc +% 1;
                self.execute(opcode);
            }
            bus.handle_events();
        }
    }
};

pub const Mode = enum { dp, dpx, dpy, ab, abl, abx, abx_forced, ablx, aby, aby_forced, ind, indl, ix, iy, iy_forced, ily, sr, sriy };
pub const Alu = enum { adc, and_op, bit, bit_immediate, cmp, cpx, cpy, eor, lda, ldx, ldy, ora, sbc };
pub const Store = enum { sta, stx, sty, stz };
pub const Rmw = enum { asl, dec, inc, lsr, rol, ror, trb, tsb };
