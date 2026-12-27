const gba = @import("gba.zig");
const memory = @import("memory.zig");
const video = @import("video.zig");
const audio = @import("audio.zig");
const dma = @import("dma.zig");
const timer = @import("timer.zig");
const sio = @import("sio.zig");

pub const ADDRESS_DISPCNT: u32 = 0x000;
pub const ADDRESS_DISPSTAT: u32 = 0x004;
pub const ADDRESS_VCOUNT: u32 = 0x006;
pub const ADDRESS_BG0CNT: u32 = 0x008;
pub const ADDRESS_BG1CNT: u32 = 0x00A;
pub const ADDRESS_BG2CNT: u32 = 0x00C;
pub const ADDRESS_BG3CNT: u32 = 0x00E;
pub const ADDRESS_BG0HOFS: u32 = 0x010;
pub const ADDRESS_BG2PA: u32 = 0x020;
pub const ADDRESS_BG2PD: u32 = 0x026;
pub const ADDRESS_BG3PA: u32 = 0x030;
pub const ADDRESS_BG3PD: u32 = 0x036;
pub const ADDRESS_WIN0H: u32 = 0x040;
pub const ADDRESS_WININ: u32 = 0x048;
pub const ADDRESS_WINOUT: u32 = 0x04A;
pub const ADDRESS_MOSAIC: u32 = 0x04C;
pub const ADDRESS_BLDCNT: u32 = 0x050;
pub const ADDRESS_BLDALPHA: u32 = 0x052;
pub const ADDRESS_BLDY: u32 = 0x054;
pub const ADDRESS_SOUND1CNT_LO: u32 = 0x060;
pub const ADDRESS_SOUND1CNT_HI: u32 = 0x062;
pub const ADDRESS_SOUND1CNT_X: u32 = 0x064;
pub const ADDRESS_SOUND2CNT_LO: u32 = 0x068;
pub const ADDRESS_SOUND2CNT_HI: u32 = 0x06C;
pub const ADDRESS_SOUND3CNT_LO: u32 = 0x070;
pub const ADDRESS_SOUND3CNT_HI: u32 = 0x072;
pub const ADDRESS_SOUND3CNT_X: u32 = 0x074;
pub const ADDRESS_SOUND4CNT_LO: u32 = 0x078;
pub const ADDRESS_SOUND4CNT_HI: u32 = 0x07C;
pub const ADDRESS_SOUNDCNT_LO: u32 = 0x080;
pub const ADDRESS_SOUNDCNT_HI: u32 = 0x082;
pub const ADDRESS_SOUNDCNT_X: u32 = 0x084;
pub const ADDRESS_SOUNDBIAS: u32 = 0x088;
pub const ADDRESS_WAVE_RAM0_LO: u32 = 0x090;
pub const ADDRESS_WAVE_RAM3_HI: u32 = 0x09E;
pub const ADDRESS_FIFO_A_LO: u32 = 0x0A0;
pub const ADDRESS_FIFO_A_HI: u32 = 0x0A2;
pub const ADDRESS_FIFO_B_LO: u32 = 0x0A4;
pub const ADDRESS_FIFO_B_HI: u32 = 0x0A6;
pub const ADDRESS_DMA0SAD_LO: u32 = 0x0B0;
pub const ADDRESS_DMA3CNT_HI: u32 = 0x0DE;
pub const ADDRESS_TM0CNT_LO: u32 = 0x100;
pub const ADDRESS_TM3CNT_HI: u32 = 0x10E;
pub const ADDRESS_SIODATA32_LO: u32 = 0x120;
pub const ADDRESS_SIODATA32_HI: u32 = 0x122;
pub const ADDRESS_SIOMULTI0: u32 = 0x120;
pub const ADDRESS_SIOMULTI3: u32 = 0x126;
pub const ADDRESS_SIOCNT: u32 = 0x128;
pub const ADDRESS_SIOMLT_SEND: u32 = 0x12A;
pub const ADDRESS_SIODATA8: u32 = 0x12A;
pub const ADDRESS_KEYINPUT: u32 = 0x130;
pub const ADDRESS_KEYCNT: u32 = 0x132;
pub const ADDRESS_RCNT: u32 = 0x134;
pub const ADDRESS_JOYCNT: u32 = 0x140;
pub const ADDRESS_JOY_RECV_LO: u32 = 0x150;
pub const ADDRESS_JOY_RECV_HI: u32 = 0x152;
pub const ADDRESS_JOY_TRANS_LO: u32 = 0x154;
pub const ADDRESS_JOY_TRANS_HI: u32 = 0x156;
pub const ADDRESS_JOYSTAT: u32 = 0x158;
pub const ADDRESS_IE: u32 = 0x200;
pub const ADDRESS_IF: u32 = 0x202;
pub const ADDRESS_WAITCNT: u32 = 0x204;
pub const ADDRESS_IME: u32 = 0x208;
pub const ADDRESS_MAX: u32 = 0x20A;
pub const ADDRESS_INTERNAL_EXWAITCNT_LO: u32 = 0x210;
pub const ADDRESS_INTERNAL_EXWAITCNT_HI: u32 = 0x212;
pub const ADDRESS_POSTFLG: u32 = 0x300;
pub const ADDRESS_EXWAITCNT_LO: u32 = 0x800;
pub const ADDRESS_EXWAITCNT_HI: u32 = 0x802;

pub const REG_DISPCNT: u32 = ADDRESS_DISPCNT >> 1;
pub const REG_DISPSTAT: u32 = ADDRESS_DISPSTAT >> 1;
pub const REG_VCOUNT: u32 = ADDRESS_VCOUNT >> 1;
pub const REG_SOUNDCNT_X: u32 = ADDRESS_SOUNDCNT_X >> 1;
pub const REG_SIOMULTI0: u32 = ADDRESS_SIOMULTI0 >> 1;
pub const REG_KEYINPUT: u32 = ADDRESS_KEYINPUT >> 1;
pub const REG_KEYCNT: u32 = ADDRESS_KEYCNT >> 1;
pub const REG_JOYCNT: u32 = ADDRESS_JOYCNT >> 1;
pub const REG_JOYSTAT: u32 = ADDRESS_JOYSTAT >> 1;
pub const REG_IE: u32 = ADDRESS_IE >> 1;
pub const REG_IF: u32 = ADDRESS_IF >> 1;
pub const REG_IME: u32 = ADDRESS_IME >> 1;
pub const REG_POSTFLG: u32 = ADDRESS_POSTFLG >> 1;

const SIZE_IO: u32 = 0x400;
const JOYSTAT_TRANS: u32 = 8;
const JOYSTAT_RECV: u32 = 2;

pub var registers: [512]u32 = @splat(0);

pub fn reset() void {
    registers[REG_DISPCNT] = 0x0080;
    registers[ADDRESS_RCNT >> 1] = 0x8000;
    registers[REG_KEYINPUT] = 0x3FF;
    registers[ADDRESS_SOUNDBIAS >> 1] = 0x200;
    registers[ADDRESS_BG2PA >> 1] = 0x100;
    registers[ADDRESS_BG2PD >> 1] = 0x100;
    registers[ADDRESS_BG3PA >> 1] = 0x100;
    registers[ADDRESS_BG3PD >> 1] = 0x100;
    registers[ADDRESS_INTERNAL_EXWAITCNT_LO >> 1] = 0x20;
    registers[ADDRESS_INTERNAL_EXWAITCNT_HI >> 1] = 0xD00;
    registers[REG_VCOUNT] = 0x7E;
    registers[REG_POSTFLG] = 1;
}

fn store(address: u32, value: u32) void {
    registers[address >> 1] = value & 0xFFFF;
}

fn write_paired_low(address: u32, value: u32) void {
    write32(address, (registers[(address >> 1) + 1] << 16) | value);
}

fn write_paired_high(address: u32, value: u32) void {
    write32(address - 2, registers[(address >> 1) - 1] | (value << 16));
}

pub fn write(address: u32, input: u32) void {
    var value = input & 0xFFFF;
    var target = address;

    if (address < ADDRESS_SOUND1CNT_LO and (address > ADDRESS_VCOUNT or address < ADDRESS_DISPSTAT)) {
        store(address, video.write_register(address, value));
        return;
    }

    if (address >= ADDRESS_SOUND1CNT_LO and address <= ADDRESS_SOUNDCNT_LO and !audio.enabled) {
        return;
    }

    switch (address) {
        ADDRESS_DISPSTAT => value = video.write_dispstat(value),
        ADDRESS_VCOUNT => return,
        ADDRESS_SOUND1CNT_LO => {
            audio.write_sound1cnt_lo(value);
            value = value & 0x007F;
        },
        ADDRESS_SOUND1CNT_HI => {
            audio.write_sound1cnt_hi(value);
            value = value & 0xFFC0;
        },
        ADDRESS_SOUND1CNT_X => {
            audio.write_sound1cnt_x(value);
            value = value & 0x4000;
        },
        ADDRESS_SOUND2CNT_LO => {
            audio.write_sound2cnt_lo(value);
            value = value & 0xFFC0;
        },
        ADDRESS_SOUND2CNT_HI => {
            audio.write_sound2cnt_hi(value);
            value = value & 0x4000;
        },
        ADDRESS_SOUND3CNT_LO => {
            audio.write_sound3cnt_lo(value);
            value = value & 0x00E0;
        },
        ADDRESS_SOUND3CNT_HI => {
            audio.write_sound3cnt_hi(value);
            value = value & 0xE000;
        },
        ADDRESS_SOUND3CNT_X => {
            audio.write_sound3cnt_x(value);
            value = value & 0x4000;
        },
        ADDRESS_SOUND4CNT_LO => {
            audio.write_sound4cnt_lo(value);
            value = value & 0xFF00;
        },
        ADDRESS_SOUND4CNT_HI => {
            audio.write_sound4cnt_hi(value);
            value = value & 0x40FF;
        },
        ADDRESS_SOUNDCNT_LO => {
            audio.write_soundcnt_lo(value);
            value = value & 0xFF77;
        },
        ADDRESS_SOUNDCNT_HI => {
            audio.write_soundcnt_hi(value);
            value = value & 0x770F;
        },
        ADDRESS_SOUNDCNT_X => {
            audio.write_soundcnt_x(value);
            value = value & 0x0080;
            value = value | (registers[REG_SOUNDCNT_X] & 0xF);
        },
        ADDRESS_SOUNDBIAS => {
            value = value & 0xC3FE;
            audio.write_soundbias(value);
        },
        0x090, 0x094, 0x098, 0x09C => write_paired_low(address, value),
        0x092, 0x096, 0x09A, 0x09E => write_paired_high(address, value),
        ADDRESS_FIFO_A_LO, ADDRESS_FIFO_B_LO => {
            write_paired_low(address, value);
            return;
        },
        ADDRESS_FIFO_A_HI, ADDRESS_FIFO_B_HI => {
            write_paired_high(address, value);
            return;
        },
        0x0B0, 0x0B4, 0x0BC, 0x0C0, 0x0C8, 0x0CC, 0x0D4, 0x0D8 => write_paired_low(address, value),
        0x0B2, 0x0B6, 0x0BE, 0x0C2, 0x0CA, 0x0CE, 0x0D6, 0x0DA => write_paired_high(address, value),
        0x0B8, 0x0C4, 0x0D0, 0x0DC => {},
        0x0BA => value = dma.write_cnt_hi(0, value),
        0x0C6 => value = dma.write_cnt_hi(1, value),
        0x0D2 => value = dma.write_cnt_hi(2, value),
        0x0DE => value = dma.write_cnt_hi(3, value),
        0x100, 0x104, 0x108, 0x10C => {
            timer.write_cnt_lo((address - ADDRESS_TM0CNT_LO) >> 2, value);
            return;
        },
        0x102, 0x106, 0x10A, 0x10E => {
            value = value & 0x00C7;
            timer.write_cnt_hi((address - ADDRESS_TM0CNT_LO) >> 2, value);
        },
        ADDRESS_SIOCNT => {
            value = value & 0x7FFF;
            sio.write_siocnt(value);
        },
        ADDRESS_RCNT => {
            value = value & 0xC1FF;
            sio.write_rcnt(value);
        },
        ADDRESS_JOY_TRANS_LO, ADDRESS_JOY_TRANS_HI => {
            registers[REG_JOYSTAT] = registers[REG_JOYSTAT] | JOYSTAT_TRANS;
            value = sio.write_register(address, value);
        },
        ADDRESS_SIODATA32_LO, ADDRESS_SIODATA32_HI, ADDRESS_SIOMLT_SEND, ADDRESS_JOYCNT, ADDRESS_JOYSTAT, ADDRESS_JOY_RECV_LO, ADDRESS_JOY_RECV_HI => {
            value = sio.write_register(address, value);
        },
        ADDRESS_KEYCNT => {
            value = value & 0xC3FF;
            if (gba.keys_last < 0x400) {
                gba.keys_last = gba.keys_last & (registers[REG_KEYCNT] | ~value);
            }
            registers[REG_KEYCNT] = value;
            gba.test_keypad_irq();
            return;
        },
        ADDRESS_WAITCNT => {
            value = value & 0x5FFF;
            memory.adjust_waitstates(value);
        },
        ADDRESS_IE => {
            registers[REG_IE] = value;
            gba.test_irq(1);
            return;
        },
        ADDRESS_IF => {
            registers[REG_IF] = registers[REG_IF] & ~value;
            gba.test_irq(1);
            return;
        },
        ADDRESS_IME => {
            registers[REG_IME] = value & 1;
            gba.test_irq(1);
            return;
        },
        ADDRESS_MAX => {},
        ADDRESS_POSTFLG => {
            if (memory.active_region != memory.REGION_BIOS) {
                return;
            }
            if (registers[REG_POSTFLG] != 0) {
                if (value & 0x8000 != 0) {
                    gba.stop();
                } else {
                    gba.halt();
                }
            }
            value = value & ~@as(u32, 0x8000);
        },
        ADDRESS_EXWAITCNT_HI => {
            target = ADDRESS_INTERNAL_EXWAITCNT_HI;
            value = value & 0xFF00;
            memory.adjust_ewram_waitstates(value);
        },
        else => {
            if (address >= ADDRESS_MAX) {
                return;
            }
        },
    }

    store(target, value);
}

pub fn write8(address: u32, value: u8) void {
    if (address > SIZE_IO) {
        return;
    }

    const byte: u32 = value;

    if (audio.write_psg_byte(address, byte)) {
        update_psg_register(address, byte);
        return;
    }

    const shift: u5 = @intCast(8 * (address & 1));
    var value16 = byte << shift;
    value16 = value16 | (registers[(address & (SIZE_IO - 1)) >> 1] & ~(@as(u32, 0xFF) << shift));

    write(address & 0xFFFFFFFE, value16);
}

fn update_psg_register(address: u32, value: u32) void {
    switch (address) {
        ADDRESS_SOUND1CNT_HI => registers[ADDRESS_SOUND1CNT_HI >> 1] = (registers[ADDRESS_SOUND1CNT_HI >> 1] & 0xFF00) | (value & 0xC0),
        ADDRESS_SOUND1CNT_HI + 1 => registers[ADDRESS_SOUND1CNT_HI >> 1] = (registers[ADDRESS_SOUND1CNT_HI >> 1] & 0x00C0) | (value << 8),
        ADDRESS_SOUND1CNT_X + 1 => registers[ADDRESS_SOUND1CNT_X >> 1] = (value & 0x40) << 8,
        ADDRESS_SOUND2CNT_LO => registers[ADDRESS_SOUND2CNT_LO >> 1] = (registers[ADDRESS_SOUND2CNT_LO >> 1] & 0xFF00) | (value & 0xC0),
        ADDRESS_SOUND2CNT_LO + 1 => registers[ADDRESS_SOUND2CNT_LO >> 1] = (registers[ADDRESS_SOUND2CNT_LO >> 1] & 0x00C0) | (value << 8),
        ADDRESS_SOUND2CNT_HI + 1 => registers[ADDRESS_SOUND2CNT_HI >> 1] = (value & 0x40) << 8,
        ADDRESS_SOUND3CNT_HI + 1 => registers[ADDRESS_SOUND3CNT_HI >> 1] = (value & 0xE0) << 8,
        ADDRESS_SOUND3CNT_X + 1 => registers[ADDRESS_SOUND3CNT_X >> 1] = (value & 0x40) << 8,
        ADDRESS_SOUND4CNT_LO + 1 => registers[ADDRESS_SOUND4CNT_LO >> 1] = value << 8,
        ADDRESS_SOUND4CNT_HI => registers[ADDRESS_SOUND4CNT_HI >> 1] = (registers[ADDRESS_SOUND4CNT_HI >> 1] & 0x4000) | value,
        ADDRESS_SOUND4CNT_HI + 1 => registers[ADDRESS_SOUND4CNT_HI >> 1] = (registers[ADDRESS_SOUND4CNT_HI >> 1] & 0x00FF) | ((value & 0x40) << 8),
        else => {},
    }
}

pub fn write32(address: u32, value: u32) void {
    var stored = value;

    switch (address) {
        0x090, 0x094, 0x098, 0x09C => audio.write_wave_ram((address - ADDRESS_WAVE_RAM0_LO) >> 2, value),
        ADDRESS_FIFO_A_LO, ADDRESS_FIFO_B_LO => stored = audio.write_fifo(address, value),
        0x0B0, 0x0BC, 0x0C8, 0x0D4 => stored = dma.write_source((address - ADDRESS_DMA0SAD_LO) / 12, value),
        0x0B4, 0x0C0, 0x0CC, 0x0D8 => stored = dma.write_destination((address - ADDRESS_DMA0SAD_LO) / 12, value),
        else => {
            write(address, value & 0xFFFF);
            write(address | 2, value >> 16);
            return;
        },
    }

    registers[address >> 1] = stored & 0xFFFF;
    registers[(address >> 1) + 1] = stored >> 16;
}

pub fn read(input: u32) u32 {
    var address = input;

    switch (address) {
        0x100, 0x104, 0x108, 0x10C => timer.update_register((address - ADDRESS_TM0CNT_LO) >> 2, 2),
        ADDRESS_KEYINPUT => registers[REG_KEYINPUT] = 0x3FF ^ gba.keys_active,
        ADDRESS_SIOCNT => return sio.siocnt,
        ADDRESS_RCNT => return sio.rcnt,
        0x010, 0x012, 0x014, 0x016, 0x018, 0x01A, 0x01C, 0x01E,
        0x020, 0x022, 0x024, 0x026, 0x028, 0x02A, 0x02C, 0x02E,
        0x030, 0x032, 0x034, 0x036, 0x038, 0x03A, 0x03C, 0x03E,
        0x040, 0x042, 0x044, 0x046, ADDRESS_MOSAIC, ADDRESS_BLDY,
        ADDRESS_FIFO_A_LO, ADDRESS_FIFO_A_HI, ADDRESS_FIFO_B_LO, ADDRESS_FIFO_B_HI,
        0x0B0, 0x0B2, 0x0B4, 0x0B6, 0x0BC, 0x0BE, 0x0C0, 0x0C2,
        0x0C8, 0x0CA, 0x0CC, 0x0CE, 0x0D4, 0x0D6, 0x0D8, 0x0DA,
        => return memory.load_bad(&gba.cpu),
        0x0B8, 0x0C4, 0x0D0, 0x0DC, ADDRESS_MAX => return 0,
        ADDRESS_JOY_RECV_LO, ADDRESS_JOY_RECV_HI => registers[REG_JOYSTAT] = registers[REG_JOYSTAT] & ~JOYSTAT_RECV,
        0x090, 0x094, 0x098, 0x09C => return audio.read_wave_ram((address - ADDRESS_WAVE_RAM0_LO) >> 2) & 0xFFFF,
        0x092, 0x096, 0x09A, 0x09E => return audio.read_wave_ram((address - ADDRESS_WAVE_RAM0_LO) >> 2) >> 16,
        ADDRESS_SOUND1CNT_LO, ADDRESS_SOUND1CNT_HI, ADDRESS_SOUND1CNT_X, ADDRESS_SOUND2CNT_LO, ADDRESS_SOUND2CNT_HI,
        ADDRESS_SOUND3CNT_LO, ADDRESS_SOUND3CNT_HI, ADDRESS_SOUND3CNT_X, ADDRESS_SOUND4CNT_LO, ADDRESS_SOUND4CNT_HI,
        ADDRESS_SOUNDCNT_LO,
        => {
            if (registers[REG_SOUNDCNT_X] & 0x80 == 0) {
                return 0;
            }
        },
        ADDRESS_DISPCNT, 0x002, ADDRESS_DISPSTAT, ADDRESS_VCOUNT,
        ADDRESS_BG0CNT, ADDRESS_BG1CNT, ADDRESS_BG2CNT, ADDRESS_BG3CNT,
        ADDRESS_WININ, ADDRESS_WINOUT, ADDRESS_BLDCNT, ADDRESS_BLDALPHA,
        ADDRESS_SOUNDCNT_HI, ADDRESS_SOUNDCNT_X, ADDRESS_SOUNDBIAS,
        0x0BA, 0x0C6, 0x0D2, 0x0DE, 0x102, 0x106, 0x10A, 0x10E,
        ADDRESS_KEYCNT, 0x120, 0x122, 0x124, 0x126, ADDRESS_SIOMLT_SEND,
        ADDRESS_JOYCNT, ADDRESS_JOY_TRANS_LO, ADDRESS_JOY_TRANS_HI, ADDRESS_JOYSTAT,
        ADDRESS_IE, ADDRESS_IF, ADDRESS_WAITCNT, ADDRESS_IME, ADDRESS_POSTFLG,
        => {},
        0x066, 0x06A, 0x06E, 0x076, 0x07A, 0x07E, 0x086, 0x08A, 0x136, 0x142, 0x15A, 0x206, 0x302 => return 0,
        ADDRESS_EXWAITCNT_LO, ADDRESS_EXWAITCNT_HI => address = address + ADDRESS_INTERNAL_EXWAITCNT_LO - ADDRESS_EXWAITCNT_LO,
        else => return memory.load_bad(&gba.cpu),
    }

    return registers[address >> 1];
}

const State = @import("state");

pub fn serialize(stream: *State.Stream) void {
    stream.fields(.{
        &registers,
    });
}
