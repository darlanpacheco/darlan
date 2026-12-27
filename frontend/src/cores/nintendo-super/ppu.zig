const bus = @import("bus.zig");
const dma = @import("dma.zig");
const input = @import("input.zig");

const cpum = &bus.cpum;

pub const Hooks = struct {
    start_frame: *const fn () void,
    reset_line_target: *const fn (bool, bool, bool) void,
    render_line: *const fn (u32) void,
    enter_vblank: *const fn () void,
    fetch_sprite_data: *const fn (u32) void,
};

fn hook_none() void {}
fn hook_target(is_pal: bool, interlace: bool, field: bool) void {
    _ = is_pal;
    _ = interlace;
    _ = field;
}
fn hook_line(line: u32) void {
    _ = line;
}

pub var hooks: Hooks = .{
    .start_frame = &hook_none,
    .reset_line_target = &hook_target,
    .render_line = &hook_line,
    .enter_vblank = &hook_none,
    .fetch_sprite_data = &hook_line,
};

pub var last_ts: u32 = 0;
pub var line_start_ts: u32 = 0;
pub var h_latch: u32 = 0;
pub var v_latch: u32 = 0;
pub var h_latch_read_shift: u5 = 0;
pub var v_latch_read_shift: u5 = 0;
pub var in_hdma: u32 = 0x80000000;
pub var h_time: u16 = 0;
pub var v_time: u16 = 0;
pub var irq_thing: bool = false;
pub var nmitimeen: u8 = 0;
pub var hvbjoy: u8 = 0;
pub var nmi_flag: u8 = 0;
pub var irq_flag: u8 = 0;
pub var joypad_read_counter: u8 = 0;
pub var pal: bool = false;
pub var frame_begin_vblank: bool = true;
pub var vblank: bool = false;
pub var interlace_on_sample: bool = false;
pub var line_phase: u32 = 0;
pub var line_counter: u32 = 0;
pub var lines_per_frame: u32 = 262;
pub var scanline: u32 = 0;
pub var bus_latch: [2]u8 = @splat(0);
pub var status: [2]u8 = @splat(0);
pub var screen_mode: u8 = 0;
pub var inidisp: u8 = 0;
pub var bg_mode: u8 = 0;
pub var mosaic: u8 = 0;
pub var mosaic_y_offset: u8 = 0;
pub var bg_sc: [4]u8 = @splat(0);
pub var bg_nba: [2]u8 = @splat(0);
pub var bg_offset_previous: u8 = 0;
pub var bg_hofs: [4]u16 = @splat(0);
pub var bg_vofs: [4]u16 = @splat(0);
pub var vram_address: u16 = 0;
pub var vram_read_buffer: u16 = 0;
pub var vmain_increment_mode: bool = false;
pub var vmain_address_increment: u32 = 0;
pub var vmain_translate_mask_a: u32 = 0x7FFF;
pub var vmain_translate_shift_b: u5 = 0;
pub var vmain_translate_mask_c: u32 = 0;
pub var m7_previous: u8 = 0;
pub var m7_sel: u8 = 0;
pub var m7_matrix: [4]i16 = @splat(0);
pub var m7_center: [2]i16 = @splat(0);
pub var m7_hofs: i16 = 0;
pub var m7_vofs: i16 = 0;
pub var cgram_toggle: bool = false;
pub var cgram_buffer: u8 = 0;
pub var cgram_address: u8 = 0;
pub var cgram: [256]u16 = @splat(0);
pub var ms_enable: u8 = 0;
pub var ss_enable: u8 = 0;
pub var wm_settings: [3]u8 = @splat(0);
pub var wm_main_enable: u8 = 0;
pub var wm_sub_enable: u8 = 0;
pub var wm_logic: u16 = 0;
pub var window_pos: [2][2]u8 = @splat(@splat(0));
pub var cgwsel: u8 = 0;
pub var cgadsub: u8 = 0;
pub var fixed_color: u16 = 0;
pub var obsel: u8 = 0;
pub var oam_address_low: u8 = 0;
pub var oam_address_high: u8 = 0;
pub var oam_buffer: u8 = 0;
pub var oam_address: u32 = 0;
pub var oam: [512]u8 = @splat(0);
pub var oam_high: [32]u8 = @splat(0);
pub var vram: [32768]u16 = @splat(0);
pub var skip_frame: bool = false;

fn tick() void {
    cpum.timestamp = cpum.timestamp +% bus.MEMCYC_FAST;
}

fn sign_13(value: u32) i16 {
    const shifted: u16 = @truncate(value << 3);
    return @as(i16, @bitCast(shifted)) >> 3;
}

fn write_screen_mode(address: u32, value: u8) void {
    _ = address;
    tick();
    screen_mode = value;
}

fn write_2100(address: u32, value: u8) void {
    _ = address;
    tick();
    if (((inidisp ^ value) & 0x80 & ~value) != 0) {
        oam_address = (@as(u32, oam_address_low) | ((@as(u32, oam_address_high) & 1) << 8)) << 1;
    }
    inidisp = value;
}

fn write_obsel(address: u32, value: u8) void {
    _ = address;
    tick();
    obsel = value;
}

fn write_oamaddl(address: u32, value: u8) void {
    _ = address;
    tick();
    oam_address_low = value;
    oam_address = (@as(u32, oam_address_low) | ((@as(u32, oam_address_high) & 1) << 8)) << 1;
}

fn write_oamaddh(address: u32, value: u8) void {
    _ = address;
    tick();
    oam_address_high = value;
    oam_address = (@as(u32, oam_address_low) | ((@as(u32, oam_address_high) & 1) << 8)) << 1;
}

fn write_oamdata(address: u32, value: u8) void {
    _ = address;
    tick();
    if (scanline == 112 and (inidisp & 0x80) == 0) {
        oam_high[0x18] = value;
        return;
    }
    if ((oam_address & 0x200) != 0) {
        oam_high[oam_address & 0x1F] = value;
    } else if ((oam_address & 1) != 0) {
        oam[oam_address - 1] = oam_buffer;
        oam[oam_address] = value;
    }
    if ((oam_address & 1) == 0) {
        oam_buffer = value;
    }
    oam_address = (oam_address + 1) & 0x3FF;
}

fn read_ppu1_bus_latch(address: u32) u8 {
    _ = address;
    tick();
    return bus_latch[0];
}

fn read_oamdata(address: u32) u8 {
    _ = address;
    tick();
    if ((oam_address & 0x200) != 0) {
        bus_latch[0] = oam_high[oam_address & 0x1F];
    } else {
        bus_latch[0] = oam[oam_address];
    }
    oam_address = (oam_address + 1) & 0x3FF;
    return bus_latch[0];
}

fn write_2105(address: u32, value: u8) void {
    _ = address;
    tick();
    bg_mode = value;
}

fn write_2106(address: u32, value: u8) void {
    _ = address;
    tick();
    if (((mosaic ^ value) & 0xF0) != 0) {
        mosaic_y_offset = 0;
    }
    mosaic = value;
}

fn write_bgsc(address: u32, value: u8) void {
    tick();
    bg_sc[(address & 0xFF) - 0x07] = value;
}

fn write_bgnba(address: u32, value: u8) void {
    tick();
    bg_nba[(address & 0xFF) - 0x0B] = value;
}

fn write_bghofs_first(address: u32, value: u8) void {
    tick();
    const index = ((address & 0xFF) >> 1) - (0x0D >> 1);
    bg_hofs[index] = @as(u16, bg_offset_previous) | ((@as(u16, value) & 3) << 8);
    bg_offset_previous = value;
    m7_hofs = sign_13(@as(u32, m7_previous) | ((@as(u32, value) & 0x1F) << 8));
    m7_previous = value;
}

fn write_bghofs(address: u32, value: u8) void {
    tick();
    const index = ((address & 0xFF) >> 1) - (0x0D >> 1);
    bg_hofs[index] = @as(u16, bg_offset_previous) | ((@as(u16, value) & 3) << 8);
    bg_offset_previous = value;
}

fn write_bgvofs_first(address: u32, value: u8) void {
    tick();
    const index = ((address & 0xFF) >> 1) - (0x0E >> 1);
    bg_vofs[index] = @as(u16, bg_offset_previous) | ((@as(u16, value) & 3) << 8);
    bg_offset_previous = value;
    m7_vofs = sign_13(@as(u32, m7_previous) | ((@as(u32, value) & 0x1F) << 8));
    m7_previous = value;
}

fn write_bgvofs(address: u32, value: u8) void {
    tick();
    const index = ((address & 0xFF) >> 1) - (0x0E >> 1);
    bg_vofs[index] = @as(u16, bg_offset_previous) | ((@as(u16, value) & 3) << 8);
    bg_offset_previous = value;
}

fn vram_translated_address() u16 {
    const address: u32 = vram_address;
    const result = (address & vmain_translate_mask_a) | ((address >> vmain_translate_shift_b) & 7) | ((address << 3) & vmain_translate_mask_c);
    return @truncate(result);
}

fn write_2115(address: u32, value: u8) void {
    _ = address;
    const increments = [4]u32{ 1, 32, 128, 128 };
    const masks_a = [4]u32{ 0x7FFF, 0x7F00, 0x7E00, 0x7C00 };
    const shifts = [4]u5{ 0, 5, 6, 7 };
    const masks_c = [4]u32{ 0, 0x0F8, 0x1F8, 0x3F8 };
    tick();
    vmain_increment_mode = (value & 0x80) != 0;
    vmain_address_increment = increments[value & 3];
    const index = (value >> 2) & 3;
    vmain_translate_mask_a = masks_a[index];
    vmain_translate_shift_b = shifts[index];
    vmain_translate_mask_c = masks_c[index];
}

fn write_2116(address: u32, value: u8) void {
    _ = address;
    tick();
    vram_address = (vram_address & 0xFF00) | value;
    vram_read_buffer = vram[vram_translated_address() & 0x7FFF];
}

fn write_2117(address: u32, value: u8) void {
    _ = address;
    tick();
    vram_address = (vram_address & 0x00FF) | (@as(u16, value) << 8);
    vram_read_buffer = vram[vram_translated_address() & 0x7FFF];
}

fn write_2118(address: u32, value: u8) void {
    _ = address;
    tick();
    if (in_hdma != 0x80000000 and (inidisp & 0x80) == 0) {
        return;
    }
    const index = vram_translated_address() & 0x7FFF;
    vram[index] = (vram[index] & 0xFF00) | value;
    if (!vmain_increment_mode) {
        vram_address = vram_address +% @as(u16, @intCast(vmain_address_increment));
    }
}

fn write_2119(address: u32, value: u8) void {
    _ = address;
    tick();
    if (in_hdma != 0x80000000 and (inidisp & 0x80) == 0) {
        return;
    }
    const index = vram_translated_address() & 0x7FFF;
    vram[index] = (vram[index] & 0x00FF) | (@as(u16, value) << 8);
    if (vmain_increment_mode) {
        vram_address = vram_address +% @as(u16, @intCast(vmain_address_increment));
    }
}

fn read_2139(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[0] = @truncate(vram_read_buffer);
    if (!vmain_increment_mode) {
        vram_read_buffer = vram[vram_translated_address() & 0x7FFF];
        vram_address = vram_address +% @as(u16, @intCast(vmain_address_increment));
    }
    return bus_latch[0];
}

fn read_213a(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[0] = @truncate(vram_read_buffer >> 8);
    if (vmain_increment_mode) {
        vram_read_buffer = vram[vram_translated_address() & 0x7FFF];
        vram_address = vram_address +% @as(u16, @intCast(vmain_address_increment));
    }
    return bus_latch[0];
}

fn write_211a(address: u32, value: u8) void {
    _ = address;
    tick();
    m7_sel = value & 0xC3;
}

fn write_m7_matrix(address: u32, value: u8) void {
    tick();
    const word: u16 = @as(u16, m7_previous) | (@as(u16, value) << 8);
    m7_matrix[(address & 0xFF) - 0x1B] = @bitCast(word);
    m7_previous = value;
}

fn m7_product() u32 {
    const left: i32 = m7_matrix[0];
    const right_word: u16 = @bitCast(m7_matrix[1]);
    const right_byte: u8 = @truncate(right_word >> 8);
    const right: i32 = @as(i8, @bitCast(right_byte));
    return @bitCast(left *% right);
}

fn read_m7_multiplier_0(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[0] = @truncate(m7_product());
    return bus_latch[0];
}

fn read_m7_multiplier_8(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[0] = @truncate(m7_product() >> 8);
    return bus_latch[0];
}

fn read_m7_multiplier_16(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[0] = @truncate(m7_product() >> 16);
    return bus_latch[0];
}

fn write_m7_center(address: u32, value: u8) void {
    tick();
    m7_center[(address & 0xFF) - 0x1F] = sign_13(@as(u32, m7_previous) | ((@as(u32, value) & 0x1F) << 8));
    m7_previous = value;
}

fn write_cgadd(address: u32, value: u8) void {
    _ = address;
    tick();
    cgram_address = value;
    cgram_toggle = false;
}

fn write_cgdata(address: u32, value: u8) void {
    _ = address;
    tick();
    if (cgram_toggle) {
        cgram[cgram_address] = ((@as(u16, value) & 0x7F) << 8) | cgram_buffer;
        cgram_address = cgram_address +% 1;
    } else {
        cgram_buffer = value;
    }
    cgram_toggle = !cgram_toggle;
}

fn read_cgdata(address: u32) u8 {
    _ = address;
    tick();
    if (cgram_toggle) {
        bus_latch[1] = (bus_latch[1] & 0x80) | @as(u8, @truncate(cgram[cgram_address] >> 8));
        cgram_address = cgram_address +% 1;
    } else {
        bus_latch[1] = @truncate(cgram[cgram_address]);
    }
    cgram_toggle = !cgram_toggle;
    return bus_latch[1];
}

fn write_ms_enable(address: u32, value: u8) void {
    _ = address;
    tick();
    ms_enable = value & 0x1F;
}

fn write_ss_enable(address: u32, value: u8) void {
    _ = address;
    tick();
    ss_enable = value & 0x1F;
}

fn write_wm_main_enable(address: u32, value: u8) void {
    _ = address;
    tick();
    wm_main_enable = value;
}

fn write_wm_sub_enable(address: u32, value: u8) void {
    _ = address;
    tick();
    wm_sub_enable = value;
}

fn write_wm_logic_low(address: u32, value: u8) void {
    _ = address;
    tick();
    wm_logic = (wm_logic & 0xFF00) | value;
}

fn write_wm_logic_high(address: u32, value: u8) void {
    _ = address;
    tick();
    wm_logic = (wm_logic & 0x00FF) | ((@as(u16, value) & 0xF) << 8);
}

fn write_wm_settings(address: u32, value: u8) void {
    tick();
    wm_settings[(address & 0xFF) - 0x23] = value;
}

fn write_window_pos(address: u32, value: u8) void {
    tick();
    const index = (address & 0xFF) - 0x26;
    window_pos[index >> 1][index & 1] = value;
}

fn write_cgwsel(address: u32, value: u8) void {
    _ = address;
    tick();
    cgwsel = value;
}

fn write_cgadsub(address: u32, value: u8) void {
    _ = address;
    tick();
    cgadsub = value;
}

fn write_coldata(address: u32, value: u8) void {
    _ = address;
    tick();
    const color: u16 = value & 0x1F;
    if ((value & 0x20) != 0) {
        fixed_color = (fixed_color & ~@as(u16, 0x1F << 0)) | (color << 0);
    }
    if ((value & 0x40) != 0) {
        fixed_color = (fixed_color & ~@as(u16, 0x1F << 5)) | (color << 5);
    }
    if ((value & 0x80) != 0) {
        fixed_color = (fixed_color & ~@as(u16, 0x1F << 10)) | (color << 10);
    }
}

fn read_hv_latch_trigger(address: u32) u8 {
    _ = address;
    tick();
    h_latch = (cpum.timestamp -% line_start_ts) >> 2;
    v_latch = scanline;
    if (h_latch >= 340) {
        if (h_latch == 340) {
            h_latch = 339;
        } else {
            h_latch = h_latch - 341;
            const extra: u32 = ((~@as(u32, status[1]) >> 7) & screen_mode & 1);
            v_latch = (v_latch + 1) % (lines_per_frame + extra);
        }
    }
    status[1] = status[1] | 0x40;
    return cpum.mdr;
}

fn read_h_latch(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[1] = @truncate((h_latch | ((@as(u32, bus_latch[1]) & 0xFE) << 8)) >> h_latch_read_shift);
    h_latch_read_shift = h_latch_read_shift ^ 8;
    return bus_latch[1];
}

fn read_v_latch(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[1] = @truncate((v_latch | ((@as(u32, bus_latch[1]) & 0xFE) << 8)) >> v_latch_read_shift);
    v_latch_read_shift = v_latch_read_shift ^ 8;
    return bus_latch[1];
}

fn read_ppu1_status(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[0] = (bus_latch[0] & 0x10) | status[0];
    return bus_latch[0];
}

fn read_ppu2_status(address: u32) u8 {
    _ = address;
    tick();
    bus_latch[1] = (bus_latch[1] & 0x20) | status[1];
    status[1] = status[1] & ~@as(u8, 0x40);
    h_latch_read_shift = 0;
    v_latch_read_shift = 0;
    return bus_latch[1];
}

fn write_nmitimeen(address: u32, value: u8) void {
    _ = address;
    tick();
    if (nmitimeen != value) {
        if (cpum.timestamp >= bus.event_time_of(bus.EVENT_PPU) and !dma.in_bus_access) {
            bus.handle_events();
        }
        nmitimeen = value;
        if ((nmitimeen & 0x30) == 0) {
            irq_flag = 0;
        }
        cpum.set_nmi((nmi_flag & nmitimeen & 0x80) != 0);
        cpum.set_irq(irq_flag != 0, 0);
        const when = if (in_hdma != 0x80000000) in_hdma else cpum.timestamp;
        bus.set_event(bus.EVENT_PPU_LINEIRQ, update_line_irq(when));
    }
}

fn write_htime(address: u32, value: u8) void {
    tick();
    const shift: u4 = @intCast((~address & 1) << 3);
    const old = h_time;
    h_time = h_time & (@as(u16, 0xFF00) >> shift);
    h_time = h_time | (@as(u16, value) << shift);
    h_time = h_time & 0x1FF;
    if (h_time != old) {
        const when = if (in_hdma != 0x80000000) in_hdma else cpum.timestamp;
        bus.set_event(bus.EVENT_PPU_LINEIRQ, update_line_irq(when));
    }
}

fn write_vtime(address: u32, value: u8) void {
    tick();
    const shift: u4 = @intCast((~address & 1) << 3);
    const old = v_time;
    v_time = v_time & (@as(u16, 0xFF00) >> shift);
    v_time = v_time | (@as(u16, value) << shift);
    v_time = v_time & 0x1FF;
    if (v_time != old) {
        const when = if (in_hdma != 0x80000000) in_hdma else cpum.timestamp;
        bus.set_event(bus.EVENT_PPU_LINEIRQ, update_line_irq(when));
    }
}

fn read_4210(address: u32) u8 {
    _ = address;
    tick();
    if (cpum.timestamp >= bus.event_time_of(bus.EVENT_PPU) and !dma.in_bus_access) {
        bus.handle_events();
    }
    const result: u8 = nmi_flag | 0x01 | (cpum.mdr & 0x70);
    nmi_flag = 0;
    cpum.set_nmi(false);
    return result;
}

fn read_4211(address: u32) u8 {
    _ = address;
    tick();
    const result: u8 = irq_flag | (cpum.mdr & 0x7F);
    irq_flag = 0;
    cpum.set_irq(false, 0);
    return result;
}

fn read_4212(address: u32) u8 {
    _ = address;
    tick();
    return hvbjoy;
}

fn read_4213(address: u32) u8 {
    _ = address;
    tick();
    return 0;
}

pub fn update_line_irq(timestamp: u32) u32 {
    var result: u32 = bus.EVENT_MAXTS;
    var new_irq_thing = false;
    if ((nmitimeen & 0x30) != 0) {
        if (scanline == v_time or (nmitimeen & 0x20) == 0) {
            if ((nmitimeen & 0x10) == 0) {
                new_irq_thing = true;
            } else if (h_time < 340) {
                const difference: i32 = @bitCast((timestamp -% line_start_ts) -% (@as(u32, h_time) << 2));
                if (difference < 0) {
                    result = timestamp -% @as(u32, @bitCast(difference));
                } else if (difference < 4) {
                    new_irq_thing = true;
                    result = timestamp +% 4;
                }
            }
        }
    }
    if (new_irq_thing and !irq_thing and irq_flag == 0) {
        irq_flag = 0x80;
        cpum.set_irq(true, 0);
    }
    irq_thing = new_irq_thing;
    return result;
}

const render_line_delay: u32 = 512;

pub fn update(timestamp: u32) u32 {
    line_counter = line_counter -% (timestamp -% last_ts);
    if (line_counter == 0) {
        line_phase = (line_phase + 1) % 4;
        if (line_phase == 0) {
            const extra: u32 = ((~@as(u32, status[1]) >> 7) & screen_mode & 1);
            scanline = (scanline + 1) % (lines_per_frame + extra);
            line_start_ts = timestamp;
            hvbjoy = hvbjoy & ~@as(u8, 0x40);
            bus.set_event(bus.EVENT_PPU_LINEIRQ, update_line_irq(timestamp));
            if (joypad_read_counter > 0) {
                if (joypad_read_counter == 3) {
                    input.auto_read();
                }
                joypad_read_counter = joypad_read_counter - 1;
                if (joypad_read_counter == 0) {
                    hvbjoy = hvbjoy & ~@as(u8, 0x01);
                }
            }
            if (scanline == 0) {
                vblank = false;
                status[0] = status[0] & ~@as(u8, 0xC0);
                status[1] = status[1] ^ 0x80;
                interlace_on_sample = (screen_mode & 1) != 0;
                hvbjoy = hvbjoy & ~@as(u8, 0x80);
                nmi_flag = 0;
                cpum.set_nmi(false);
                dma.init_hdma();
                if (!frame_begin_vblank) {
                    cpum.running_mask = 0;
                }
            } else if (!vblank and scanline >= (if ((screen_mode & 0x04) != 0) @as(u32, 0xF0) else 0xE1)) {
                vblank = true;
                hooks.enter_vblank();
                if (frame_begin_vblank) {
                    cpum.running_mask = 0;
                } else {
                    input.update_physical_state();
                }
                hvbjoy = hvbjoy | 0x80;
                nmi_flag = 0x80;
                cpum.set_nmi((nmi_flag & nmitimeen & 0x80) != 0);
                if ((nmitimeen & 0x01) != 0) {
                    joypad_read_counter = 3;
                    hvbjoy = hvbjoy | 0x01;
                }
                if ((inidisp & 0x80) == 0) {
                    oam_address = (@as(u32, oam_address_low) | ((@as(u32, oam_address_high) & 1) << 8)) << 1;
                }
            }
            line_counter = line_counter +% render_line_delay;
        } else if (line_phase == 1) {
            if (scanline == 1) {
                skip_frame = false;
                hooks.reset_line_target(pal, interlace_on_sample, (status[1] & 0x80) != 0);
            }
            if (!vblank) {
                if (scanline > 0 and scanline < 240 and !skip_frame) {
                    hooks.render_line(scanline);
                }
            }
            line_counter = line_counter +% (534 - render_line_delay);
        } else if (line_phase == 2) {
            cpum.timestamp = cpum.timestamp +% 40;
            line_counter = line_counter +% (1096 - 534);
        } else if (line_phase == 3) {
            hvbjoy = hvbjoy | 0x40;
            if (!vblank) {
                in_hdma = timestamp;
                dma.run_hdma();
                in_hdma = 0x80000000;
                hooks.fetch_sprite_data(scanline);
            }
            line_counter = line_counter +% (1364 - 1096);
        }
    }
    last_ts = timestamp;
    return timestamp +% line_counter;
}

pub fn reset_timestamps() void {
    line_start_ts = line_start_ts -% last_ts;
    last_ts = 0;
}

pub fn start_frame() void {
    input.update_physical_state();
    hooks.start_frame();
}

pub fn init(is_pal: bool, is_pal_ppu_bit: bool) void {
    last_ts = 0;
    line_start_ts = 0;
    pal = is_pal;
    frame_begin_vblank = true;
    lines_per_frame = if (is_pal) 312 else 262;
    in_hdma = 0x80000000;
    interlace_on_sample = false;
    bus.set_b_handler(0x00, &bus.ob_read_fast, &write_2100);
    bus.set_b_handler(0x01, &bus.ob_read_fast, &write_obsel);
    bus.set_b_handler(0x02, &bus.ob_read_fast, &write_oamaddl);
    bus.set_b_handler(0x03, &bus.ob_read_fast, &write_oamaddh);
    bus.set_b_handler(0x04, &read_ppu1_bus_latch, &write_oamdata);
    bus.set_b_handler(0x05, &read_ppu1_bus_latch, &write_2105);
    bus.set_b_handler(0x06, &read_ppu1_bus_latch, &write_2106);
    bus.set_b_handler(0x07, &bus.ob_read_fast, &write_bgsc);
    bus.set_b_handler(0x08, &read_ppu1_bus_latch, &write_bgsc);
    bus.set_b_handler(0x09, &read_ppu1_bus_latch, &write_bgsc);
    bus.set_b_handler(0x0A, &read_ppu1_bus_latch, &write_bgsc);
    bus.set_b_handler(0x0B, &bus.ob_read_fast, &write_bgnba);
    bus.set_b_handler(0x0C, &bus.ob_read_fast, &write_bgnba);
    bus.set_b_handler(0x0D, &bus.ob_read_fast, &write_bghofs_first);
    bus.set_b_handler(0x0F, &bus.ob_read_fast, &write_bghofs);
    bus.set_b_handler(0x11, &bus.ob_read_fast, &write_bghofs);
    bus.set_b_handler(0x13, &bus.ob_read_fast, &write_bghofs);
    bus.set_b_handler(0x0E, &bus.ob_read_fast, &write_bgvofs_first);
    bus.set_b_handler(0x10, &bus.ob_read_fast, &write_bgvofs);
    bus.set_b_handler(0x12, &bus.ob_read_fast, &write_bgvofs);
    bus.set_b_handler(0x14, &read_ppu1_bus_latch, &write_bgvofs);
    bus.set_b_handler(0x15, &read_ppu1_bus_latch, &write_2115);
    bus.set_b_handler(0x16, &read_ppu1_bus_latch, &write_2116);
    bus.set_b_handler(0x17, &bus.ob_read_fast, &write_2117);
    bus.set_b_handler(0x18, &read_ppu1_bus_latch, &write_2118);
    bus.set_b_handler(0x19, &read_ppu1_bus_latch, &write_2119);
    bus.set_b_handler(0x1A, &read_ppu1_bus_latch, &write_211a);
    bus.set_b_handler(0x1B, &bus.ob_read_fast, &write_m7_matrix);
    bus.set_b_handler(0x1C, &bus.ob_read_fast, &write_m7_matrix);
    bus.set_b_handler(0x1D, &bus.ob_read_fast, &write_m7_matrix);
    bus.set_b_handler(0x1E, &bus.ob_read_fast, &write_m7_matrix);
    bus.set_b_handler(0x1F, &bus.ob_read_fast, &write_m7_center);
    bus.set_b_handler(0x20, &bus.ob_read_fast, &write_m7_center);
    bus.set_b_handler(0x21, &bus.ob_read_fast, &write_cgadd);
    bus.set_b_handler(0x22, &bus.ob_read_fast, &write_cgdata);
    bus.set_b_handler(0x23, &bus.ob_read_fast, &write_wm_settings);
    bus.set_b_handler(0x24, &read_ppu1_bus_latch, &write_wm_settings);
    bus.set_b_handler(0x25, &read_ppu1_bus_latch, &write_wm_settings);
    bus.set_b_handler(0x26, &read_ppu1_bus_latch, &write_window_pos);
    bus.set_b_handler(0x27, &bus.ob_read_fast, &write_window_pos);
    bus.set_b_handler(0x28, &read_ppu1_bus_latch, &write_window_pos);
    bus.set_b_handler(0x29, &read_ppu1_bus_latch, &write_window_pos);
    bus.set_b_handler(0x2A, &read_ppu1_bus_latch, &write_wm_logic_low);
    bus.set_b_handler(0x2B, &bus.ob_read_fast, &write_wm_logic_high);
    bus.set_b_handler(0x2C, &bus.ob_read_fast, &write_ms_enable);
    bus.set_b_handler(0x2D, &bus.ob_read_fast, &write_ss_enable);
    bus.set_b_handler(0x2E, &bus.ob_read_fast, &write_wm_main_enable);
    bus.set_b_handler(0x2F, &bus.ob_read_fast, &write_wm_sub_enable);
    bus.set_b_handler(0x30, &bus.ob_read_fast, &write_cgwsel);
    bus.set_b_handler(0x31, &bus.ob_read_fast, &write_cgadsub);
    bus.set_b_handler(0x32, &bus.ob_read_fast, &write_coldata);
    bus.set_b_handler(0x33, &bus.ob_read_fast, &write_screen_mode);
    bus.set_b_handler(0x34, &read_m7_multiplier_0, &bus.ob_write_fast);
    bus.set_b_handler(0x35, &read_m7_multiplier_8, &bus.ob_write_fast);
    bus.set_b_handler(0x36, &read_m7_multiplier_16, &bus.ob_write_fast);
    bus.set_b_handler(0x37, &read_hv_latch_trigger, &bus.ob_write_fast);
    bus.set_b_handler(0x38, &read_oamdata, &bus.ob_write_fast);
    bus.set_b_handler(0x39, &read_2139, &bus.ob_write_fast);
    bus.set_b_handler(0x3A, &read_213a, &bus.ob_write_fast);
    bus.set_b_handler(0x3B, &read_cgdata, &bus.ob_write_fast);
    bus.set_b_handler(0x3C, &read_h_latch, &bus.ob_write_fast);
    bus.set_b_handler(0x3D, &read_v_latch, &bus.ob_write_fast);
    bus.set_b_handler(0x3E, &read_ppu1_status, &bus.ob_write_fast);
    bus.set_b_handler(0x3F, &read_ppu2_status, &bus.ob_write_fast);
    status[0] = 1;
    status[1] = (@as(u8, @intFromBool(is_pal_ppu_bit)) << 4) | 2;
    for (0..256) |bank| {
        if (bank <= 0x3F or (bank >= 0x80 and bank <= 0xBF)) {
            const base: u32 = @intCast(bank << 16);
            bus.set_a_handler(base | 0x4200, &bus.ob_read_fast, &write_nmitimeen);
            bus.set_a_handlers(base | 0x4207, base | 0x4208, &bus.ob_read_fast, &write_htime);
            bus.set_a_handlers(base | 0x4209, base | 0x420A, &bus.ob_read_fast, &write_vtime);
            bus.set_a_handler(base | 0x4210, &read_4210, &bus.ob_write_fast);
            bus.set_a_handler(base | 0x4211, &read_4211, &bus.ob_write_fast);
            bus.set_a_handler(base | 0x4212, &read_4212, &bus.ob_write_fast);
            bus.set_a_handler(base | 0x4213, &read_4213, &bus.ob_write_fast);
        }
    }
}

pub fn reset(powering_up: bool) void {
    irq_thing = false;
    h_latch = 0;
    v_latch = 0;
    h_latch_read_shift = 0;
    v_latch_read_shift = 0;
    bus_latch = @splat(0);
    status[0] = status[0] & ~@as(u8, 0xC0);
    status[1] = status[1] & ~@as(u8, 0xC0);
    scanline = lines_per_frame - 1;
    line_phase = 3;
    line_counter = 1;
    vblank = false;
    if (powering_up) {
        vram = @splat(0);
    }
    screen_mode = 0;
    inidisp = 0;
    bg_mode = 0;
    mosaic = 0;
    mosaic_y_offset = 0;
    bg_sc = @splat(0);
    bg_nba = @splat(0);
    bg_offset_previous = 0;
    bg_hofs = @splat(0);
    bg_vofs = @splat(0);
    vram_address = 0;
    vram_read_buffer = 0;
    vmain_increment_mode = false;
    vmain_address_increment = 0;
    vmain_translate_mask_a = 0x7FFF;
    vmain_translate_shift_b = 0;
    vmain_translate_mask_c = 0;
    m7_previous = 0;
    m7_sel = 0;
    m7_matrix = @splat(0);
    m7_center = @splat(0);
    m7_hofs = 0;
    m7_vofs = 0;
    cgram_toggle = false;
    cgram_buffer = 0;
    cgram_address = 0;
    if (powering_up) {
        cgram = @splat(0);
    }
    ms_enable = 0;
    ss_enable = 0;
    wm_settings = @splat(0);
    wm_main_enable = 0;
    wm_sub_enable = 0;
    wm_logic = 0;
    window_pos = @splat(@splat(0));
    cgwsel = 0;
    cgadsub = 0;
    fixed_color = 0;
    obsel = 0;
    oam_address_low = 0;
    oam_address_high = 0;
    oam_buffer = 0;
    oam_address = 0;
    if (powering_up) {
        oam = @splat(0);
        oam_high = @splat(0);
    }
    if (powering_up) {
        h_time = 0x1FF;
        v_time = 0x1FF;
    }
    joypad_read_counter = 0;
    hvbjoy = 0;
    nmi_flag = 0;
    irq_flag = 0;
    nmitimeen = 0;
    cpum.set_nmi(false);
    cpum.set_irq(false, 0);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &hooks,
        &last_ts,
        &line_start_ts,
        &h_latch,
        &v_latch,
        &h_latch_read_shift,
        &v_latch_read_shift,
        &in_hdma,
        &h_time,
        &v_time,
        &irq_thing,
        &nmitimeen,
        &hvbjoy,
        &nmi_flag,
        &irq_flag,
        &joypad_read_counter,
        &pal,
        &frame_begin_vblank,
        &vblank,
        &interlace_on_sample,
        &line_phase,
        &line_counter,
        &lines_per_frame,
        &scanline,
        &bus_latch,
        &status,
        &screen_mode,
        &inidisp,
        &bg_mode,
        &mosaic,
        &mosaic_y_offset,
        &bg_sc,
        &bg_nba,
        &bg_offset_previous,
        &bg_hofs,
        &bg_vofs,
        &vram_address,
        &vram_read_buffer,
        &vmain_increment_mode,
        &vmain_address_increment,
        &vmain_translate_mask_a,
        &vmain_translate_shift_b,
        &vmain_translate_mask_c,
        &m7_previous,
        &m7_sel,
        &m7_matrix,
        &m7_center,
        &m7_hofs,
        &m7_vofs,
        &cgram_toggle,
        &cgram_buffer,
        &cgram_address,
        &cgram,
        &ms_enable,
        &ss_enable,
        &wm_settings,
        &wm_main_enable,
        &wm_sub_enable,
        &wm_logic,
        &window_pos,
        &cgwsel,
        &cgadsub,
        &fixed_color,
        &obsel,
        &oam_address_low,
        &oam_address_high,
        &oam_buffer,
        &oam_address,
        &oam,
        &oam_high,
        &vram,
        &skip_frame,
    });
}
