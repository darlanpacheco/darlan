const kernel = @import("kernel.zig");
const services = @import("services.zig");
const util = @import("service_util.zig");

const Ctx = services.Ctx;

const KEY_CODE_MAPS = @embedFile("set_keymaps.bin");
const KEY_CODE_MAP_SIZE: usize = 0x1000;

pub const PRE_4_0_0_MAX_ENTRIES: u64 = 0xF;
pub const POST_4_0_0_MAX_ENTRIES: u64 = 0x40;
pub const RESULT_INVALID_LANGUAGE: u32 = 105 | (625 << 9);
pub const RESULT_UNKNOWN: u32 = 0xFFFFFFFF;
pub const RESULT_NULL_POINTER: u32 = 105 | (1261 << 9);

pub var language_index: usize = 1;
pub var region_index: u32 = 1;
pub var quest_flag: bool = false;
pub const DEVICE_NAME = "Eden";

pub const AVAILABLE_LANGUAGE_CODES = [20]u64{
    0x000000000000616A,
    0x00000053552D6E65,
    0x0000000000007266,
    0x0000000000006564,
    0x0000000000007469,
    0x0000000000007365,
    0x0000004E432D687A,
    0x0000000000006F6B,
    0x0000000000006C6E,
    0x0000000000007470,
    0x0000000000007572,
    0x00000057542D687A,
    0x00000042472D6E65,
    0x00000041432D7266,
    0x00003931342D7365,
    0x00736E61482D687A,
    0x00746E61482D687A,
    0x00000052422D7470,
    0x000000000000706C,
    0x0000000000006874,
};

const MAP_JAPANESE: usize = 0;
const MAP_ENGLISH_US_INTERNATIONAL: usize = 1;
const MAP_ENGLISH_UK: usize = 2;
const MAP_FRENCH: usize = 3;
const MAP_FRENCH_CA: usize = 4;
const MAP_SPANISH: usize = 5;
const MAP_SPANISH_LATIN: usize = 6;
const MAP_GERMAN: usize = 7;
const MAP_ITALIAN: usize = 8;
const MAP_PORTUGUESE: usize = 9;
const MAP_RUSSIAN: usize = 10;
const MAP_KOREAN: usize = 11;
const MAP_CHINESE_SIMPLIFIED: usize = 12;
const MAP_CHINESE_TRADITIONAL: usize = 13;

const LANGUAGE_TO_MAP = [20]usize{
    MAP_JAPANESE,
    MAP_ENGLISH_US_INTERNATIONAL,
    MAP_FRENCH,
    MAP_GERMAN,
    MAP_ITALIAN,
    MAP_SPANISH,
    MAP_CHINESE_SIMPLIFIED,
    MAP_KOREAN,
    MAP_ENGLISH_US_INTERNATIONAL,
    MAP_PORTUGUESE,
    MAP_RUSSIAN,
    MAP_CHINESE_TRADITIONAL,
    MAP_ENGLISH_UK,
    MAP_FRENCH_CA,
    MAP_SPANISH_LATIN,
    MAP_CHINESE_SIMPLIFIED,
    MAP_CHINESE_TRADITIONAL,
    MAP_PORTUGUESE,
    MAP_ENGLISH_US_INTERNATIONAL,
    MAP_ENGLISH_US_INTERNATIONAL,
};

fn available_language_codes(ctx: *Ctx, limit: u64) void {
    var count: u64 = 0;
    if (util.out_buffer(ctx)) |target| {
        count = @min(AVAILABLE_LANGUAGE_CODES.len, @min(limit, target.size / 8));
        for (0..count) |i| {
            kernel.memory.write(target.address + i * 8, 8, AVAILABLE_LANGUAGE_CODES[i]);
        }
    }
    ctx.response.push32(@intCast(count));
}

fn key_code_map(ctx: *Ctx) void {
    const target = if (util.out_buffer(ctx)) |found| found else {
        ctx.response.result = RESULT_NULL_POINTER;
        return;
    };
    const map = LANGUAGE_TO_MAP[language_index];
    const count: usize = @intCast(@min(target.size, KEY_CODE_MAP_SIZE));
    _ = kernel.memory.write_bytes(target.address, KEY_CODE_MAPS[map * KEY_CODE_MAP_SIZE ..][0..count]);
}

pub fn settings(ctx: *Ctx) void {
    switch (ctx.request.command) {
        0 => ctx.response.push64(AVAILABLE_LANGUAGE_CODES[language_index]),
        1 => available_language_codes(ctx, PRE_4_0_0_MAX_ENTRIES),
        2 => {
            const language: u32 = ctx.request.u32_at(ctx.request.param(0));
            if (language >= AVAILABLE_LANGUAGE_CODES.len) {
                ctx.response.result = RESULT_INVALID_LANGUAGE;
            } else {
                ctx.response.push64(AVAILABLE_LANGUAGE_CODES[language]);
            }
        },
        3 => ctx.response.push32(@intCast(PRE_4_0_0_MAX_ENTRIES)),
        4 => ctx.response.push32(region_index),
        5 => available_language_codes(ctx, POST_4_0_0_MAX_ENTRIES),
        6 => ctx.response.push32(@intCast(POST_4_0_0_MAX_ENTRIES)),
        7, 9, 12 => key_code_map(ctx),
        8 => util.push_bool(ctx, quest_flag),
        11 => {
            if (util.out_buffer(ctx)) |target| {
                var name: [0x80]u8 = @splat(0);
                for (0..DEVICE_NAME.len) |i| {
                    name[i] = DEVICE_NAME[i];
                }
                const count: usize = @intCast(@min(target.size, name.len));
                _ = kernel.memory.write_bytes(target.address, name[0..count]);
            }
        },
        else => services.unhandled(ctx),
    }
}

pub fn empty_service(ctx: *Ctx) void {
    services.unhandled(ctx);
}
