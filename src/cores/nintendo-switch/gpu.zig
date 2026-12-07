const kernel = @import("kernel.zig");
const nvdrv = @import("nvdrv.zig");
const blocklinear = @import("blocklinear.zig");
const render = @import("render.zig");
const dma = @import("dma.zig");

pub const SUBCHANNELS: usize = 8;
pub const CLASS_2D: u32 = 0x902D;
pub const CLASS_3D: u32 = 0xB197;
pub const CLASS_COMPUTE: u32 = 0xB1C0;
pub const CLASS_COPY: u32 = 0xB0B5;
pub const CLASS_INLINE: u32 = 0xA140;

pub var classes: [SUBCHANNELS]u32 = @splat(0);
pub var regs: [SUBCHANNELS][0x1000]u32 = @splat(@splat(0));
var puller: [0x40]u32 = @splat(0);
pub var methods: u64 = 0;
pub var clears: u64 = 0;
pub var draws: u64 = 0;
pub var semaphores: u64 = 0;
pub var unknown_methods: u64 = 0;
pub var last_class: u32 = 0;
pub var last_method: u32 = 0;
pub var trace: [160][3]u32 = @splat(@splat(0));
pub var hist: [4][0x2000]u32 = @splat(@splat(0));
pub var draw_log: [64][48]u32 = @splat(@splat(0));
pub var draw_shaders: [64][6]u64 = @splat(@splat(0));
pub var bad_reads: u64 = 0;
pub var bad_writes: u64 = 0;
pub var bad_address: u64 = 0;

fn read32(address: u64) u32 {
    if (nvdrv.gpu_to_cpu(address)) |cpu| {
        return @truncate(kernel.memory.read(cpu, 4));
    }
    bad_reads = bad_reads + 1;
    bad_address = address;
    return 0;
}

fn write32(address: u64, value: u32) void {
    if (nvdrv.gpu_to_cpu(address)) |cpu| {
        kernel.memory.write(cpu, 4, value);
        return;
    }
    bad_writes = bad_writes + 1;
    bad_address = address;
}

fn semaphore_address() u64 {
    return (@as(u64, puller[4] & 0xFF) << 32) | puller[5];
}

// Maxwell3D::InitializeRegisterDefaults: the values games expect the registers to have at boot.
fn initialize_defaults(subchannel: usize) void {
    const r = &regs[subchannel];
    const one: u32 = @bitCast(@as(f32, 1.0));
    // Depth range of the viewports (needed by ARMS) and the identity viewport swizzle.
    for (0..16) |i| {
        r[0x300 + i * 4 + 3] = one;
        r[0x280 + i * 8 + 6] = 0x6420;
    }
    // Blend registers: Doom and Bomberman only enable blend.
    r[0x4D0] = 1;
    r[0x4D1] = 2;
    r[0x4D2] = 1;
    r[0x4D3] = 1;
    r[0x4D4] = 2;
    r[0x4D6] = 1;
    for (0..8) |i| {
        r[0x780 + i * 8 + 1] = 1;
        r[0x780 + i * 8 + 2] = 2;
        r[0x780 + i * 8 + 3] = 1;
        r[0x780 + i * 8 + 4] = 1;
        r[0x780 + i * 8 + 5] = 2;
        r[0x780 + i * 8 + 6] = 1;
        // Some games do not initialize the color masks (Sonic Mania).
        r[0x680 + i] = 0x1111;
    }
    // Stencil: Keep, Always, full masks, two sided.
    r[0x4E1] = 1;
    r[0x4E2] = 1;
    r[0x4E3] = 1;
    r[0x4E4] = 0x207;
    r[0x4E6] = 0xFFFFFFFF;
    r[0x4E7] = 0xFFFFFFFF;
    r[0x565] = 1;
    r[0x566] = 1;
    r[0x567] = 1;
    r[0x568] = 1;
    r[0x569] = 0x207;
    r[0x3D6] = 0xFFFFFFFF;
    r[0x3D7] = 0xFFFFFFFF;
    r[0x4C3] = 0x207;
    r[0x648] = 0x405;
    // Most games do not set a point size: OpenGL's default.
    r[0x546] = one;
    for (0..32) |i| {
        r[0x458 + i] = 1 << 6;
    }
    // NVN games expect these to be enabled at boot.
    r[0xDF] = 1;
    r[0x3EB] = 1;
    r[0x56E] = 1;
    r[0x4EC] = one;
    r[0x4ED] = one;
    r[0x647] = 0x900;
    r[0x36B] = 0x1B02;
    r[0x36C] = 0x1B02;
}

fn puller_method(subchannel: usize, method: u32, argument: u32) void {
    puller[method] = argument;
    switch (method) {
        0 => {
            classes[subchannel] = argument & 0xFFFF;
            if (classes[subchannel] == CLASS_3D) {
                initialize_defaults(subchannel);
            }
        },
        7 => {
            if ((argument & 0xF) == 2) {
                write32(semaphore_address(), puller[6]);
                write32(semaphore_address() + 4, 0);
                write32(semaphore_address() + 8, @truncate(kernel.now_ns()));
                write32(semaphore_address() + 12, 0);
                semaphores = semaphores + 1;
            }
        },
        0x1B => {
            write32(semaphore_address(), argument);
            semaphores = semaphores + 1;
        },
        0x1D => {
            if ((argument & 1) == 1) {
                nvdrv.host_increment(argument >> 8);
            }
        },
        else => {},
    }
}

var mme_ram: [0x4000]u32 = @splat(0);
var mme_ptr: u32 = 0;
var mme_start_ptr: u32 = 0;
var mme_starts: [128]u32 = @splat(0);
var macro_params: [0x4000]u32 = @splat(0);
var macro_count: usize = 0;
var macro_method: u32 = 0;
var macro_active: bool = false;
pub var macros_run: u64 = 0;

const MacroState = struct {
    regs: [8]u32 = @splat(0),
    pc: u32 = 0,
    carry: bool = false,
    next_param: usize = 1,
    method: u32 = 0,
    increment: u32 = 0,
    subchannel: usize = 0,
    delayed: bool = false,
    delayed_pc: u32 = 0,
};

fn macro_alu(state: *MacroState, operation: u32, a: u32, b: u32) u32 {
    switch (operation) {
        0 => {
            const sum = @as(u64, a) + b;
            state.carry = sum > 0xFFFFFFFF;
            return @truncate(sum);
        },
        1 => {
            const sum = @as(u64, a) + b + @intFromBool(state.carry);
            state.carry = sum > 0xFFFFFFFF;
            return @truncate(sum);
        },
        2 => {
            const difference = @as(u64, a) -% b;
            state.carry = difference < 0x100000000;
            return @truncate(difference);
        },
        3 => {
            const difference = @as(u64, a) -% b -% @as(u64, if (state.carry) 0 else 1);
            state.carry = difference < 0x100000000;
            return @truncate(difference);
        },
        8 => return a ^ b,
        9 => return a | b,
        10 => return a & b,
        11 => return a & ~b,
        12 => return ~(a & b),
        else => return 0,
    }
}

fn macro_set_method(state: *MacroState, value: u32) void {
    state.method = value & 0xFFF;
    state.increment = (value >> 12) & 0x3F;
}

fn macro_send(state: *MacroState, value: u32) void {
    call(state.subchannel, state.method, value, true);
    state.method = (state.method + state.increment) & 0xFFF;
}

fn macro_fetch(state: *MacroState) u32 {
    if (state.next_param >= macro_count) {
        return 0;
    }
    const value = macro_params[state.next_param];
    state.next_param = state.next_param + 1;
    return value;
}

fn macro_result(state: *MacroState, operation: u32, register: u32, result: u32) void {
    const set = register != 0;
    switch (operation) {
        0 => {
            const value = macro_fetch(state);
            if (set) state.regs[register] = value;
        },
        1 => {
            if (set) state.regs[register] = result;
        },
        2 => {
            if (set) state.regs[register] = result;
            macro_set_method(state, result);
        },
        3 => {
            const value = macro_fetch(state);
            if (set) state.regs[register] = value;
            macro_send(state, result);
        },
        4 => {
            if (set) state.regs[register] = result;
            macro_send(state, result);
        },
        5 => {
            const value = macro_fetch(state);
            if (set) state.regs[register] = value;
            macro_set_method(state, result);
        },
        6 => {
            if (set) state.regs[register] = result;
            macro_set_method(state, result);
            macro_send(state, macro_fetch(state));
        },
        else => {
            if (set) state.regs[register] = result;
            macro_set_method(state, result);
            macro_send(state, (result >> 12) & 0x3F);
        },
    }
}

fn macro_step(state: *MacroState, delay_slot: bool) bool {
    const base = state.pc;
    const op = mme_ram[(base / 4) & 0x3FFF];
    state.pc = state.pc + 4;
    if (state.delayed) {
        state.pc = state.delayed_pc;
        state.delayed = false;
    }
    const result_operation = (op >> 4) & 7;
    const dst = (op >> 8) & 7;
    const a = state.regs[(op >> 11) & 7];
    const b = state.regs[(op >> 14) & 7];
    const immediate: i32 = @as(i32, @bitCast(op)) >> 14;
    const mask = (@as(u32, 1) << @intCast((op >> 22) & 0x1F)) - 1;
    const source_bit: u5 = @intCast((op >> 17) & 0x1F);
    const dest_bit: u5 = @intCast((op >> 27) & 0x1F);
    switch (op & 7) {
        0 => macro_result(state, result_operation, dst, macro_alu(state, (op >> 17) & 0x1F, a, b)),
        1 => macro_result(state, result_operation, dst, a +% @as(u32, @bitCast(immediate))),
        2 => macro_result(state, result_operation, dst, (a & ~(mask << dest_bit)) | (((b >> source_bit) & mask) << dest_bit)),
        3 => macro_result(state, result_operation, dst, ((b >> @as(u5, @truncate(a))) & mask) << dest_bit),
        4 => macro_result(state, result_operation, dst, ((b >> source_bit) & mask) << @as(u5, @truncate(a))),
        5 => macro_result(state, result_operation, dst, regs[state.subchannel][(a +% @as(u32, @bitCast(immediate))) & 0xFFF]),
        7 => {
            const taken = if ((op & 0x10) == 0) a == 0 else a != 0;
            if (taken) {
                const target = base +% @as(u32, @bitCast(immediate * 4));
                if ((op & 0x20) != 0) {
                    state.pc = target;
                    return true;
                }
                state.delayed = true;
                state.delayed_pc = target;
                return macro_step(state, true);
            }
        },
        else => {},
    }
    if ((op & 0x80) != 0 and !delay_slot) {
        _ = macro_step(state, true);
        return false;
    }
    return true;
}

fn macro_run(subchannel: usize, method: u32) void {
    var state: MacroState = .{ .subchannel = subchannel };
    state.pc = mme_starts[((method - 0xE00) >> 1) % 128] * 4;
    state.regs[1] = macro_params[0];
    macros_run = macros_run + 1;
    for (0..0x40000) |_| {
        if (!macro_step(&state, false)) {
            break;
        }
    }
}

fn macro_call(subchannel: usize, method: u32, argument: u32, last: bool) void {
    if (!macro_active) {
        macro_active = true;
        macro_method = method;
        macro_count = 0;
    }
    if (macro_count < macro_params.len) {
        macro_params[macro_count] = argument;
        macro_count = macro_count + 1;
    }
    if (last) {
        macro_active = false;
        macro_run(subchannel, macro_method);
    }
}

fn mme_method(method: u32, argument: u32) void {
    switch (method) {
        0x45 => mme_ptr = argument,
        0x46 => {
            mme_ram[mme_ptr & 0x3FFF] = argument;
            mme_ptr = mme_ptr + 1;
        },
        0x47 => mme_start_ptr = argument,
        0x48 => {
            mme_starts[mme_start_ptr & 127] = argument;
            mme_start_ptr = mme_start_ptr + 1;
        },
        else => {},
    }
}

var draw_indexed: bool = false;

fn engine_method(subchannel: usize, method: u32, argument: u32) void {
    if (method >= 0x1000) {
        return;
    }
    const r = &regs[subchannel];
    r[method] = argument;
    last_class = classes[subchannel];
    last_method = method;
    if (classes[subchannel] == CLASS_COPY and method == 0xC0) {
        dma.launch(r);
    }
    if (classes[subchannel] == CLASS_3D) {
        if (method == 0x5F8) {
            draw_indexed = true;
        }
        mme_method(method, argument);
        if (method >= 0x8E4 and method <= 0x8F3) {
            write32(((@as(u64, r[0x8E1]) << 32) | r[0x8E2]) + r[0x8E3], argument);
            r[0x8E3] = r[0x8E3] + 4;
        }
        if (method >= 0x904 and method <= 0x924 and ((method - 0x904) % 8) == 0) {
            const stage_index = (method - 0x904) / 8;
            const slot = (argument >> 4) & 0x1F;
            if (slot < 18) {
                render.cbuf_binding[stage_index][slot] = .{ .address = (@as(u64, r[0x8E1]) << 32) | r[0x8E2], .size = r[0x8E0], .enabled = (argument & 1) != 0 };
            }
        }
        switch (method) {
            0x585 => {
                render.draw(r, draw_indexed);
                draw_indexed = false;
                if (draws < 64) {
                    const base = (@as(u64, r[0x582]) << 32) | r[0x583];
                    for (0..6) |stage| {
                        if ((r[0x800 + stage * 16] & 1) != 0 or stage == 1) {
                            draw_shaders[draws][stage] = base + r[0x801 + stage * 16];
                        }
                    }
                    const log = &draw_log[draws];
                    log[0] = r[0x586];
                    log[1] = r[0x35D];
                    log[2] = r[0x35E];
                    log[3] = r[0x5F2];
                    log[4] = r[0x5F3];
                    log[5] = r[0x5F6];
                    log[6] = r[0x5F7];
                    log[7] = r[0x5F8];
                    for (0..6) |k| {
                        log[8 + k] = r[0x200 + k];
                    }
                    for (0..8) |k| {
                        log[14 + k] = r[0x458 + k];
                    }
                    for (0..4) |k| {
                        log[22 + k * 3] = r[0x700 + k * 4];
                        log[23 + k * 3] = r[0x701 + k * 4];
                        log[24 + k * 3] = r[0x702 + k * 4];
                    }
                    for (0..6) |k| {
                        log[34 + k] = r[0x280 + k];
                    }
                    log[40] = r[0x300];
                    log[41] = r[0x301];
                    log[42] = r[0x302];
                    log[43] = r[0x303];
                    log[44] = r[0x4CF];
                    log[45] = r[0x487];
                    log[46] = r[0x680];
                    log[47] = r[0x4B3];
                }
                draws = draws + 1;
            },
            0x674 => {
                clears = clears + 1;
                render.clear(r, argument);
            },
            0x6C3 => {
                const operation = argument & 3;
                if (operation == 0 or operation == 2) {
                    const address = (@as(u64, r[0x6C0]) << 32) | r[0x6C1];
                    const report = (argument >> 23) & 0x1F;
                    const value: u32 = if (report == 0) r[0x6C2] else 0;
                    if (((argument >> 28) & 1) != 0) {
                        write32(address, value);
                    } else {
                        write32(address, value);
                        write32(address + 4, 0);
                        write32(address + 8, @truncate(kernel.now_ns()));
                        write32(address + 12, 0);
                    }
                    semaphores = semaphores + 1;
                }
            },
            else => {},
        }
    }
}

fn call(subchannel: usize, method: u32, argument: u32, last: bool) void {
    if (methods < 160) {
        trace[methods] = .{ @intCast(subchannel), method, argument };
    }
    methods = methods + 1;
    const ci: usize = if (classes[subchannel] == CLASS_3D) 0 else if (classes[subchannel] == CLASS_2D) 1 else if (classes[subchannel] == CLASS_COPY) 2 else 3;
    hist[ci][method & 0x1FFF] = hist[ci][method & 0x1FFF] + 1;
    if (method < 0x40) {
        puller_method(subchannel, method, argument);
    } else if (method >= 0xE00 and classes[subchannel] == CLASS_3D) {
        macro_call(subchannel, method, argument, last);
    } else {
        engine_method(subchannel, method, argument);
    }
}

const Stream = struct {
    method: u32 = 0,
    subchannel: usize = 0,
    remaining: u32 = 0,
    mode: u32 = 0,
};

fn feed(stream: *Stream, word: u32) void {
    if (stream.remaining == 0) {
        stream.mode = word >> 29;
        stream.method = word & 0x1FFF;
        stream.subchannel = (word >> 13) & 7;
        stream.remaining = (word >> 16) & 0x1FFF;
        if (stream.mode == 4) {
            call(stream.subchannel, stream.method, stream.remaining, true);
            stream.remaining = 0;
        }
        if (stream.mode == 0 or stream.mode == 2 or stream.mode > 5) {
            stream.remaining = 0;
        }
        return;
    }
    call(stream.subchannel, stream.method, word, stream.remaining == 1);
    stream.remaining = stream.remaining - 1;
    if (stream.mode == 1) {
        stream.method = stream.method + 1;
    } else if (stream.mode == 5) {
        stream.method = stream.method + 1;
        stream.mode = 3;
    }
}

fn run_segment(address: u64, words: u32) void {
    var stream: Stream = .{};
    for (0..words) |index| {
        feed(&stream, read32(address + @as(u64, @intCast(index)) * 4));
    }
}

pub fn submit_words(words: []const u32) void {
    var stream: Stream = .{};
    for (words) |word| {
        feed(&stream, word);
    }
}

pub fn submit(entries: []const u64) void {
    for (entries) |entry| {
        const address = entry & 0xFFFFFFFFFC;
        const words: u32 = @intCast((entry >> 42) & 0x1FFFFF);
        run_segment(address, words);
    }
}
