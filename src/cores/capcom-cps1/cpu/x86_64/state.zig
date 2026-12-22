pub const Size = enum { byte, word, long };

pub const Bus = struct {
    read8: *const fn (u32) u32,
    read16: *const fn (u32) u32,
    fetch16: *const fn (u32) u32,
    write8: *const fn (u32, u32) void,
    write16: *const fn (u32, u32) void,
    acknowledge: *const fn (u32) u32,
    reset: *const fn () void,
};

pub const AUTOVECTOR: u32 = 0xFFFFFFFF;
pub const SPURIOUS: u32 = 0xFFFFFFFE;

pub const VECTOR_BUS_ERROR: u32 = 2;
pub const VECTOR_ADDRESS_ERROR: u32 = 3;
pub const VECTOR_ILLEGAL: u32 = 4;
pub const VECTOR_ZERO_DIVIDE: u32 = 5;
pub const VECTOR_CHK: u32 = 6;
pub const VECTOR_TRAPV: u32 = 7;
pub const VECTOR_PRIVILEGE: u32 = 8;
pub const VECTOR_LINE_A: u32 = 10;
pub const VECTOR_LINE_F: u32 = 11;
pub const VECTOR_SPURIOUS: u32 = 24;
pub const VECTOR_TRAP: u32 = 32;

pub const Kind = enum { data, address, memory, immediate, invalid };

pub const Operand = struct {
    kind: Kind,
    value: u32,
    cycles: i32,
    writable: bool = true,
    program: bool = false,
};

pub const Cpu = struct {
    d: [8]u32 = @splat(0),
    a: [8]u32 = @splat(0),
    other_sp: u32 = 0,
    pc: u32 = 0,
    previous_pc: u32 = 0,
    flag_x: u32 = 0,
    flag_n: u32 = 0,
    flag_z: u32 = 0,
    flag_v: u32 = 0,
    flag_c: u32 = 0,
    supervisor: bool = true,
    trace: bool = false,
    interrupt_mask: u32 = 7,
    irq_level: u32 = 0,
    nmi_pending: bool = false,
    stopped: bool = false,
    tas_memory_write: bool = true,
    cycles: i32 = 0,
    bus: Bus,
};

pub fn init(bus: Bus) Cpu {
    return .{ .bus = bus };
}

pub fn size_mask(size: Size) u32 {
    return switch (size) {
        .byte => 0xFF,
        .word => 0xFFFF,
        .long => 0xFFFFFFFF,
    };
}

pub fn size_msb(size: Size) u32 {
    return switch (size) {
        .byte => 0x80,
        .word => 0x8000,
        .long => 0x80000000,
    };
}

pub fn size_bits(size: Size) u32 {
    return switch (size) {
        .byte => 8,
        .word => 16,
        .long => 32,
    };
}

pub fn sign_extend_8(value: u32) u32 {
    return @bitCast(@as(i32, @as(i8, @truncate(@as(i32, @bitCast(value))))));
}

pub fn sign_extend_16(value: u32) u32 {
    return @bitCast(@as(i32, @as(i16, @truncate(@as(i32, @bitCast(value))))));
}

pub fn sign_extend(size: Size, value: u32) u32 {
    return switch (size) {
        .byte => sign_extend_8(value),
        .word => sign_extend_16(value),
        .long => value,
    };
}

pub fn consume(cpu: *Cpu, count: i32) void {
    cpu.cycles = cpu.cycles - count;
}

pub fn get_sr(cpu: *const Cpu) u32 {
    var value: u32 = 0;
    if (cpu.trace) {
        value = value | 0x8000;
    }
    if (cpu.supervisor) {
        value = value | 0x2000;
    }
    value = value | (cpu.interrupt_mask << 8);
    value = value | (cpu.flag_x << 4) | (cpu.flag_n << 3) | (cpu.flag_z << 2) | (cpu.flag_v << 1) | cpu.flag_c;
    return value;
}

pub fn set_supervisor(cpu: *Cpu, supervisor: bool) void {
    if (cpu.supervisor != supervisor) {
        const swap = cpu.a[7];
        cpu.a[7] = cpu.other_sp;
        cpu.other_sp = swap;
        cpu.supervisor = supervisor;
    }
}

pub fn set_ccr(cpu: *Cpu, value: u32) void {
    cpu.flag_x = (value >> 4) & 1;
    cpu.flag_n = (value >> 3) & 1;
    cpu.flag_z = (value >> 2) & 1;
    cpu.flag_v = (value >> 1) & 1;
    cpu.flag_c = value & 1;
}

pub fn set_sr(cpu: *Cpu, value: u32) void {
    set_ccr(cpu, value);
    cpu.trace = (value & 0x8000) != 0;
    cpu.interrupt_mask = (value >> 8) & 7;
    set_supervisor(cpu, (value & 0x2000) != 0);
}

pub fn set_irq(cpu: *Cpu, level: u32) void {
    if (level == 7 and cpu.irq_level != 7) {
        cpu.nmi_pending = true;
    }
    cpu.irq_level = level;
}

pub fn read(cpu: *Cpu, address: u32, size: Size) u32 {
    const masked = address & 0xFFFFFF;
    return switch (size) {
        .byte => cpu.bus.read8(masked) & 0xFF,
        .word => cpu.bus.read16(masked) & 0xFFFF,
        .long => ((cpu.bus.read16(masked) & 0xFFFF) << 16) | (cpu.bus.read16((masked +% 2) & 0xFFFFFF) & 0xFFFF),
    };
}

pub fn write(cpu: *Cpu, address: u32, size: Size, value: u32) void {
    const masked = address & 0xFFFFFF;
    switch (size) {
        .byte => cpu.bus.write8(masked, value & 0xFF),
        .word => cpu.bus.write16(masked, value & 0xFFFF),
        .long => {
            cpu.bus.write16(masked, value >> 16);
            cpu.bus.write16((masked +% 2) & 0xFFFFFF, value & 0xFFFF);
        },
    }
}

pub fn read_program(cpu: *Cpu, address: u32, size: Size) u32 {
    const masked = address & 0xFFFFFF;
    return switch (size) {
        .byte => (cpu.bus.fetch16(masked & 0xFFFFFE) >> @as(u4, @intCast((~masked & 1) * 8))) & 0xFF,
        .word => cpu.bus.fetch16(masked & 0xFFFFFE) & 0xFFFF,
        .long => ((cpu.bus.fetch16(masked & 0xFFFFFE) & 0xFFFF) << 16) | (cpu.bus.fetch16((masked +% 2) & 0xFFFFFE) & 0xFFFF),
    };
}

pub fn fetch16(cpu: *Cpu) u32 {
    const value = read_program(cpu, cpu.pc, .word);
    cpu.pc = cpu.pc +% 2;
    return value;
}

pub fn fetch32(cpu: *Cpu) u32 {
    const high = fetch16(cpu);
    const low = fetch16(cpu);
    return (high << 16) | low;
}

pub fn push16(cpu: *Cpu, value: u32) void {
    cpu.a[7] = cpu.a[7] -% 2;
    write(cpu, cpu.a[7], .word, value);
}

pub fn push32(cpu: *Cpu, value: u32) void {
    cpu.a[7] = cpu.a[7] -% 4;
    write(cpu, cpu.a[7], .long, value);
}

pub fn pop16(cpu: *Cpu) u32 {
    const value = read(cpu, cpu.a[7], .word);
    cpu.a[7] = cpu.a[7] +% 2;
    return value;
}

pub fn pop32(cpu: *Cpu) u32 {
    const value = read(cpu, cpu.a[7], .long);
    cpu.a[7] = cpu.a[7] +% 4;
    return value;
}

pub fn exception(cpu: *Cpu, vector: u32, saved_pc: u32, cycles: i32) void {
    const sr = get_sr(cpu);
    set_supervisor(cpu, true);
    cpu.trace = false;
    push32(cpu, saved_pc);
    push16(cpu, sr);
    cpu.pc = read(cpu, vector * 4, .long);
    consume(cpu, cycles);
}

pub fn illegal(cpu: *Cpu) void {
    exception(cpu, VECTOR_ILLEGAL, cpu.previous_pc, 34);
}

pub fn privilege(cpu: *Cpu) void {
    exception(cpu, VECTOR_PRIVILEGE, cpu.previous_pc, 34);
}

pub fn check_interrupt(cpu: *Cpu) bool {
    var level: u32 = 0;
    if (cpu.irq_level > cpu.interrupt_mask) {
        level = cpu.irq_level;
    } else if (cpu.nmi_pending) {
        level = 7;
    }
    if (level == 0) {
        return false;
    }
    if (level == 7) {
        cpu.nmi_pending = false;
    }
    cpu.stopped = false;
    var vector = cpu.bus.acknowledge(level);
    if (vector == AUTOVECTOR) {
        vector = VECTOR_SPURIOUS + level;
    } else if (vector == SPURIOUS) {
        vector = VECTOR_SPURIOUS;
    }
    const sr = get_sr(cpu);
    set_supervisor(cpu, true);
    cpu.trace = false;
    cpu.interrupt_mask = level;
    push32(cpu, cpu.pc);
    push16(cpu, sr);
    cpu.pc = read(cpu, vector * 4, .long);
    consume(cpu, 44);
    return true;
}

pub fn reset(cpu: *Cpu) void {
    cpu.supervisor = true;
    cpu.trace = false;
    cpu.interrupt_mask = 7;
    cpu.stopped = false;
    cpu.nmi_pending = false;
    cpu.flag_x = 0;
    cpu.flag_n = 0;
    cpu.flag_z = 0;
    cpu.flag_v = 0;
    cpu.flag_c = 0;
    cpu.a[7] = read_program(cpu, 0, .long);
    cpu.pc = read_program(cpu, 4, .long);
}

fn index_address(cpu: *Cpu, base: u32) u32 {
    const extension = fetch16(cpu);
    var index: u32 = cpu.d[(extension >> 12) & 7];
    if ((extension & 0x8000) != 0) {
        index = cpu.a[(extension >> 12) & 7];
    }
    if ((extension & 0x800) == 0) {
        index = sign_extend_16(index);
    }
    return base +% sign_extend_8(extension) +% index;
}

pub fn resolve(cpu: *Cpu, mode: u32, register: u32, size: Size) Operand {
    var long_cost: i32 = 0;
    if (size == .long) {
        long_cost = 4;
    }
    var step: u32 = 1;
    switch (size) {
        .byte => {
            step = 1;
            if (register == 7) {
                step = 2;
            }
        },
        .word => step = 2,
        .long => step = 4,
    }
    switch (mode) {
        0 => return .{ .kind = .data, .value = register, .cycles = 0 },
        1 => return .{ .kind = .address, .value = register, .cycles = 0 },
        2 => return .{ .kind = .memory, .value = cpu.a[register], .cycles = 4 + long_cost },
        3 => {
            const address = cpu.a[register];
            cpu.a[register] = address +% step;
            return .{ .kind = .memory, .value = address, .cycles = 4 + long_cost };
        },
        4 => {
            cpu.a[register] = cpu.a[register] -% step;
            return .{ .kind = .memory, .value = cpu.a[register], .cycles = 6 + long_cost };
        },
        5 => {
            const displacement = sign_extend_16(fetch16(cpu));
            return .{ .kind = .memory, .value = cpu.a[register] +% displacement, .cycles = 8 + long_cost };
        },
        6 => {
            const address = index_address(cpu, cpu.a[register]);
            return .{ .kind = .memory, .value = address, .cycles = 10 + long_cost };
        },
        else => {},
    }
    switch (register) {
        0 => return .{ .kind = .memory, .value = sign_extend_16(fetch16(cpu)), .cycles = 8 + long_cost },
        1 => return .{ .kind = .memory, .value = fetch32(cpu), .cycles = 12 + long_cost },
        2 => {
            const base = cpu.pc;
            const displacement = sign_extend_16(fetch16(cpu));
            return .{ .kind = .memory, .value = base +% displacement, .cycles = 8 + long_cost, .writable = false, .program = true };
        },
        3 => {
            const base = cpu.pc;
            return .{ .kind = .memory, .value = index_address(cpu, base), .cycles = 10 + long_cost, .writable = false, .program = true };
        },
        4 => {
            switch (size) {
                .byte => return .{ .kind = .immediate, .value = fetch16(cpu) & 0xFF, .cycles = 4, .writable = false },
                .word => return .{ .kind = .immediate, .value = fetch16(cpu), .cycles = 4, .writable = false },
                .long => return .{ .kind = .immediate, .value = fetch32(cpu), .cycles = 8, .writable = false },
            }
        },
        else => return .{ .kind = .invalid, .value = 0, .cycles = 0 },
    }
}

pub fn load(cpu: *Cpu, operand: Operand, size: Size) u32 {
    return switch (operand.kind) {
        .data => cpu.d[operand.value] & size_mask(size),
        .address => cpu.a[operand.value] & size_mask(size),
        .memory => if (operand.program) read_program(cpu, operand.value, size) else read(cpu, operand.value, size),
        .immediate => operand.value,
        .invalid => 0,
    };
}

pub fn store(cpu: *Cpu, operand: Operand, size: Size, value: u32) void {
    switch (operand.kind) {
        .data => {
            const mask = size_mask(size);
            cpu.d[operand.value] = (cpu.d[operand.value] & ~mask) | (value & mask);
        },
        .address => cpu.a[operand.value] = value,
        .memory => write(cpu, operand.value, size, value),
        .immediate, .invalid => {},
    }
}

pub fn set_logic_flags(cpu: *Cpu, size: Size, value: u32) void {
    const masked = value & size_mask(size);
    cpu.flag_n = @intFromBool((masked & size_msb(size)) != 0);
    cpu.flag_z = @intFromBool(masked == 0);
    cpu.flag_v = 0;
    cpu.flag_c = 0;
}

pub fn condition(cpu: *const Cpu, code: u32) bool {
    const n = cpu.flag_n != 0;
    const z = cpu.flag_z != 0;
    const v = cpu.flag_v != 0;
    const c = cpu.flag_c != 0;
    return switch (code) {
        0 => true,
        1 => false,
        2 => !c and !z,
        3 => c or z,
        4 => !c,
        5 => c,
        6 => !z,
        7 => z,
        8 => !v,
        9 => v,
        10 => !n,
        11 => n,
        12 => n == v,
        13 => n != v,
        14 => !z and n == v,
        else => z or n != v,
    };
}

pub fn add_values(cpu: *Cpu, size: Size, source: u32, destination: u32, carry_in: u32) u32 {
    const mask = size_mask(size);
    const msb = size_msb(size);
    const wide: u64 = @as(u64, source & mask) + @as(u64, destination & mask) + @as(u64, carry_in);
    const result: u32 = @truncate(wide & mask);
    cpu.flag_n = @intFromBool((result & msb) != 0);
    cpu.flag_v = @intFromBool(((source ^ result) & (destination ^ result) & msb) != 0);
    cpu.flag_c = @intFromBool(wide > mask);
    cpu.flag_x = cpu.flag_c;
    cpu.flag_z = @intFromBool(result == 0);
    return result;
}

pub fn sub_values(cpu: *Cpu, size: Size, source: u32, destination: u32, borrow_in: u32) u32 {
    const mask = size_mask(size);
    const msb = size_msb(size);
    const src: u64 = source & mask;
    const dst: u64 = destination & mask;
    const result: u32 = @truncate((dst -% src -% @as(u64, borrow_in)) & mask);
    cpu.flag_n = @intFromBool((result & msb) != 0);
    cpu.flag_v = @intFromBool(((source ^ destination) & (result ^ destination) & msb) != 0);
    cpu.flag_c = @intFromBool(src + @as(u64, borrow_in) > dst);
    cpu.flag_x = cpu.flag_c;
    cpu.flag_z = @intFromBool(result == 0);
    return result;
}
