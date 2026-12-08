const std = @import("std");

const aes = std.crypto.core.aes;

pub fn sha256(data: []const u8, out: *[32]u8) void {
    std.crypto.hash.sha2.Sha256.hash(data, out, .{});
}

pub fn ecb_decrypt_block(key: [16]u8, block: *[16]u8) void {
    const context = aes.Aes128.initDec(key);
    var plain: [16]u8 = undefined;
    context.decrypt(&plain, block);
    block.* = plain;
}

pub fn ecb_decrypt(key: [16]u8, data: []u8) void {
    const context = aes.Aes128.initDec(key);
    var offset: usize = 0;
    for (0..data.len / 16) |_| {
        const source: *const [16]u8 = @ptrCast(data[offset .. offset + 16].ptr);
        var plain: [16]u8 = undefined;
        context.decrypt(&plain, source);
        @memcpy(data[offset .. offset + 16], &plain);
        offset = offset + 16;
    }
}

fn tweak_next(t: *[16]u8) void {
    var carry: u8 = 0;
    for (0..16) |i| {
        const next: u8 = t[i] >> 7;
        t[i] = (t[i] << 1) | carry;
        carry = next;
    }
    if (carry != 0) {
        t[0] = t[0] ^ 0x87;
    }
}

pub fn xts_decrypt(key: [32]u8, data: []u8, first_sector: u64, sector_size: usize) void {
    const data_context = aes.Aes128.initDec(key[0..16].*);
    const tweak_context = aes.Aes128.initEnc(key[16..32].*);
    const sectors = data.len / sector_size;
    for (0..sectors) |s| {
        var sector_bytes: [16]u8 = @splat(0);
        const number: u64 = first_sector + s;
        for (0..8) |i| {
            sector_bytes[15 - i] = @truncate(number >> @as(u6, @intCast(i * 8)));
        }
        var tweak: [16]u8 = undefined;
        tweak_context.encrypt(&tweak, &sector_bytes);
        const base = s * sector_size;
        for (0..sector_size / 16) |b| {
            const at = base + b * 16;
            var block: [16]u8 = undefined;
            for (0..16) |i| {
                block[i] = data[at + i] ^ tweak[i];
            }
            var plain: [16]u8 = undefined;
            data_context.decrypt(&plain, &block);
            for (0..16) |i| {
                data[at + i] = plain[i] ^ tweak[i];
            }
            tweak_next(&tweak);
        }
    }
}

pub fn ctr_crypt(key: [16]u8, counter_high: [8]u8, offset: u64, data: []u8) void {
    const context = aes.Aes128.initEnc(key);
    var position: u64 = 0;
    for (0..data.len + 16) |_| {
        if (position >= data.len) {
            break;
        }
        const absolute = offset + position;
        const block_index = absolute >> 4;
        const skip: usize = @intCast(absolute & 15);
        var counter: [16]u8 = undefined;
        @memcpy(counter[0..8], &counter_high);
        for (0..8) |i| {
            counter[15 - i] = @truncate(block_index >> @as(u6, @intCast(i * 8)));
        }
        var stream: [16]u8 = undefined;
        context.encrypt(&stream, &counter);
        const room: usize = 16 - skip;
        const remaining: usize = data.len - @as(usize, @intCast(position));
        const count: usize = if (remaining < room) remaining else room;
        const base: usize = @intCast(position);
        for (0..count) |i| {
            data[base + i] = data[base + i] ^ stream[skip + i];
        }
        position = position + count;
    }
}
