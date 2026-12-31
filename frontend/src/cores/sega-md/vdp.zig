const machine = @import("machine.zig");
const render = @import("render.zig");
const tables = @import("tables.zig");

const Phase = enum(u32) {
    end_of_active,
    right_border,
    right_blanking,
    hsync,
    left_blanking,
    vint,
    left_border,
    remaining,
};

const phase_cycles = [8][2]i64{
    .{ 160, 128 },
    .{ 140, 112 },
    .{ 90, 72 },
    .{ 260, 313 },
    .{ 138, 163 },
    .{ 102, 96 },
    .{ 130, 104 },
    .{ 2400, 2432 },
};

const shift_table = [4]u5{ 6, 7, 0, 8 };
const column_mask_table = [4]u32{ 0x1F, 0x3F, 0x1F, 0x7F };
const row_mask_table = [4]u32{ 0x0FF, 0x1FF, 0x2FF, 0x3FF };
const y_mask_table = [4]u32{ 0x1FC0, 0x1FC0, 0x1F80, 0x1F00 };

const vbus_count = [2][2]u32{ .{ 16, 167 }, .{ 18, 205 } };
const copy_count = [2][2]u32{ .{ 8, 83 }, .{ 9, 102 } };
const fill_count = [2][2]u32{ .{ 16, 167 }, .{ 18, 205 } };

pub var vram: [0x10000]u8 = @splat(0);
pub var cram: [0x40]u32 = @splat(0);
pub var vsram: [0x40]u32 = @splat(0);
pub var sat: [0x400]u8 = @splat(0);
pub var reg: [0x20]u32 = @splat(0);

pub var status: u32 = 0;
pub var suspended = false;
pub var frame_done = false;
pub var interlace = false;
pub var field: u32 = 0;
pub var pal = false;
pub var lines: u32 = 262;

var address: u32 = 0;
var address_latch: u32 = 0;
var code: u32 = 0;
var pending = false;

pub var name_a: u32 = 0;
pub var name_b: u32 = 0;
pub var name_window: u32 = 0;
pub var sprite_base: u32 = 0;
pub var hscroll_base: u32 = 0;
var sprite_base_mask: u32 = 0xFE00;
var sprite_address_mask: u32 = 0x1FF;
pub var border: u32 = 0;
pub var playfield_shift: u5 = 6;
pub var column_mask: u32 = 0x1F;
pub var row_mask: u32 = 0x0FF;
pub var y_mask: u32 = 0x1FC0;
pub var visible_end: u32 = 0xE0;
pub var im2 = false;

var hint_pending = false;
var vint_pending = false;
var line_counter: u32 = 0;
var v_counter: u32 = 0;
var fifo_count: i64 = 0;
var fill_latch: u32 = 0;
var fill_waiting = false;
var dma_source: u32 = 0;
var dma_length: u32 = 0;

var last_time: i64 = 0;
var cycle_counter: i64 = 102;
var phase: u32 = 5;
var line_start: i64 = 0;
pub var scanline: u32 = 0xE0;

pub fn reset(region_pal: bool) void {
    pal = region_pal;
    lines = if (pal) 313 else 262;
    vram = @splat(0);
    cram = @splat(0);
    vsram = @splat(0);
    sat = @splat(0);
    reg = @splat(0);
    address = 0;
    address_latch = 0;
    code = 0;
    pending = false;
    status = 0;
    name_a = 0;
    name_b = 0;
    name_window = 0;
    sprite_base = 0;
    hscroll_base = 0;
    sprite_base_mask = 0xFE00;
    sprite_address_mask = 0x1FF;
    border = 0;
    playfield_shift = 6;
    column_mask = 0x1F;
    row_mask = 0x0FF;
    y_mask = 0x1FC0;
    hint_pending = false;
    vint_pending = false;
    line_counter = 0;
    visible_end = 0xE0;
    v_counter = 0;
    fifo_count = 0;
    fill_latch = 0;
    dma_source = 0;
    dma_length = 0;
    fill_waiting = false;
    im2 = false;
    last_time = 0;
    cycle_counter = 102;
    phase = 5;
    line_start = 0;
    scanline = visible_end;
    suspended = false;
    interlace = false;
    field = 0;
    frame_done = false;
    render.reset();
}

pub fn reset_time(elapsed: i64) void {
    line_start = line_start - elapsed;
    last_time = 0;
}

fn h40() bool {
    return (reg[12] & 1) != 0;
}

fn recalculate_suspend() void {
    suspended = fifo_count > 4 or ((status & 2) != 0 and (reg[23] & 0xC0) < 0x80);
}

pub fn write_control(data: u32) void {
    if (!pending) {
        if ((data & 0xC000) == 0x8000) {
            write_register((data >> 8) & 0x1F, data & 0xFF);
        } else {
            pending = true;
        }
        address = (address_latch & 0xC000) | (data & 0x3FFF);
        code = (code & 0x3C) | ((data >> 14) & 3);
        return;
    }
    pending = false;
    address = (address & 0x3FFF) | ((data & 3) << 14);
    code = (code & 0x03) | ((data >> 2) & 0x3C);
    address_latch = address & 0xC000;
    if ((code & 0x20) == 0 or (reg[1] & 0x10) == 0) {
        return;
    }
    switch (reg[23] & 0xC0) {
        0x00, 0x40 => {
            status = status | 2;
            recalculate_suspend();
        },
        0x80 => fill_waiting = true,
        else => status = status | 2,
    }
}

pub fn read_control() u32 {
    pending = false;
    status = (status & ~@as(u32, 1)) | @intFromBool(pal);
    var value: u32 = 0;
    if (fifo_count >= 4) {
        value = value | 0x100;
    }
    if (fifo_count == 0) {
        value = value | 0x200;
    }
    value = value | (status & 0x3FF);
    if ((reg[1] & 0x40) == 0) {
        value = value | 0x08;
    }
    status = status & ~@as(u32, 0x60);
    return value;
}

fn write_cram(data: u32) void {
    const index = (address >> 1) & 0x3F;
    const value = data & 0x0EEE;
    const packed_color = ((value & 0xE00) >> 9) | ((value & 0x0E0) >> 2) | ((value & 0x00E) << 5);
    if (packed_color != cram[index]) {
        cram[index] = packed_color;
        render.update_color(index, packed_color);
        if (index == border or index == 0) {
            render.update_color(0, cram[border]);
        }
    }
}

fn bump() void {
    address = (address + reg[15]) & 0xFFFF;
}

fn write_byte(data: u32) void {
    const byte: u8 = @truncate(data);
    switch (code & 0x0F) {
        0x01 => {
            if ((address & sprite_base_mask) == sprite_base) {
                sat[address & sprite_address_mask] = byte;
            }
            vram[address] = byte;
        },
        0x03 => write_cram(data),
        0x05 => vsram[(address & 0x7E) >> 1] = byte,
        else => {},
    }
    bump();
}

fn write_word(input: u32) void {
    var data = input & 0xFFFF;
    switch (code & 0x0F) {
        0x01 => {
            if ((address & 1) != 0) {
                data = ((data >> 8) | (data << 8)) & 0xFFFF;
            }
            if ((address & sprite_base_mask) == sprite_base) {
                const at = address & sprite_address_mask & ~@as(u32, 1);
                sat[at] = @truncate(data);
                sat[at + 1] = @truncate(data >> 8);
            }
            const at = address & 0xFFFE;
            vram[at] = @truncate(data);
            vram[at + 1] = @truncate(data >> 8);
        },
        0x03 => write_cram(data),
        0x05 => vsram[(address & 0x7E) >> 1] = data,
        else => {},
    }
    bump();
}

pub fn write_data(data: u32) void {
    pending = false;
    if (fifo_count < 16) {
        fifo_count = fifo_count + 1;
    }
    write_word(data);
    if (fill_waiting) {
        fill_latch = (data >> 8) & 0xFF;
        status = status | 2;
        fill_waiting = false;
    }
    recalculate_suspend();
}

pub fn read_data() u32 {
    var value: u32 = 0;
    pending = false;
    switch (code & 0x0F) {
        0x00 => {
            const at = address & 0xFFFE;
            value = @as(u32, vram[at]) | (@as(u32, vram[at + 1]) << 8);
        },
        0x08 => {
            const color = cram[(address & 0x7E) >> 1];
            value = ((color & 0x1C0) >> 5) | ((color & 0x038) << 2) | ((color & 0x007) << 9);
        },
        0x04 => value = vsram[(address & 0x7E) >> 1],
        else => {},
    }
    bump();
    return value;
}

fn write_register(index: u32, data: u32) void {
    var value = data;
    if ((reg[1] & 0x04) == 0 and index >= 0x0B) {
        return;
    }
    switch (index) {
        0x01 => visible_end = if ((value & 8) != 0) 0xF0 else 0xE0,
        0x02 => name_a = (value << 10) & 0xE000,
        0x03 => {
            name_window = (value << 10) & 0xF800;
            if (h40()) {
                name_window = name_window & 0xF000;
            }
        },
        0x04 => name_b = (value << 13) & 0xE000,
        0x05 => {
            sprite_base_mask = if (h40()) 0xFC00 else 0xFE00;
            sprite_address_mask = if (h40()) 0x3FF else 0x1FF;
            sprite_base = (value << 9) & sprite_base_mask;
        },
        0x07 => {
            value = value & 0x3F;
            if (border != value) {
                border = value;
                render.update_color(0x00, cram[border]);
                render.update_color(0x40, cram[border]);
                render.update_color(0x80, cram[border]);
            }
        },
        0x0C => {
            const changed = (reg[12] & 8) != (value & 8);
            reg[12] = value;
            if (changed) {
                render.sync_colors();
            }
            im2 = (value & 0x06) == 0x06;
            write_register(0x03, reg[3]);
            write_register(0x05, reg[5]);
        },
        0x0D => hscroll_base = (value << 10) & 0xFC00,
        0x10 => {
            playfield_shift = shift_table[value & 3];
            column_mask = column_mask_table[value & 3];
            row_mask = row_mask_table[(value >> 4) & 3];
            y_mask = y_mask_table[value & 3];
        },
        0x13 => dma_length = (dma_length & 0xFF00) | value,
        0x14 => dma_length = (dma_length & 0x00FF) | (value << 8),
        0x15 => dma_source = (dma_source & 0xFFFF00) | value,
        0x16 => dma_source = (dma_source & 0xFF00FF) | (value << 8),
        0x17 => dma_source = (dma_source & 0x00FFFF) | (value << 16),
        else => {},
    }
    reg[index] = value;
}

pub fn read_hv_counter(now: i64) u32 {
    const cycle: usize = @intCast(@mod(now - line_start, 3420));
    const h: u32 = if (h40()) tables.cycle2hc40[cycle] else tables.cycle2hc32[cycle];
    const tall = (reg[1] & 8) != 0;
    var v: u32 = 0;
    if (pal) {
        v = if (tall) tables.vc30_pal[v_counter] else tables.vc28_pal[v_counter];
    } else {
        v = if (tall) tables.vc30_ntsc[v_counter] else tables.vc28_ntsc[v_counter];
    }
    if (im2) {
        v = ((v << 1) | (v >> 7)) & 0xFF;
    }
    return (v << 8) | h;
}

pub fn acknowledge(level: u32) void {
    if (level == 4) {
        hint_pending = false;
        status = status & ~@as(u32, 0x80);
        vint_pending = false;
    } else if (level == 6) {
        status = status & ~@as(u32, 0x80);
        vint_pending = false;
    }
}

fn consume_length() void {
    dma_length = (dma_length -% 1) & 0xFFFF;
}

fn advance_source() void {
    dma_source = (dma_source & 0xFF0000) | ((dma_source + 1) & 0xFFFF);
}

fn check_dma() void {
    if ((status & 2) == 0) {
        return;
    }
    const blank: u32 = ((status & 8) >> 3) | @intFromBool((reg[1] & 0x40) == 0);
    const mode = reg[12] & 1;
    switch (reg[23] & 0xC0) {
        0x00, 0x40 => {
            var count = (vbus_count[mode][blank] + 1) / 2;
            for (0..256) |_| {
                const value = machine.dma_read((dma_source & 0x7FFFFF) << 1);
                advance_source();
                write_word(value);
                consume_length();
                count = count - 1;
                if (dma_length == 0 or count == 0) {
                    break;
                }
            }
            if (dma_length == 0) {
                status = status & ~@as(u32, 2);
                recalculate_suspend();
            }
        },
        0x80 => {
            var count = fill_count[mode][blank];
            for (0..256) |_| {
                write_byte(fill_latch);
                consume_length();
                count = count - 1;
                if (dma_length == 0 or count == 0) {
                    break;
                }
            }
            if (dma_length == 0) {
                status = status & ~@as(u32, 2);
            }
        },
        else => {
            var count = copy_count[mode][blank];
            for (0..256) |_| {
                const byte = vram[dma_source & 0xFFFF];
                vram[address] = byte;
                if ((address & sprite_base_mask) == sprite_base) {
                    sat[address & sprite_address_mask] = byte;
                }
                advance_source();
                bump();
                consume_length();
                count = count - 1;
                if (dma_length == 0 or count == 0) {
                    break;
                }
            }
            if (dma_length == 0) {
                status = status & ~@as(u32, 2);
            }
        },
    }
}

fn end_of_active(now: i64) void {
    line_start = now + cycle_counter;
    scanline = (scanline + 1) % lines;
    v_counter = scanline;
    render.line(scanline);
    if (scanline + 1 < visible_end) {
        render.parse_sprites(0x81 + scanline);
    } else if (scanline == lines - 1) {
        render.parse_sprites(0x80);
    }
    if (scanline <= visible_end) {
        line_counter = (line_counter -% 1) & 0xFFFF;
        if (line_counter == 0xFFFF) {
            line_counter = reg[10];
            hint_pending = true;
        }
    } else {
        line_counter = reg[10];
    }
}

fn right_border() void {
    if (scanline == visible_end) {
        status = status | 0x08;
    }
    check_dma();
    if (scanline == lines - 1) {
        if (im2) {
            status = status ^ 0x10;
            interlace = true;
            field = (status >> 4) & 1;
        } else {
            status = status & ~@as(u32, 0x10);
            interlace = false;
            field = 0;
        }
        status = status & ~@as(u32, 0x08);
    }
}

fn vertical_interrupt() void {
    machine.set_sound_interrupt(false);
    if (scanline == visible_end) {
        status = status | 0x80;
        vint_pending = true;
        machine.set_sound_interrupt(true);
        frame_done = true;
    }
}

pub fn run(now: i64) void {
    const cycles = now - last_time;
    if (fifo_count != 0) {
        const blank = (status & 8) != 0 or (reg[1] & 0x40) == 0;
        var divider: i64 = if (h40()) 190 else 214;
        if ((code & 0x0F) == 1) {
            divider = divider * 2;
        }
        var drained = @divTrunc(now - line_start, divider) - @divTrunc(last_time - line_start, divider);
        if (blank) {
            drained = 1000;
        }
        fifo_count = @max(0, fifo_count - drained);
        recalculate_suspend();
    }
    cycle_counter = cycle_counter - cycles;
    for (0..1 << 16) |_| {
        if (cycle_counter > 0) {
            break;
        }
        phase = (phase + 1) % 8;
        switch (@as(Phase, @enumFromInt(phase))) {
            .end_of_active => end_of_active(now),
            .right_border => right_border(),
            .right_blanking => status = status | 0x04,
            .vint => vertical_interrupt(),
            .left_border => status = status & ~@as(u32, 0x04),
            .hsync, .left_blanking, .remaining => {},
        }
        cycle_counter = cycle_counter + phase_cycles[phase][reg[12] & 1];
    }
    if (!suspended) {
        var level: u32 = 0;
        if (vint_pending and (reg[1] & 0x20) != 0) {
            level = 6;
        } else if (hint_pending and (reg[0] & 0x10) != 0) {
            level = 4;
        }
        machine.set_main_interrupt(level);
    }
    last_time = now;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &vram,
        &cram,
        &vsram,
        &sat,
        &reg,
        &status,
        &suspended,
        &frame_done,
        &interlace,
        &field,
        &pal,
        &lines,
        &address,
        &address_latch,
        &code,
        &pending,
        &name_a,
        &name_b,
        &name_window,
        &sprite_base,
        &hscroll_base,
        &sprite_base_mask,
        &sprite_address_mask,
        &border,
        &playfield_shift,
        &column_mask,
        &row_mask,
        &y_mask,
        &visible_end,
        &im2,
        &hint_pending,
        &vint_pending,
        &line_counter,
        &v_counter,
        &fifo_count,
        &fill_latch,
        &fill_waiting,
        &dma_source,
        &dma_length,
        &last_time,
        &cycle_counter,
        &phase,
        &line_start,
        &scanline,
    });
}
