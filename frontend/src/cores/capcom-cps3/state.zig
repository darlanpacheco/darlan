pub var ram_c000: [0x100]u32 = @splat(0);
pub var ram_c000_decrypted: [0x100]u32 = @splat(0);
pub var ram_main: [0x20000]u32 = @splat(0);
pub var ram_pal: [0x20000]u16 = @splat(0);
pub var cur_pal: [0x20002]u32 = @splat(0);
pub var ram_spr: [0x20000]u32 = @splat(0);
pub var spr_list: [0x20000]u32 = @splat(0);
pub var ram_cram: [0x200000]u32 = @splat(0);
pub var ram_ss: [0x4000]u32 = @splat(0);
pub var vreg: [0x40]u32 = @splat(0);
pub var vreg_buf: [0x40]u32 = @splat(0);
pub var eeprom: [0x100]u16 = @splat(0);

pub var ss_bank_base: u32 = 0;
pub var ss_pal_base: u32 = 0;

pub fn get8(words: []const u32, position: usize) u32 {
    return (words[position >> 2] >> @intCast((3 - (position & 3)) * 8)) & 0xFF;
}

pub fn get16(words: []const u32, position: usize) u32 {
    return (words[position >> 2] >> @intCast(16 - (position & 2) * 8)) & 0xFFFF;
}

pub fn set8(words: []u32, position: usize, value: u32) void {
    const shift: u5 = @intCast((3 - (position & 3)) * 8);
    words[position >> 2] = (words[position >> 2] & ~(@as(u32, 0xFF) << shift)) | ((value & 0xFF) << shift);
}

pub fn set16(words: []u32, position: usize, value: u32) void {
    const shift: u5 = @intCast(16 - (position & 2) * 8);
    words[position >> 2] = (words[position >> 2] & ~(@as(u32, 0xFFFF) << shift)) | ((value & 0xFFFF) << shift);
}

pub fn le_byte(words: []const u32, index: usize) u32 {
    return (words[index >> 2] >> @intCast((index & 3) * 8)) & 0xFF;
}

pub fn set_le_byte(words: []u32, index: usize, value: u32) void {
    const shift: u5 = @intCast((index & 3) * 8);
    words[index >> 2] = (words[index >> 2] & ~(@as(u32, 0xFF) << shift)) | ((value & 0xFF) << shift);
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{
        &ram_c000,
        &ram_c000_decrypted,
        &ram_main,
        &ram_pal,
        &cur_pal,
        &ram_spr,
        &spr_list,
        &ram_cram,
        &ram_ss,
        &vreg,
        &vreg_buf,
        &eeprom,
        &ss_bank_base,
        &ss_pal_base,
    });
}
