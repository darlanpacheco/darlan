pub const CMD_STATUS: u8 = 0x00;
pub const CMD_CONTROLLER_READ: u8 = 0x01;
pub const CMD_PAK_READ: u8 = 0x02;
pub const CMD_PAK_WRITE: u8 = 0x03;
pub const CMD_EEPROM_READ: u8 = 0x04;
pub const CMD_EEPROM_WRITE: u8 = 0x05;
pub const CMD_RESET: u8 = 0xFF;

pub const TYPE_NONE: u16 = 0x0000;
pub const TYPE_JOY_ABS_COUNTERS: u16 = 0x0001;
pub const TYPE_JOY_PORT: u16 = 0x0004;
pub const TYPE_EEPROM_4K: u16 = 0x8000;
pub const TYPE_EEPROM_16K: u16 = 0xC000;

pub const NO_RESPONSE: u8 = 0x80;
pub const BAD_FORMAT: u8 = 0x40;

pub fn rx_offset(buf: []const u8) usize {
    return 2 + @as(usize, buf[0]);
}

pub fn format_ok(buf: []u8, expected_tx: u8, expected_rx: u8) bool {
    if (buf[0] != expected_tx or buf[1] != expected_rx) {
        buf[1] = buf[1] | BAD_FORMAT;
        return false;
    }

    return true;
}
