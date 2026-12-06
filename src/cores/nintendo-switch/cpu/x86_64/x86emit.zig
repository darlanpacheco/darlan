pub const RAX: u4 = 0;
pub const RCX: u4 = 1;
pub const RDX: u4 = 2;
pub const RBX: u4 = 3;
pub const RSP: u4 = 4;
pub const RBP: u4 = 5;
pub const RSI: u4 = 6;
pub const RDI: u4 = 7;
pub const R8: u4 = 8;
pub const R9: u4 = 9;
pub const R10: u4 = 10;
pub const R11: u4 = 11;
pub const R12: u4 = 12;
pub const R13: u4 = 13;
pub const R14: u4 = 14;
pub const R15: u4 = 15;

pub const CC_O: u4 = 0;
pub const CC_NO: u4 = 1;
pub const CC_B: u4 = 2;
pub const CC_AE: u4 = 3;
pub const CC_E: u4 = 4;
pub const CC_NE: u4 = 5;
pub const CC_BE: u4 = 6;
pub const CC_A: u4 = 7;
pub const CC_S: u4 = 8;
pub const CC_NS: u4 = 9;
pub const CC_P: u4 = 10;
pub const CC_NP: u4 = 11;
pub const CC_L: u4 = 12;
pub const CC_GE: u4 = 13;
pub const CC_LE: u4 = 14;
pub const CC_G: u4 = 15;

pub const ADD: u8 = 0;
pub const OR: u8 = 1;
pub const ADC: u8 = 2;
pub const SBB: u8 = 3;
pub const AND: u8 = 4;
pub const SUB: u8 = 5;
pub const XOR: u8 = 6;
pub const CMP: u8 = 7;

pub const ROL: u8 = 0;
pub const ROR: u8 = 1;
pub const SHL: u8 = 4;
pub const SHR: u8 = 5;
pub const SAR: u8 = 7;

pub const NOT: u8 = 2;
pub const NEG: u8 = 3;
pub const MUL: u8 = 4;
pub const IMUL1: u8 = 5;
pub const DIV: u8 = 6;
pub const IDIV: u8 = 7;

pub const Mem = struct {
    base: u4,
    index: u4 = 0,
    has_index: bool = false,
    scale: u2 = 0,
    disp: i32 = 0,
};

pub fn mem(base: u4, disp: i32) Mem {
    return .{ .base = base, .disp = disp };
}

pub fn mem_index(base: u4, index: u4, scale: u2, disp: i32) Mem {
    return .{ .base = base, .index = index, .has_index = true, .scale = scale, .disp = disp };
}

pub const Emitter = struct {
    code: [*]u8,
    pos: usize,
    limit: usize,
    overflow: bool = false,
    base: usize = 0,

    pub fn address_of(self: *Emitter, at: usize) usize {
        return self.base + at;
    }

    pub fn jmp_abs(self: *Emitter, target: usize) void {
        self.put(0xE9);
        const distance: i64 = @as(i64, @intCast(target)) - @as(i64, @intCast(self.base + self.pos + 4));
        self.put32(@bitCast(@as(i32, @intCast(distance))));
    }

    pub fn jcc_abs(self: *Emitter, cc: u4, target: usize) void {
        self.put(0x0F);
        self.put(0x80 + @as(u8, cc));
        const distance: i64 = @as(i64, @intCast(target)) - @as(i64, @intCast(self.base + self.pos + 4));
        self.put32(@bitCast(@as(i32, @intCast(distance))));
    }

    pub fn jmp_mem(self: *Emitter, m: Mem) void {
        self.op_mem(0, false, &.{0xFF}, 4, m, false);
    }

    pub fn put(self: *Emitter, value: u8) void {
        if (self.pos >= self.limit) {
            self.overflow = true;
            return;
        }
        self.code[self.pos] = value;
        self.pos = self.pos + 1;
    }

    pub fn put32(self: *Emitter, value: u32) void {
        for (0..4) |i| {
            self.put(@truncate(value >> @as(u5, @intCast(i * 8))));
        }
    }

    pub fn put64(self: *Emitter, value: u64) void {
        for (0..8) |i| {
            self.put(@truncate(value >> @as(u6, @intCast(i * 8))));
        }
    }

    fn rex(self: *Emitter, w: bool, reg: u4, index: u4, base: u4, force: bool) void {
        const value: u8 = 0x40 | (@as(u8, @intFromBool(w)) << 3) | (@as(u8, reg >> 3) << 2) | (@as(u8, index >> 3) << 1) | @as(u8, base >> 3);
        if (value != 0x40 or force) {
            self.put(value);
        }
    }

    fn modrm_mem(self: *Emitter, reg: u4, m: Mem) void {
        const reg_bits: u8 = @as(u8, reg & 7) << 3;
        const need_sib = m.has_index or (m.base & 7) == 4;
        const small = m.disp >= -128 and m.disp <= 127;
        const no_disp = m.disp == 0 and (m.base & 7) != 5;
        var mod: u8 = 0x80;
        if (no_disp) {
            mod = 0x00;
        } else if (small) {
            mod = 0x40;
        }
        if (need_sib) {
            self.put(mod | reg_bits | 4);
            const index_bits: u8 = if (m.has_index) @as(u8, m.index & 7) else 4;
            self.put((@as(u8, m.scale) << 6) | (index_bits << 3) | @as(u8, m.base & 7));
        } else {
            self.put(mod | reg_bits | @as(u8, m.base & 7));
        }
        if (mod == 0x40) {
            self.put(@bitCast(@as(i8, @intCast(m.disp))));
        } else if (mod == 0x80) {
            self.put32(@bitCast(m.disp));
        }
    }

    fn modrm_reg(self: *Emitter, reg: u4, rm: u4) void {
        self.put(0xC0 | (@as(u8, reg & 7) << 3) | @as(u8, rm & 7));
    }

    fn op_mem(self: *Emitter, prefix: u8, w: bool, opcode: []const u8, reg: u4, m: Mem, force: bool) void {
        if (prefix != 0) {
            self.put(prefix);
        }
        self.rex(w, reg, if (m.has_index) m.index else 0, m.base, force);
        for (opcode) |byte| {
            self.put(byte);
        }
        self.modrm_mem(reg, m);
    }

    fn op_reg(self: *Emitter, prefix: u8, w: bool, opcode: []const u8, reg: u4, rm: u4, force: bool) void {
        if (prefix != 0) {
            self.put(prefix);
        }
        self.rex(w, reg, 0, rm, force);
        for (opcode) |byte| {
            self.put(byte);
        }
        self.modrm_reg(reg, rm);
    }

    pub fn mov_rr(self: *Emitter, w: bool, dst: u4, src: u4) void {
        self.op_reg(0, w, &.{0x89}, src, dst, false);
    }

    pub fn load(self: *Emitter, size: u32, dst: u4, m: Mem) void {
        switch (size) {
            1 => self.op_mem(0, false, &.{ 0x0F, 0xB6 }, dst, m, false),
            2 => self.op_mem(0, false, &.{ 0x0F, 0xB7 }, dst, m, false),
            4 => self.op_mem(0, false, &.{0x8B}, dst, m, false),
            else => self.op_mem(0, true, &.{0x8B}, dst, m, false),
        }
    }

    pub fn load_signed(self: *Emitter, size: u32, w: bool, dst: u4, m: Mem) void {
        switch (size) {
            1 => self.op_mem(0, w, &.{ 0x0F, 0xBE }, dst, m, false),
            2 => self.op_mem(0, w, &.{ 0x0F, 0xBF }, dst, m, false),
            4 => self.op_mem(0, true, &.{0x63}, dst, m, false),
            else => self.op_mem(0, true, &.{0x8B}, dst, m, false),
        }
    }

    pub fn store(self: *Emitter, size: u32, m: Mem, src: u4) void {
        switch (size) {
            1 => self.op_mem(0, false, &.{0x88}, src, m, src >= 4),
            2 => self.op_mem(0x66, false, &.{0x89}, src, m, false),
            4 => self.op_mem(0, false, &.{0x89}, src, m, false),
            else => self.op_mem(0, true, &.{0x89}, src, m, false),
        }
    }

    pub fn store_imm32(self: *Emitter, m: Mem, value: i32) void {
        self.op_mem(0, true, &.{0xC7}, 0, m, false);
        self.put32(@bitCast(value));
    }

    pub fn store_imm32_dword(self: *Emitter, m: Mem, value: u32) void {
        self.op_mem(0, false, &.{0xC7}, 0, m, false);
        self.put32(value);
    }

    pub fn store_imm8(self: *Emitter, m: Mem, value: u8) void {
        self.op_mem(0, false, &.{0xC6}, 0, m, false);
        self.put(value);
    }

    pub fn cmp_imm8(self: *Emitter, m: Mem, value: u8) void {
        self.op_mem(0, false, &.{0x80}, 7, m, false);
        self.put(value);
    }

    pub fn movzx_rr(self: *Emitter, size: u32, dst: u4, src: u4) void {
        if (size == 1) {
            self.op_reg(0, false, &.{ 0x0F, 0xB6 }, dst, src, src >= 4);
        } else if (size == 2) {
            self.op_reg(0, false, &.{ 0x0F, 0xB7 }, dst, src, false);
        } else {
            self.mov_rr(false, dst, src);
        }
    }

    pub fn movsx_rr(self: *Emitter, size: u32, w: bool, dst: u4, src: u4) void {
        if (size == 1) {
            self.op_reg(0, w, &.{ 0x0F, 0xBE }, dst, src, src >= 4);
        } else if (size == 2) {
            self.op_reg(0, w, &.{ 0x0F, 0xBF }, dst, src, false);
        } else if (size == 4) {
            self.op_reg(0, true, &.{0x63}, dst, src, false);
        } else {
            self.mov_rr(true, dst, src);
        }
    }

    pub fn mov_ri(self: *Emitter, dst: u4, value: u64) void {
        if (value <= 0xFFFFFFFF) {
            self.rex(false, 0, 0, dst, false);
            self.put(0xB8 | (@as(u8, dst) & 7));
            self.put32(@truncate(value));
        } else if (@as(i64, @bitCast(value)) >= -0x80000000 and @as(i64, @bitCast(value)) < 0) {
            self.rex(true, 0, 0, dst, false);
            self.put(0xC7);
            self.put(0xC0 | (@as(u8, dst) & 7));
            self.put32(@truncate(value));
        } else {
            self.rex(true, 0, 0, dst, false);
            self.put(0xB8 | (@as(u8, dst) & 7));
            self.put64(value);
        }
    }

    pub fn alu_rr(self: *Emitter, op: u8, w: bool, dst: u4, src: u4) void {
        self.op_reg(0, w, &.{op * 8 + 1}, src, dst, false);
    }

    pub fn alu_rm(self: *Emitter, op: u8, w: bool, dst: u4, m: Mem) void {
        self.op_mem(0, w, &.{op * 8 + 3}, dst, m, false);
    }

    pub fn alu_mr(self: *Emitter, op: u8, w: bool, m: Mem, src: u4) void {
        self.op_mem(0, w, &.{op * 8 + 1}, src, m, false);
    }

    pub fn alu_ri(self: *Emitter, op: u8, w: bool, dst: u4, value: i32) void {
        if (value >= -128 and value <= 127) {
            self.op_reg(0, w, &.{0x83}, @intCast(op), dst, false);
            self.put(@bitCast(@as(i8, @intCast(value))));
        } else {
            self.op_reg(0, w, &.{0x81}, @intCast(op), dst, false);
            self.put32(@bitCast(value));
        }
    }

    pub fn alu_mi(self: *Emitter, op: u8, w: bool, m: Mem, value: i32) void {
        if (value >= -128 and value <= 127) {
            self.op_mem(0, w, &.{0x83}, @intCast(op), m, false);
            self.put(@bitCast(@as(i8, @intCast(value))));
        } else {
            self.op_mem(0, w, &.{0x81}, @intCast(op), m, false);
            self.put32(@bitCast(value));
        }
    }

    pub fn test_rr(self: *Emitter, w: bool, a: u4, b: u4) void {
        self.op_reg(0, w, &.{0x85}, b, a, false);
    }

    pub fn test_ri(self: *Emitter, w: bool, a: u4, value: u32) void {
        self.op_reg(0, w, &.{0xF7}, 0, a, false);
        self.put32(value);
    }

    pub fn shift_ri(self: *Emitter, kind: u8, w: bool, reg: u4, amount: u8) void {
        if (amount == 1) {
            self.op_reg(0, w, &.{0xD1}, @intCast(kind), reg, false);
        } else {
            self.op_reg(0, w, &.{0xC1}, @intCast(kind), reg, false);
            self.put(amount);
        }
    }

    pub fn shift_cl(self: *Emitter, kind: u8, w: bool, reg: u4) void {
        self.op_reg(0, w, &.{0xD3}, @intCast(kind), reg, false);
    }

    pub fn unary(self: *Emitter, kind: u8, w: bool, reg: u4) void {
        self.op_reg(0, w, &.{0xF7}, @intCast(kind), reg, false);
    }

    pub fn imul_rr(self: *Emitter, w: bool, dst: u4, src: u4) void {
        self.op_reg(0, w, &.{ 0x0F, 0xAF }, dst, src, false);
    }

    pub fn setcc(self: *Emitter, cc: u4, reg: u4) void {
        self.op_reg(0, false, &.{ 0x0F, 0x90 + @as(u8, cc) }, 0, reg, reg >= 4);
    }

    pub fn setcc_mem(self: *Emitter, cc: u4, m: Mem) void {
        self.op_mem(0, false, &.{ 0x0F, 0x90 + @as(u8, cc) }, 0, m, false);
    }

    pub fn cmov(self: *Emitter, cc: u4, w: bool, dst: u4, src: u4) void {
        self.op_reg(0, w, &.{ 0x0F, 0x40 + @as(u8, cc) }, dst, src, false);
    }

    pub fn lock_cmpxchg(self: *Emitter, size: u32, m: Mem, src: u4) void {
        if (size == 2) {
            self.put(0x66);
        }
        const opcode: u8 = if (size == 1) 0xB0 else 0xB1;
        self.op_mem(0xF0, size == 8, &.{ 0x0F, opcode }, src, m, size == 1 and src >= 4);
    }

    pub fn align_link_site(self: *Emitter) void {
        for (0..3) |_| {
            if (((self.base + self.pos + 1) & 3) == 0) {
                break;
            }
            self.put(0x90);
        }
    }

    pub fn mfence(self: *Emitter) void {
        self.put(0x0F);
        self.put(0xAE);
        self.put(0xF0);
    }

    pub fn lea(self: *Emitter, w: bool, dst: u4, m: Mem) void {
        self.op_mem(0, w, &.{0x8D}, dst, m, false);
    }

    pub fn bswap(self: *Emitter, w: bool, reg: u4) void {
        self.rex(w, 0, 0, reg, false);
        self.put(0x0F);
        self.put(0xC8 | (@as(u8, reg) & 7));
    }

    pub fn bsr(self: *Emitter, w: bool, dst: u4, src: u4) void {
        self.op_reg(0, w, &.{ 0x0F, 0xBD }, dst, src, false);
    }

    pub fn popcnt(self: *Emitter, w: bool, dst: u4, src: u4) void {
        self.op_reg(0xF3, w, &.{ 0x0F, 0xB8 }, dst, src, false);
    }

    pub fn shrd_ri(self: *Emitter, w: bool, dst: u4, src: u4, amount: u8) void {
        self.op_reg(0, w, &.{ 0x0F, 0xAC }, src, dst, false);
        self.put(amount);
    }

    pub fn sign_extend_accumulator(self: *Emitter, w: bool) void {
        if (w) {
            self.put(0x48);
        }
        self.put(0x99);
    }

    pub fn movups_load(self: *Emitter, xmm: u4, m: Mem) void {
        self.op_mem(0, false, &.{ 0x0F, 0x10 }, xmm, m, false);
    }

    pub fn movups_store(self: *Emitter, m: Mem, xmm: u4) void {
        self.op_mem(0, false, &.{ 0x0F, 0x11 }, xmm, m, false);
    }

    pub fn sse_mem(self: *Emitter, prefix: u8, opcode: u8, reg: u4, m: Mem) void {
        self.op_mem(prefix, false, &.{ 0x0F, opcode }, reg, m, false);
    }

    pub fn sse_reg(self: *Emitter, prefix: u8, w: bool, opcode: u8, reg: u4, rm: u4) void {
        self.op_reg(prefix, w, &.{ 0x0F, opcode }, reg, rm, false);
    }

    pub fn sse38_reg(self: *Emitter, prefix: u8, opcode: u8, reg: u4, rm: u4) void {
        self.op_reg(prefix, false, &.{ 0x0F, 0x38, opcode }, reg, rm, false);
    }

    pub fn sse_reg_imm(self: *Emitter, prefix: u8, opcode: u8, reg: u4, rm: u4, imm: u8) void {
        self.op_reg(prefix, false, &.{ 0x0F, opcode }, reg, rm, false);
        self.put(imm);
    }

    pub fn sse3a_reg_imm(self: *Emitter, prefix: u8, opcode: u8, reg: u4, rm: u4, imm: u8) void {
        self.op_reg(prefix, false, &.{ 0x0F, 0x3A, opcode }, reg, rm, false);
        self.put(imm);
    }

    pub fn vfma231(self: *Emitter, double: bool, negate: bool, dst: u4, a: u4, b: u4) void {
        self.put(0xC4);
        self.put(0xE2);
        self.put((if (double) @as(u8, 0x80) else 0) | (@as(u8, ~a & 0xF) << 3) | 0x01);
        self.put(if (negate) 0xBC else 0xB8);
        self.put(0xC0 | (@as(u8, dst & 7) << 3) | (b & 7));
    }

    pub fn movq_from_xmm(self: *Emitter, w: bool, gpr: u4, xmm: u4) void {
        self.op_reg(0x66, w, &.{ 0x0F, 0x7E }, xmm, gpr, false);
    }

    pub fn movq_to_xmm(self: *Emitter, w: bool, xmm: u4, gpr: u4) void {
        self.op_reg(0x66, w, &.{ 0x0F, 0x6E }, xmm, gpr, false);
    }

    pub fn push(self: *Emitter, reg: u4) void {
        self.rex(false, 0, 0, reg, false);
        self.put(0x50 | (@as(u8, reg) & 7));
    }

    pub fn pop(self: *Emitter, reg: u4) void {
        self.rex(false, 0, 0, reg, false);
        self.put(0x58 | (@as(u8, reg) & 7));
    }

    pub fn ret(self: *Emitter) void {
        self.put(0xC3);
    }

    pub fn call_reg(self: *Emitter, reg: u4) void {
        self.rex(false, 0, 0, reg, false);
        self.put(0xFF);
        self.put(0xD0 | (@as(u8, reg) & 7));
    }

    pub fn jmp_reg(self: *Emitter, reg: u4) void {
        self.rex(false, 0, 0, reg, false);
        self.put(0xFF);
        self.put(0xE0 | (@as(u8, reg) & 7));
    }

    pub fn call_abs(self: *Emitter, address: usize) void {
        self.mov_ri(RAX, address);
        self.call_reg(RAX);
    }

    pub fn jcc(self: *Emitter, cc: u4) usize {
        self.put(0x0F);
        self.put(0x80 + @as(u8, cc));
        const at = self.pos;
        self.put32(0);
        return at;
    }

    pub fn jmp(self: *Emitter) usize {
        self.put(0xE9);
        const at = self.pos;
        self.put32(0);
        return at;
    }

    pub fn patch(self: *Emitter, at: usize) void {
        if (self.overflow) {
            return;
        }
        const distance: i32 = @intCast(@as(i64, @intCast(self.pos)) - @as(i64, @intCast(at + 4)));
        const bits: u32 = @bitCast(distance);
        for (0..4) |i| {
            self.code[at + i] = @truncate(bits >> @as(u5, @intCast(i * 8)));
        }
    }

    pub fn jmp_to(self: *Emitter, target: usize) void {
        self.put(0xE9);
        const distance: i32 = @intCast(@as(i64, @intCast(target)) - @as(i64, @intCast(self.pos + 4)));
        self.put32(@bitCast(distance));
    }
};
