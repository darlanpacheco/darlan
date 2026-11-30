const kernel = @import("kernel.zig");
const nvdrv = @import("nvdrv.zig");
const blocklinear = @import("blocklinear.zig");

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

fn puller_method(subchannel: usize, method: u32, argument: u32) void {
    puller[method] = argument;
    switch (method) {
        0 => classes[subchannel] = argument & 0xFFFF,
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
                const id = (argument >> 8) & 0x3F;
                nvdrv.syncpoint[id] = nvdrv.syncpoint[id] + 1;
                nvdrv.sync_min[id] = nvdrv.sync_min[id] + 1;
            }
        },
        else => {},
    }
}

fn pixel_bytes(format: u32, color: [4]f32) u32 {
    var channel: [4]u32 = undefined;
    for (0..4) |i| {
        const clamped = if (color[i] < 0.0) 0.0 else if (color[i] > 1.0) 1.0 else color[i];
        channel[i] = @intFromFloat(clamped * 255.0 + 0.5);
    }
    if (format == 0xCF) {
        return channel[2] | (channel[1] << 8) | (channel[0] << 16) | (channel[3] << 24);
    }
    return channel[0] | (channel[1] << 8) | (channel[2] << 16) | (channel[3] << 24);
}

fn clear_surface(r: *[0x1000]u32, argument: u32) void {
    const target = (argument >> 6) & 0xF;
    if ((argument & 0x3C) == 0) {
        return;
    }
    const base: u32 = 0x200 + target * 0x10;
    const address = (@as(u64, r[base]) << 32) | r[base + 1];
    const width = r[base + 2];
    const height = r[base + 3];
    const format = r[base + 4];
    const tile = r[base + 5];
    var color: [4]f32 = undefined;
    for (0..4) |i| {
        color[i] = @bitCast(r[0x360 + i]);
    }
    const value = pixel_bytes(format, color);
    const linear = (tile & 0x1000) != 0;
    clears = clears + 1;
    if (width == 0 or height == 0 or width > 8192 or height > 8192) {
        return;
    }
    const width_bytes = if (linear) width else width * 4;
    const pixels_wide = if (linear) width / 4 else width;
    for (0..height) |y| {
        for (0..pixels_wide) |x| {
            var offset: u64 = 0;
            if (linear) {
                offset = @as(u64, @intCast(y)) * width_bytes + @as(u64, @intCast(x)) * 4;
            } else {
                offset = blocklinear.address(@intCast(x), @intCast(y), 4, width_bytes, (tile >> 4) & 0xF);
            }
            write32(address + offset, value);
        }
    }
}

fn engine_method(subchannel: usize, method: u32, argument: u32) void {
    const r = &regs[subchannel];
    r[method] = argument;
    last_class = classes[subchannel];
    last_method = method;
    if (classes[subchannel] == CLASS_3D) {
        switch (method) {
            0x674 => clear_surface(r, argument),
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

fn call(subchannel: usize, method: u32, argument: u32) void {
    if (methods < 160) {
        trace[methods] = .{ @intCast(subchannel), method, argument };
    }
    methods = methods + 1;
    if (method < 0x40) {
        puller_method(subchannel, method, argument);
    } else {
        engine_method(subchannel, method, argument);
    }
}

fn run_segment(address: u64, words: u32) void {
    var index: u32 = 0;
    var method: u32 = 0;
    var subchannel: usize = 0;
    var remaining: u32 = 0;
    var mode: u32 = 0;
    for (0..words) |_| {
        if (index >= words) {
            break;
        }
        const word = read32(address + @as(u64, index) * 4);
        index = index + 1;
        if (remaining == 0) {
            mode = word >> 29;
            method = word & 0x1FFF;
            subchannel = (word >> 13) & 7;
            remaining = (word >> 16) & 0x1FFF;
            if (mode == 4) {
                call(subchannel, method, remaining);
                remaining = 0;
            }
            if (mode == 0 or mode == 2 or mode > 5) {
                remaining = 0;
            }
            continue;
        }
        call(subchannel, method, word);
        remaining = remaining - 1;
        if (mode == 1) {
            method = method + 1;
        } else if (mode == 5) {
            method = method + 1;
            mode = 3;
        }
    }
}

pub fn submit(entries: []const u64) void {
    for (entries) |entry| {
        const address = entry & 0xFFFFFFFFFC;
        const words: u32 = @intCast((entry >> 42) & 0x1FFFFF);
        run_segment(address, words);
    }
}
