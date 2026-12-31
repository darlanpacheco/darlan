const machine = @import("machine.zig");
const render = @import("render.zig");

const CYCLES_PER_LINE: i64 = 228;

pub var ram: [0x4000]u8 = @splat(0);
pub var palette: [32]u8 = @splat(0);
pub var registers: [16]u8 = @splat(0);
pub var status: u8 = 0;
pub var height: u32 = 192;
pub var extended: u32 = 0;
pub var mode: u32 = 0;
pub var name_table: u32 = 0;
pub var line: u32 = 0;

var latch: u8 = 0;
var pending = false;
var buffer: u8 = 0;
var code: u8 = 0;
var address: u32 = 0;
var line_counter: i32 = 0;
var vblank_pending = false;
var line_pending = false;
var lines_per_frame: u32 = 262;

pub fn reset(pal: bool) void {
    ram = @splat(0);
    palette = @splat(0);
    registers = @splat(0);
    status = 0;
    height = 192;
    extended = 0;
    mode = 0;
    name_table = 0;
    line = 0;
    latch = 0;
    pending = false;
    buffer = 0;
    code = 0;
    address = 0;
    line_counter = 0;
    vblank_pending = false;
    line_pending = false;
    lines_per_frame = if (pal) 313 else 262;
    machine.set_irq(false);
}

fn viewport() void {
    const m1: u32 = (registers[1] >> 4) & 1;
    const m3: u32 = (registers[1] >> 3) & 1;
    const m2: u32 = (registers[0] >> 1) & 1;
    const m4: u32 = (registers[0] >> 2) & 1;
    mode = (m4 << 3) | (m3 << 2) | (m2 << 1) | m1;
    const base = @as(u32, registers[2]) << 10;
    height = 192;
    extended = 0;
    name_table = base & 0x3800;
    if ((registers[0] & 0x06) == 0x06) {
        if ((registers[1] & 0x18) == 0x08) {
            height = 240;
            extended = 2;
            name_table = (base & 0x3000) | 0x0700;
        } else if ((registers[1] & 0x18) == 0x10) {
            height = 224;
            extended = 1;
            name_table = (base & 0x3000) | 0x0700;
        }
    }
}

fn write_register(index: u8, value: u8) void {
    registers[index] = value;
    switch (index) {
        0 => {
            if (line_pending) {
                machine.set_irq((value & 0x10) != 0);
            }
            viewport();
        },
        1 => {
            if (vblank_pending) {
                machine.set_irq((value & 0x20) != 0);
            }
            viewport();
        },
        2 => {
            name_table = (@as(u32, value) << 10) & 0x3800;
            viewport();
        },
        else => {},
    }
}

fn advance() void {
    address = (address + 1) & 0x3FFF;
}

pub fn write_data(value: u8) void {
    pending = false;
    if (code == 3) {
        palette[address & 0x1F] = value;
    } else {
        ram[address] = value;
    }
    advance();
}

pub fn write_control(value: u8) void {
    if (!pending) {
        address = (address & 0x3F00) | value;
        latch = value;
        pending = true;
        return;
    }
    pending = false;
    code = value >> 6;
    address = ((@as(u32, value) << 8) | latch) & 0x3FFF;
    if (code == 0) {
        buffer = ram[address];
        advance();
    }
    if (code == 2) {
        write_register(value & 0x0F, latch);
    }
}

pub fn read_data() u8 {
    pending = false;
    const value = buffer;
    buffer = ram[address];
    advance();
    return value;
}

pub fn read_status() u8 {
    const value = status;
    pending = false;
    status = 0;
    vblank_pending = false;
    line_pending = false;
    machine.set_irq(false);
    return value;
}

pub fn read_v_counter() u8 {
    const pal = lines_per_frame == 313;
    var last: u32 = 0xDA;
    var jump: u32 = 6;
    if (pal) {
        last = 0xF2;
        jump = 57;
    }
    if (extended == 1) {
        last = if (pal) 0x102 else 0xEA;
    } else if (extended == 2) {
        last = if (pal) 0x10A else 0x105;
    }
    const value = if (line <= last) line else line -% jump;
    return @truncate(value);
}

pub fn read_h_counter() u8 {
    var position: u32 = @intCast((@divFloor(@mod(machine.frame_time(), CYCLES_PER_LINE) * 3, 2)));
    if (position >= 0x128) {
        position = position + 0xAA;
    }
    return @truncate(position >> 1);
}

pub fn run_frame() void {
    const last_lines = [3]u32{ 0xC0, 0xE0, 0xF0 };
    render.text_counter = 0;
    if (mode <= 7) {
        render.parse_line(0);
    }
    line = 0;
    for (0..lines_per_frame) |_| {
        var left: i64 = CYCLES_PER_LINE - 32;
        machine.execute(CYCLES_PER_LINE - 32);
        left = CYCLES_PER_LINE - left;
        const last = last_lines[extended];
        render.render_line(line, lines_per_frame);
        if (line <= last) {
            line_counter = line_counter - 1;
            if (line_counter == -1) {
                line_counter = registers[10];
                line_pending = true;
                machine.execute(16);
                left = left - 16;
                if ((registers[0] & 0x10) != 0) {
                    machine.set_irq(true);
                }
            }
        } else {
            line_counter = registers[10];
        }
        if (line == last) {
            status = status | 0x80;
            vblank_pending = true;
            machine.execute(16);
            left = left - 16;
            if ((registers[1] & 0x20) != 0) {
                machine.set_irq(true);
            }
        }
        if (left > 0) {
            machine.execute(left);
        }
        line = line + 1;
        if (mode <= 7) {
            render.parse_line(@intCast(line));
        }
    }
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &ram,
        &palette,
        &registers,
        &status,
        &height,
        &extended,
        &mode,
        &name_table,
        &line,
        &latch,
        &pending,
        &buffer,
        &code,
        &address,
        &line_counter,
        &vblank_pending,
        &line_pending,
        &lines_per_frame,
    });
}
