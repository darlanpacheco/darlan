const crypto = @import("crypto.zig");
const keys_module = @import("keys.zig");
const pfs = @import("pfs.zig");

pub const HEADER_SIZE: usize = 0xC00;
pub const MEDIA_UNIT: u64 = 0x200;

pub const CONTENT_PROGRAM: u8 = 0;
pub const CONTENT_META: u8 = 1;
pub const CONTENT_CONTROL: u8 = 2;
pub const CONTENT_MANUAL: u8 = 3;
pub const CONTENT_DATA: u8 = 4;
pub const CONTENT_PUBLIC: u8 = 5;

pub const FS_ROMFS: u8 = 0;
pub const FS_PFS0: u8 = 1;

pub const ENC_AUTO: u8 = 0;
pub const ENC_NONE: u8 = 1;
pub const ENC_XTS: u8 = 2;
pub const ENC_CTR: u8 = 3;
pub const ENC_CTR_EX: u8 = 4;

pub const Section = struct {
    present: bool = false,
    start: u64 = 0,
    end: u64 = 0,
    fs_type: u8 = 0,
    hash_type: u8 = 0,
    encryption: u8 = 0,
    counter_high: [8]u8 = @splat(0),
    header: [0x200]u8 = @splat(0),
};

pub const Nca = struct {
    data: []const u8,
    header: [HEADER_SIZE]u8 = @splat(0),
    content_type: u8 = 0,
    content_size: u64 = 0,
    program_id: u64 = 0,
    content_index: u32 = 0,
    rights_id: [16]u8 = @splat(0),
    revision: u8 = 0,
    key_index: u8 = 0,
    section_key: [16]u8 = @splat(0),
    has_key: bool = false,
    sections: [4]Section = @splat(.{}),

    pub fn has_rights_id(self: *const Nca) bool {
        for (self.rights_id) |b| {
            if (b != 0) {
                return true;
            }
        }
        return false;
    }

    pub fn read(self: *const Nca, index: usize, offset: u64, out: []u8) bool {
        const section = &self.sections[index];
        if (!section.present or offset + out.len > section.end - section.start) {
            return false;
        }
        const absolute = section.start + offset;
        @memcpy(out, self.data[@intCast(absolute)..][0..out.len]);
        switch (section.encryption) {
            ENC_CTR => {
                if (!self.has_key) {
                    return false;
                }
                crypto.ctr_crypt(self.section_key, section.counter_high, absolute, out);
            },
            ENC_NONE => {},
            else => return false,
        }
        return true;
    }
};

fn generation_revision(old: u8, new: u8) u8 {
    const generation = if (old > new) old else new;
    if (generation > 0) {
        return generation - 1;
    }
    return 0;
}

pub fn open(data: []const u8, keys: *const keys_module.Keys, title_key: ?[16]u8) ?Nca {
    if (data.len < HEADER_SIZE) {
        return null;
    }
    var nca: Nca = .{ .data = data };
    @memcpy(&nca.header, data[0..HEADER_SIZE]);
    const header_key = if (keys.get("header_key")) |value| value else return null;
    if (header_key.len != 32) {
        return null;
    }
    crypto.xts_decrypt(header_key[0..32].*, &nca.header, 0, 0x200);
    const h = &nca.header;
    if (!pfs.equal(h[0x200..0x203], "NCA") or h[0x203] < '2' or h[0x203] > '3') {
        return null;
    }
    nca.content_type = h[0x205];
    nca.content_size = pfs.read_u64(h, 0x208);
    nca.program_id = pfs.read_u64(h, 0x210);
    nca.content_index = pfs.read_u32(h, 0x218);
    @memcpy(&nca.rights_id, h[0x230..0x240]);
    nca.key_index = h[0x207];
    nca.revision = generation_revision(h[0x206], h[0x220]);
    for (0..4) |i| {
        const entry = 0x240 + i * 0x10;
        const start = @as(u64, pfs.read_u32(h, entry)) * MEDIA_UNIT;
        const end = @as(u64, pfs.read_u32(h, entry + 4)) * MEDIA_UNIT;
        if (end <= start) {
            continue;
        }
        const header_offset = 0x400 + i * 0x200;
        var section: Section = .{ .present = true, .start = start, .end = end };
        @memcpy(&section.header, h[header_offset .. header_offset + 0x200]);
        section.fs_type = section.header[2];
        section.hash_type = section.header[3];
        section.encryption = section.header[4];
        for (0..8) |b| {
            section.counter_high[b] = section.header[0x147 - b];
        }
        nca.sections[i] = section;
    }
    if (nca.has_rights_id()) {
        if (title_key) |tk| {
            const kek = if (keys.get16("titlekek", nca.revision)) |value| value else return nca;
            var plain = tk;
            crypto.ecb_decrypt_block(kek, &plain);
            nca.section_key = plain;
            nca.has_key = true;
        }
    } else {
        const names = [3][]const u8{ "key_area_key_application", "key_area_key_ocean", "key_area_key_system" };
        const index: usize = if (nca.key_index < 3) nca.key_index else 0;
        const kek = if (keys.get16(names[index], nca.revision)) |value| value else return nca;
        var area: [16]u8 = undefined;
        @memcpy(&area, h[0x300 + 2 * 16 .. 0x300 + 3 * 16]);
        crypto.ecb_decrypt_block(kek, &area);
        nca.section_key = area;
        nca.has_key = true;
    }
    return nca;
}

pub const Ticket = struct {
    rights_id: [16]u8,
    title_key: [16]u8,
    key_type: u8,
};

pub fn parse_ticket(data: []const u8) ?Ticket {
    if (data.len < 8) {
        return null;
    }
    const signature_type = pfs.read_u32(data, 0);
    var signature_size: usize = 0;
    switch (signature_type) {
        0x10000, 0x10003 => signature_size = 0x200,
        0x10001, 0x10004 => signature_size = 0x100,
        0x10002, 0x10005 => signature_size = 0x3C,
        else => return null,
    }
    const body = (4 + signature_size + 0x3F) & ~@as(usize, 0x3F);
    if (data.len < body + 0x170) {
        return null;
    }
    var ticket: Ticket = .{ .rights_id = undefined, .title_key = undefined, .key_type = data[body + 0x141] };
    @memcpy(&ticket.rights_id, data[body + 0x160 .. body + 0x170]);
    @memcpy(&ticket.title_key, data[body + 0x40 .. body + 0x50]);
    return ticket;
}

pub fn pfs_region(section: *const Section) ?[2]u64 {
    if (section.fs_type != FS_PFS0 or section.hash_type != 2) {
        return null;
    }
    const layers = pfs.read_u32(&section.header, 0x2C);
    if (layers < 2 or layers > 3) {
        return null;
    }
    const base = 0x30 + (layers - 1) * 16;
    return .{ pfs.read_u64(&section.header, base), pfs.read_u64(&section.header, base + 8) };
}

pub fn verify_pfs(nca: *const Nca, index: usize, scratch: []u8) bool {
    const section = &nca.sections[index];
    const region = if (pfs_region(section)) |value| value else return false;
    const table_offset = pfs.read_u64(&section.header, 0x30);
    const table_size = pfs.read_u64(&section.header, 0x38);
    const block_size: u64 = pfs.read_u32(&section.header, 0x28);
    if (table_size > scratch.len or block_size == 0) {
        return false;
    }
    const table = scratch[0..@intCast(table_size)];
    if (!nca.read(index, table_offset, table)) {
        return false;
    }
    var digest: [32]u8 = undefined;
    crypto.sha256(table, &digest);
    if (!pfs.equal(&digest, section.header[8..40])) {
        return false;
    }
    return region[1] > 0;
}
