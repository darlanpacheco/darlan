const std = @import("std");
const memory = @import("memory.zig");
const savedata = @import("savedata.zig");
const gpio = @import("gpio.zig");

const Override = struct {
    id: [4]u8,
    kind: savedata.Kind,
    rtc: bool,
};

const overrides = [_]Override{
    .{ .id = "AWRE".*, .kind = .flash512, .rtc = false },
    .{ .id = "AWRP".*, .kind = .flash512, .rtc = false },
    .{ .id = "AW2E".*, .kind = .flash512, .rtc = false },
    .{ .id = "AW2P".*, .kind = .flash512, .rtc = false },
    .{ .id = "U3IJ".*, .kind = .eeprom, .rtc = true },
    .{ .id = "U3IE".*, .kind = .eeprom, .rtc = true },
    .{ .id = "U3IP".*, .kind = .eeprom, .rtc = true },
    .{ .id = "U32J".*, .kind = .eeprom, .rtc = true },
    .{ .id = "U32E".*, .kind = .eeprom, .rtc = true },
    .{ .id = "U32P".*, .kind = .eeprom, .rtc = true },
    .{ .id = "AC8J".*, .kind = .eeprom, .rtc = false },
    .{ .id = "AC8E".*, .kind = .eeprom, .rtc = false },
    .{ .id = "AC8P".*, .kind = .eeprom, .rtc = false },
    .{ .id = "BDKJ".*, .kind = .eeprom, .rtc = false },
    .{ .id = "ALGP".*, .kind = .eeprom, .rtc = false },
    .{ .id = "ALFJ".*, .kind = .eeprom, .rtc = false },
    .{ .id = "ALFE".*, .kind = .eeprom, .rtc = false },
    .{ .id = "ALFP".*, .kind = .eeprom, .rtc = false },
    .{ .id = "BDBE".*, .kind = .eeprom, .rtc = false },
    .{ .id = "BDBP".*, .kind = .eeprom, .rtc = false },
    .{ .id = "V49J".*, .kind = .sram, .rtc = false },
    .{ .id = "V49E".*, .kind = .sram, .rtc = false },
    .{ .id = "V49P".*, .kind = .sram, .rtc = false },
    .{ .id = "PEAJ".*, .kind = .flash1m, .rtc = false },
    .{ .id = "PSAJ".*, .kind = .flash1m, .rtc = false },
    .{ .id = "PSAE".*, .kind = .flash1m, .rtc = false },
    .{ .id = "AFXE".*, .kind = .flash512, .rtc = false },
    .{ .id = "BFTJ".*, .kind = .flash1m, .rtc = false },
    .{ .id = "2GBP".*, .kind = .sram, .rtc = false },
    .{ .id = "AI2E".*, .kind = .none, .rtc = false },
    .{ .id = "AI2P".*, .kind = .none, .rtc = false },
    .{ .id = "BGWJ".*, .kind = .flash1m, .rtc = false },
    .{ .id = "AGFE".*, .kind = .flash512, .rtc = false },
    .{ .id = "KHPJ".*, .kind = .eeprom, .rtc = false },
    .{ .id = "BLJJ".*, .kind = .flash512, .rtc = true },
    .{ .id = "BLJK".*, .kind = .flash512, .rtc = true },
    .{ .id = "BLVJ".*, .kind = .flash512, .rtc = true },
    .{ .id = "AREE".*, .kind = .sram, .rtc = false },
    .{ .id = "AZCE".*, .kind = .sram, .rtc = false },
    .{ .id = "BSME".*, .kind = .eeprom, .rtc = false },
    .{ .id = "AXVJ".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXVE".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXVP".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXVI".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXVS".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXVD".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXVF".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXPJ".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXPE".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXPP".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXPI".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXPS".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXPD".*, .kind = .flash1m, .rtc = true },
    .{ .id = "AXPF".*, .kind = .flash1m, .rtc = true },
    .{ .id = "BPEJ".*, .kind = .flash1m, .rtc = true },
    .{ .id = "BPEE".*, .kind = .flash1m, .rtc = true },
    .{ .id = "BPEP".*, .kind = .flash1m, .rtc = true },
    .{ .id = "BPEI".*, .kind = .flash1m, .rtc = true },
    .{ .id = "BPES".*, .kind = .flash1m, .rtc = true },
    .{ .id = "BPED".*, .kind = .flash1m, .rtc = true },
    .{ .id = "BPEF".*, .kind = .flash1m, .rtc = true },
    .{ .id = "B24E".*, .kind = .flash1m, .rtc = false },
    .{ .id = "B24P".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPRJ".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPRE".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPRP".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPRI".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPRS".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPRD".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPRF".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPGJ".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPGE".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPGP".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPGI".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPGS".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPGD".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BPGF".*, .kind = .flash1m, .rtc = false },
    .{ .id = "BR4J".*, .kind = .flash512, .rtc = true },
    .{ .id = "AR8E".*, .kind = .eeprom, .rtc = false },
    .{ .id = "AROP".*, .kind = .eeprom, .rtc = false },
    .{ .id = "BKAJ".*, .kind = .flash1m, .rtc = true },
    .{ .id = "U33J".*, .kind = .eeprom, .rtc = true },
    .{ .id = "ASLE".*, .kind = .none, .rtc = false },
    .{ .id = "ASLF".*, .kind = .none, .rtc = false },
    .{ .id = "AA2J".*, .kind = .eeprom, .rtc = false },
    .{ .id = "AA2E".*, .kind = .eeprom, .rtc = false },
    .{ .id = "A3AJ".*, .kind = .eeprom, .rtc = false },
    .{ .id = "A3AE".*, .kind = .eeprom, .rtc = false },
    .{ .id = "A3AP".*, .kind = .eeprom, .rtc = false },
    .{ .id = "AX4J".*, .kind = .flash1m, .rtc = false },
    .{ .id = "AX4E".*, .kind = .flash1m, .rtc = false },
    .{ .id = "AX4P".*, .kind = .flash1m, .rtc = false },
    .{ .id = "ALUE".*, .kind = .eeprom, .rtc = false },
    .{ .id = "ALUP".*, .kind = .eeprom, .rtc = false },
    .{ .id = "A2YE".*, .kind = .none, .rtc = false },
    .{ .id = "BUHJ".*, .kind = .eeprom, .rtc = false },
    .{ .id = "RZWJ".*, .kind = .sram, .rtc = false },
    .{ .id = "RZWE".*, .kind = .sram, .rtc = false },
    .{ .id = "RZWP".*, .kind = .sram, .rtc = false },
    .{ .id = "KYGJ".*, .kind = .eeprom, .rtc = false },
    .{ .id = "KYGE".*, .kind = .eeprom, .rtc = false },
    .{ .id = "KYGP".*, .kind = .eeprom, .rtc = false },
    .{ .id = "TCHK".*, .kind = .eeprom, .rtc = false },
};

const known_pokemon = [_]u32{
    0x4881F3F8,
    0x8C4D3108,
    0x1F1C08FB,
    0x34C9DF89,
    0xA3FDCCB1,
    0xA0AEC80A,
    0x1A81EEDF,
    0x3B2056E9,
    0x5DC668F6,
    0x73A72167,
    0x84EE4776,
    0x9F08064E,
    0xBB640DF7,
    0xDD88761C,
    0x61641576,
    0xAEAC73E6,
    0xF0815EE7,
};

fn starts_with(offset: usize, text: []const u8) bool {
    if (memory.rom.len < offset + text.len) {
        return false;
    }

    return std.mem.eql(u8, memory.rom[offset .. offset + text.len], text);
}

fn apply(kind: savedata.Kind, rtc: bool) void {
    if (kind != .autodetect) {
        savedata.force_kind(kind);
    }

    gpio.clear();
    if (rtc) {
        gpio.start_rtc();
    }
}

pub fn apply_defaults(rom_size: usize) void {
    if (memory.rom.len < 0xB0) {
        return;
    }

    const is_pokemon = starts_with(0x108, "pokemon red version\x00") or starts_with(0x108, "pokemon emerald version\x00") or starts_with(0xAC, "AXVE");

    if (is_pokemon) {
        const checksum = std.hash.Crc32.hash(memory.rom[0..rom_size]);
        var known = false;
        for (known_pokemon) |value| {
            if (value == checksum) {
                known = true;
            }
        }

        if (!known) {
            apply(.flash1m, true);
            return;
        }
    }

    const id = memory.rom[0xAC..0xB0];

    for (overrides) |entry| {
        if (std.mem.eql(u8, &entry.id, id)) {
            apply(entry.kind, entry.rtc);
            return;
        }
    }

    if (id[0] == 'F') {
        apply(.eeprom, false);
    }
}
