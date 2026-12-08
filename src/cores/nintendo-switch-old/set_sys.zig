const kernel = @import("kernel.zig");
const services = @import("services.zig");
const util = @import("service_util.zig");
const set = @import("set.zig");

const Ctx = services.Ctx;

const BLOB_SIZE: usize = 0x1000;
var blob: [BLOB_SIZE]u8 = @splat(0);
var initialized: bool = false;

const Field = struct { get: u32, set: u32, offset: usize, size: usize };

pub const OFF_LOCK_SCREEN: usize = 0x000;
pub const OFF_CLOCK_SOURCE_ID: usize = 0x010;
pub const OFF_USER_CLOCK_CONTEXT: usize = 0x020;
pub const OFF_ACCOUNT_SETTINGS: usize = 0x040;
pub const OFF_COLOR_SET: usize = 0x044;
pub const OFF_CONSOLE_UPLOAD: usize = 0x048;
pub const OFF_AUTO_DOWNLOAD: usize = 0x049;
pub const OFF_NOTIFICATION: usize = 0x050;
pub const OFF_VIBRATION: usize = 0x068;
pub const OFF_TV: usize = 0x070;
pub const OFF_AUDIO_MODES: usize = 0x090;
pub const OFF_SPEAKER_AUTO_MUTE: usize = 0x0A8;
pub const OFF_QUEST: usize = 0x0A9;
pub const OFF_LOCATION_NAME: usize = 0x0B0;
pub const OFF_NETWORK_CLOCK_CONTEXT: usize = 0x0E0;
pub const OFF_AUTO_CORRECTION: usize = 0x100;
pub const OFF_PRIMARY_ALBUM: usize = 0x104;
pub const OFF_USB30: usize = 0x108;
pub const OFF_NFC: usize = 0x109;
pub const OFF_SLEEP: usize = 0x110;
pub const OFF_WIRELESS: usize = 0x11C;
pub const OFF_INITIAL_LAUNCH: usize = 0x120;
pub const OFF_BLUETOOTH: usize = 0x140;
pub const OFF_MII_AUTHOR: usize = 0x150;
pub const OFF_AUTO_UPDATE: usize = 0x160;
pub const OFF_BATTERY_PERCENTAGE: usize = 0x161;
pub const OFF_EXTERNAL_OFFSET: usize = 0x168;
pub const OFF_PUSH_NOTIFICATION: usize = 0x170;
pub const OFF_ERROR_REPORT: usize = 0x174;
pub const OFF_APPLET_LAUNCH: usize = 0x178;
pub const OFF_KEYBOARD_LAYOUT: usize = 0x17C;
pub const OFF_LOCATION_UPDATED: usize = 0x180;
pub const OFF_CORRECTION_UPDATED: usize = 0x198;
pub const OFF_CHINESE_INPUT: usize = 0x1B0;
pub const OFF_TOUCH_MODE: usize = 0x1B4;
pub const OFF_FIELD_TESTING: usize = 0x1B8;
pub const OFF_PANEL_CRC: usize = 0x1BC;
pub const OFF_EULA_COUNT: usize = 0x1C0;
pub const OFF_ACCOUNT_NOTIFICATION_COUNT: usize = 0x1C4;
pub const OFF_EULA: usize = 0x200;
const EULA_MAX: usize = 32;
pub const OFF_ACCOUNT_NOTIFICATION: usize = 0x800;
const ACCOUNT_NOTIFICATION_MAX: usize = 8;

const FIELDS = [_]Field{
    .{ .get = 7, .set = 8, .offset = OFF_LOCK_SCREEN, .size = 1 },
    .{ .get = 13, .set = 14, .offset = OFF_CLOCK_SOURCE_ID, .size = 16 },
    .{ .get = 15, .set = 16, .offset = OFF_USER_CLOCK_CONTEXT, .size = 0x20 },
    .{ .get = 17, .set = 18, .offset = OFF_ACCOUNT_SETTINGS, .size = 4 },
    .{ .get = 23, .set = 24, .offset = OFF_COLOR_SET, .size = 4 },
    .{ .get = 25, .set = 0xFFFFFFFF, .offset = OFF_CONSOLE_UPLOAD, .size = 1 },
    .{ .get = 27, .set = 28, .offset = OFF_AUTO_DOWNLOAD, .size = 1 },
    .{ .get = 29, .set = 30, .offset = OFF_NOTIFICATION, .size = 0x18 },
    .{ .get = 35, .set = 36, .offset = OFF_VIBRATION, .size = 4 },
    .{ .get = 39, .set = 40, .offset = OFF_TV, .size = 0x20 },
    .{ .get = 45, .set = 46, .offset = OFF_SPEAKER_AUTO_MUTE, .size = 1 },
    .{ .get = 47, .set = 48, .offset = OFF_QUEST, .size = 1 },
    .{ .get = 53, .set = 54, .offset = OFF_LOCATION_NAME, .size = 0x24 },
    .{ .get = 58, .set = 59, .offset = OFF_NETWORK_CLOCK_CONTEXT, .size = 0x20 },
    .{ .get = 60, .set = 61, .offset = OFF_AUTO_CORRECTION, .size = 1 },
    .{ .get = 63, .set = 64, .offset = OFF_PRIMARY_ALBUM, .size = 4 },
    .{ .get = 65, .set = 66, .offset = OFF_USB30, .size = 1 },
    .{ .get = 69, .set = 70, .offset = OFF_NFC, .size = 1 },
    .{ .get = 71, .set = 72, .offset = OFF_SLEEP, .size = 0xC },
    .{ .get = 73, .set = 74, .offset = OFF_WIRELESS, .size = 1 },
    .{ .get = 75, .set = 76, .offset = OFF_INITIAL_LAUNCH, .size = 0x20 },
    .{ .get = 88, .set = 89, .offset = OFF_BLUETOOTH, .size = 1 },
    .{ .get = 95, .set = 96, .offset = OFF_AUTO_UPDATE, .size = 1 },
    .{ .get = 99, .set = 100, .offset = OFF_BATTERY_PERCENTAGE, .size = 1 },
    .{ .get = 106, .set = 105, .offset = OFF_EXTERNAL_OFFSET, .size = 8 },
    .{ .get = 120, .set = 121, .offset = OFF_PUSH_NOTIFICATION, .size = 4 },
    .{ .get = 124, .set = 125, .offset = OFF_ERROR_REPORT, .size = 4 },
    .{ .get = 126, .set = 127, .offset = OFF_APPLET_LAUNCH, .size = 4 },
    .{ .get = 136, .set = 137, .offset = OFF_KEYBOARD_LAYOUT, .size = 4 },
    .{ .get = 150, .set = 151, .offset = OFF_LOCATION_UPDATED, .size = 0x18 },
    .{ .get = 152, .set = 153, .offset = OFF_CORRECTION_UPDATED, .size = 0x18 },
    .{ .get = 170, .set = 0xFFFFFFFF, .offset = OFF_CHINESE_INPUT, .size = 4 },
    .{ .get = 187, .set = 188, .offset = OFF_TOUCH_MODE, .size = 4 },
    .{ .get = 201, .set = 0xFFFFFFFF, .offset = OFF_FIELD_TESTING, .size = 1 },
    .{ .get = 203, .set = 204, .offset = OFF_PANEL_CRC, .size = 4 },
};

fn put32(offset: usize, value: u32) void {
    for (0..4) |i| {
        blob[offset + i] = @truncate(value >> @as(u5, @intCast(i * 8)));
    }
}

pub fn slot(offset: usize, size: usize) []u8 {
    init();
    return blob[offset..][0..size];
}

fn get32(offset: usize) u32 {
    return @as(u32, blob[offset]) | (@as(u32, blob[offset + 1]) << 8) | (@as(u32, blob[offset + 2]) << 16) | (@as(u32, blob[offset + 3]) << 24);
}

fn init() void {
    if (initialized) {
        return;
    }
    initialized = true;
    put32(OFF_COLOR_SET, 0);
    put32(OFF_NOTIFICATION, 0x300);
    put32(OFF_NOTIFICATION + 4, 2);
    put32(OFF_NOTIFICATION + 8, 9);
    put32(OFF_NOTIFICATION + 12, 0);
    put32(OFF_NOTIFICATION + 16, 21);
    put32(OFF_NOTIFICATION + 20, 0);
    put32(OFF_TV, 0xC);
    put32(OFF_TV + 4, 0);
    put32(OFF_TV + 8, 4);
    put32(OFF_TV + 12, 0);
    put32(OFF_TV + 16, 0);
    put32(OFF_TV + 20, 0);
    put32(OFF_TV + 24, 0x3F800000);
    put32(OFF_TV + 28, 0x3F000000);
    put32(OFF_INITIAL_LAUNCH, 0x10001);
    put32(OFF_SLEEP, 3);
    put32(OFF_SLEEP + 4, 3);
    put32(OFF_SLEEP + 8, 0);
    blob[OFF_LOCATION_NAME] = 'U';
    blob[OFF_LOCATION_NAME + 1] = 'T';
    blob[OFF_LOCATION_NAME + 2] = 'C';
    blob[OFF_AUTO_CORRECTION] = 1;
    put32(OFF_PRIMARY_ALBUM, 1);
    blob[OFF_BATTERY_PERCENTAGE] = 1;
    put32(OFF_VIBRATION, 0x3F800000);
    put32(OFF_TOUCH_MODE, 1);
    blob[OFF_NFC] = 1;
    blob[OFF_BLUETOOTH] = 1;
    blob[OFF_WIRELESS] = 1;
    put32(OFF_KEYBOARD_LAYOUT, 1);
    for (0..8) |i| {
        blob[OFF_MII_AUTHOR + i] = @truncate(@as(u64, 0x4544454E4D494955) >> @as(u6, @intCast(i * 8)));
        blob[OFF_MII_AUTHOR + 8 + i] = @truncate(@as(u64, 0x0000000000000001) >> @as(u6, @intCast(i * 8)));
    }
}

const FIRMWARE_HASH = "c2663accb7490a6ccfe9bc4dfd120ca215490525";
const FIRMWARE_DISPLAY_VERSION = "23.0.0";
const FIRMWARE_DISPLAY_TITLE = "NintendoSDK Firmware for NX 23.0.0-4.0";

fn copy_text(dest: []u8, text: []const u8) void {
    for (0..text.len) |i| {
        dest[i] = text[i];
    }
}

fn firmware_version(ctx: *Ctx, version2: bool) void {
    const target = if (util.out_buffer(ctx)) |found| found else {
        ctx.response.result = set.RESULT_NULL_POINTER;
        return;
    };
    var data: [0x100]u8 = @splat(0);
    data[0] = 23;
    data[1] = 0;
    data[2] = 0;
    data[4] = 1;
    data[5] = if (version2) 0 else 0;
    copy_text(data[8..0x28], "NX");
    copy_text(data[0x28..0x68], FIRMWARE_HASH);
    copy_text(data[0x68..0x80], FIRMWARE_DISPLAY_VERSION);
    copy_text(data[0x80..0x100], FIRMWARE_DISPLAY_TITLE);
    const count: usize = @intCast(@min(target.size, data.len));
    _ = kernel.memory.write_bytes(target.address, data[0..count]);
}

fn read_text(address: u64, size: u64, out: *[0x41]u8) []const u8 {
    out.* = @splat(0);
    const length: usize = @intCast(@min(size, 0x40));
    _ = kernel.memory.read_bytes(address, out[0..length]);
    var end: usize = 0;
    for (0..length) |i| {
        if (out[i] == 0) {
            break;
        }
        end = i + 1;
    }
    return out[0..end];
}

fn equal(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) {
        return false;
    }
    for (0..a.len) |i| {
        if (a[i] != b[i]) {
            return false;
        }
    }
    return true;
}

const Item = struct { category: []const u8, name: []const u8, size: usize, value: u64 };

const ITEMS = [_]Item{
    .{ .category = "hbloader", .name = "applet_heap_size", .size = 8, .value = 0 },
    .{ .category = "hbloader", .name = "applet_heap_reservation_size", .size = 8, .value = 0x8600000 },
    .{ .category = "time", .name = "notify_time_to_fs_interval_seconds", .size = 4, .value = 600 },
    .{ .category = "time", .name = "standard_network_clock_sufficient_accuracy_minutes", .size = 4, .value = 43200 },
    .{ .category = "time", .name = "standard_steady_clock_rtc_update_interval_minutes", .size = 4, .value = 5 },
    .{ .category = "time", .name = "standard_steady_clock_test_offset_minutes", .size = 4, .value = 0 },
    .{ .category = "time", .name = "standard_user_clock_initial_year", .size = 4, .value = 2023 },
    .{ .category = "hid", .name = "has_rail_interface", .size = 1, .value = 1 },
    .{ .category = "hid", .name = "has_sio_mcu", .size = 1, .value = 1 },
    .{ .category = "hid_debug", .name = "enables_debugpad", .size = 1, .value = 1 },
    .{ .category = "hid_debug", .name = "manages_devices", .size = 1, .value = 1 },
    .{ .category = "hid_debug", .name = "manages_touch_ic_i2c", .size = 1, .value = 1 },
    .{ .category = "hid_debug", .name = "emulate_future_device", .size = 1, .value = 0 },
    .{ .category = "hid_debug", .name = "emulate_mcu_hardware_error", .size = 1, .value = 0 },
    .{ .category = "hid_debug", .name = "enables_rail", .size = 1, .value = 1 },
    .{ .category = "hid_debug", .name = "emulate_firmware_update_failure", .size = 1, .value = 0 },
    .{ .category = "hid_debug", .name = "failure_firmware_update", .size = 4, .value = 0 },
    .{ .category = "hid_debug", .name = "ble_disabled", .size = 1, .value = 0 },
    .{ .category = "hid_debug", .name = "dscale_disabled", .size = 1, .value = 0 },
    .{ .category = "hid_debug", .name = "force_handheld", .size = 1, .value = 1 },
    .{ .category = "hid_debug", .name = "disabled_features_per_id", .size = 0xA8, .value = 0 },
    .{ .category = "hid_debug", .name = "touch_firmware_auto_update_disabled", .size = 1, .value = 0 },
    .{ .category = "mii", .name = "is_db_test_mode_enabled", .size = 1, .value = 0 },
    .{ .category = "settings_debug", .name = "is_debug_mode_enabled", .size = 1, .value = 0 },
    .{ .category = "err", .name = "applet_auto_close", .size = 1, .value = 0 },
};

fn find_item(ctx: *Ctx) ?usize {
    const category_buffer = if (ctx.request.x_count > 0) ctx.request.x[0] else if (ctx.request.a_count > 0) ctx.request.a[0] else return null;
    const name_buffer = if (ctx.request.x_count > 1) ctx.request.x[1] else if (ctx.request.a_count > 1) ctx.request.a[1] else return null;
    var category_bytes: [0x41]u8 = undefined;
    var name_bytes: [0x41]u8 = undefined;
    const category = read_text(category_buffer.address, category_buffer.size, &category_bytes);
    const name = read_text(name_buffer.address, name_buffer.size, &name_bytes);
    for (0..ITEMS.len) |i| {
        if (equal(ITEMS[i].category, category) and equal(ITEMS[i].name, name)) {
            return i;
        }
    }
    return null;
}

fn item_value_size(ctx: *Ctx) void {
    const index = if (find_item(ctx)) |found| found else {
        ctx.response.result = set.RESULT_UNKNOWN;
        return;
    };
    ctx.response.push64(ITEMS[index].size);
}

fn item_value(ctx: *Ctx) void {
    const index = if (find_item(ctx)) |found| found else {
        ctx.response.result = set.RESULT_UNKNOWN;
        return;
    };
    const item = ITEMS[index];
    var size: u64 = 0;
    if (util.out_buffer(ctx)) |target| {
        size = @min(item.size, target.size);
        var bytes: [0xA8]u8 = @splat(0);
        for (0..8) |i| {
            bytes[i] = @truncate(item.value >> @as(u6, @intCast(i * 8)));
        }
        _ = kernel.memory.write_bytes(target.address, bytes[0..@intCast(size)]);
    }
    ctx.response.push64(size);
}

fn fill_crc(digits_source: u32, out: []u8) void {
    var digits: [10]u8 = undefined;
    var divisor: u32 = 1000000000;
    for (0..10) |i| {
        digits[i] = @intCast((digits_source / divisor) % 10);
        if (divisor > 1) {
            divisor = divisor / 10;
        }
    }
    const retail = [4]u8{ 1, 4, 5, 7 };
    digits[0] = retail[(digits_source % 10) % 4];
    digits[1] = 0;
    for (0..10) |i| {
        out[i] = digits[i] + '0';
    }
    var sum_odd: u32 = 0;
    var sum_even: u32 = 0;
    for (0..5) |i| {
        sum_odd = sum_odd + digits[i * 2];
        sum_even = sum_even + digits[i * 2 + 1];
    }
    var sum_digit: u32 = ((sum_even * 3) + sum_odd) % 10;
    if (sum_digit != 0) {
        sum_digit = 10 - sum_digit;
    }
    out[10] = @intCast(sum_digit + '0');
}

fn battery_lot(ctx: *Ctx) void {
    var lot: [0x18]u8 = @splat(0);
    copy_text(lot[0..9], "BHACHZZAD");
    lot[9] = 'A';
    fill_crc(0, lot[10..21]);
    ctx.response.push_bytes(&lot);
}

fn serial_number(ctx: *Ctx) void {
    var serial: [0x18]u8 = @splat(0);
    serial[0] = 'X';
    serial[1] = 'A';
    serial[2] = switch (set.region_index) {
        0 => 'J',
        1 => 'W',
        2 => 'E',
        3 => 'M',
        4, 5 => 'C',
        else => 'W',
    };
    fill_crc(0, serial[3..14]);
    ctx.response.push_bytes(&serial);
}

fn audio_mode_offset(target: u32) ?usize {
    if (target < 1 or target > 5) {
        return null;
    }
    return OFF_AUDIO_MODES + (target - 1) * 4;
}

fn array_get(ctx: *Ctx, count_offset: usize, items_offset: usize, item_size: usize, max: usize) void {
    var count: u32 = get32(count_offset);
    if (util.out_buffer(ctx)) |target| {
        const capacity: u32 = @intCast(target.size / item_size);
        count = @min(count, capacity);
        _ = kernel.memory.write_bytes(target.address, blob[items_offset..][0 .. count * item_size]);
    } else {
        count = 0;
    }
    _ = max;
    ctx.response.push32(count);
}

fn array_set(ctx: *Ctx, count_offset: usize, items_offset: usize, item_size: usize, max: usize) void {
    const source = if (util.in_buffer(ctx)) |found| found else {
        put32(count_offset, 0);
        return;
    };
    const count: usize = @intCast(@min(source.size / item_size, max));
    put32(count_offset, @intCast(count));
    _ = kernel.memory.read_bytes(source.address, blob[items_offset..][0 .. count * item_size]);
}

pub fn interface(ctx: *Ctx) void {
    init();
    const command = ctx.request.command;
    for (0..FIELDS.len) |i| {
        const field = FIELDS[i];
        if (command == field.get) {
            ctx.response.push_bytes(blob[field.offset..][0..field.size]);
            return;
        }
        if (command == field.set) {
            const base = ctx.request.param(0);
            for (0..field.size) |k| {
                blob[field.offset + k] = ctx.request.raw[base + k];
            }
            return;
        }
    }
    switch (command) {
        0 => {
            const code = ctx.request.u64_at(ctx.request.param(0));
            for (0..set.AVAILABLE_LANGUAGE_CODES.len) |i| {
                if (set.AVAILABLE_LANGUAGE_CODES[i] == code) {
                    if (i >= set.language_index) {
                        set.language_index = i;
                    }
                    return;
                }
            }
        },
        3 => firmware_version(ctx, false),
        4 => firmware_version(ctx, true),
        21 => array_get(ctx, OFF_EULA_COUNT, OFF_EULA, 0x30, EULA_MAX),
        22 => array_set(ctx, OFF_EULA_COUNT, OFF_EULA, 0x30, EULA_MAX),
        31 => array_get(ctx, OFF_ACCOUNT_NOTIFICATION_COUNT, OFF_ACCOUNT_NOTIFICATION, 0x18, ACCOUNT_NOTIFICATION_MAX),
        32 => array_set(ctx, OFF_ACCOUNT_NOTIFICATION_COUNT, OFF_ACCOUNT_NOTIFICATION, 0x18, ACCOUNT_NOTIFICATION_MAX),
        26 => blob[OFF_USB30] = ctx.request.raw[ctx.request.param(0)],
        37 => item_value_size(ctx),
        38 => item_value(ctx),
        43 => {
            const offset = if (audio_mode_offset(ctx.request.u32_at(ctx.request.param(0)))) |found| found else {
                return;
            };
            ctx.response.push32(get32(offset));
        },
        44 => {
            const offset = if (audio_mode_offset(ctx.request.u32_at(ctx.request.param(0)))) |found| found else {
                return;
            };
            put32(offset, ctx.request.u32_at(ctx.request.param(0) + 4));
        },
        57 => {
            const region = ctx.request.u32_at(ctx.request.param(0));
            if (region <= 6) {
                set.region_index = region;
            }
        },
        62 => util.push_bool(ctx, false),
        67 => battery_lot(ctx),
        68 => serial_number(ctx),
        77 => {
            if (util.out_buffer(ctx)) |target| {
                var name: [0x80]u8 = @splat(0);
                copy_text(&name, set.DEVICE_NAME);
                const count: usize = @intCast(@min(target.size, name.len));
                _ = kernel.memory.write_bytes(target.address, name[0..count]);
            }
        },
        78 => {},
        79 => ctx.response.push32(1),
        90 => ctx.response.push_bytes(blob[OFF_MII_AUTHOR..][0..16]),
        149 => {
            var version: [0x40]u8 = @splat(0);
            copy_text(version[0x20..], "0.0.0");
            ctx.response.push_bytes(&version);
        },
        174 => {
            ctx.response.push32(0xFF323232);
            ctx.response.push32(0xFF323232);
            ctx.response.push32(0xFFFFFFFF);
            ctx.response.push32(0xFFFFFFFF);
            ctx.response.push32(0xFF000000);
        },
        183 => ctx.response.push32(1),
        184 => {},
        185 => ctx.response.push32(0),
        315 => ctx.response.push32(0),
        319 => {
            if (util.out_buffer(ctx)) |target| {
                var zero: [0x40]u8 = @splat(0);
                const count: usize = @intCast(@min(target.size, zero.len));
                _ = kernel.memory.write_bytes(target.address, zero[0..count]);
            }
            ctx.response.push32(0);
        },
        321 => {
            const zero: [0x40]u8 = @splat(0);
            ctx.response.push_bytes(&zero);
        },
        else => services.unhandled(ctx),
    }
}
