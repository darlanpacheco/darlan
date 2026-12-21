const std = @import("std");
const core = @import("root");
const repeat = @import("repeat");
const controls = @import("controls");
pub const memory = @import("decode/memory.zig");
pub const image = @import("decode/image.zig");
const scale = @import("decode/scale.zig");

pub const version: u32 = 1;

const viewport_width: usize = 1920;
const viewport_height: usize = 1080;
const frames_per_second: f64 = 60;
const sample_rate: u32 = 48000;
const scroll_speed: f32 = 1350.0 / 60.0;
const page_rows_maximum: usize = 24000;
const page_columns_maximum: usize = 8192;
const settle_frames: u32 = 10;
const zoom_minimum: f32 = 1.0;
const zoom_maximum: f32 = 3.0;
const zoom_rate: f32 = 1.008;

const button_right = controls.button_right;
const button_left = controls.button_left;
const button_up = controls.button_up;
const button_down = controls.button_down;
const button_r = controls.button_r;
const button_l = controls.button_l;
const button_l2 = controls.button_l2;
const button_r2 = controls.button_r2;

pub const Item = extern struct {
    data: [*]const u8,
    size: usize,
};

var page_count: usize = 0;

pub const Info = extern struct {
    name: [*:0]const u8,
    extension: [*:0]const u8,
    video_mode: u32,
    width: u32,
    height: u32,
    aspect: f32,
    frames_per_second: f64,
    sample_rate: u32,
};

pub const Options = extern struct {
    resolution_scale: u32,
    anisotropic: u32,
};

pub const Video = extern struct {
    pixels: [*]const u32,
    width: u32,
    height: u32,
    pitch: u32,
};

pub const Audio = extern struct {
    samples: [*]const i16,
    frames: usize,
};

pub const Save = extern struct {
    data: [*]const u8,
    size: usize,
    changed: bool,
};

var loaded = false;
var edge: i32 = 0;
var right_repeat: repeat.State = .{};
var left_repeat: repeat.State = .{};
var viewport: []u32 = &.{};
var page: []u32 = &.{};
var page_width: usize = 0;
var page_height: usize = 0;
var page_index: usize = 0;
var source: image.Image = .{ .pixels = &.{}, .width = 0, .height = 0 };
var zoom: f32 = 1;
var layout_zoom: f32 = 1;
var settle: u32 = 0;
var scroll: f32 = 0;
var scroll_x: f32 = 0;
var buttons: u32 = 0;
var dirty = true;
var silence: [2]i16 = .{ 0, 0 };
var no_save: [1]u8 = .{0};

export fn core_get_info(info: *Info) void {
    info.* = .{
        .name = core.name,
        .extension = core.extension,
        .video_mode = 0,
        .width = viewport_width,
        .height = viewport_height,
        .aspect = 16.0 / 9.0,
        .frames_per_second = frames_per_second,
        .sample_rate = sample_rate,
    };
}

export fn core_load(content: [*]const u8, content_size: usize, _: ?[*]const u8, _: usize) bool {
    const single = [1]Item{.{ .data = content, .size = content_size }};
    return core_load_many(&single, 1);
}

export fn core_load_many(list: [*]const Item, count: usize) bool {
    if (loaded) {
        core_unload();
    }

    if (count == 0) {
        return false;
    }

    page_count = core.open(list[0..count]);
    if (page_count == 0) {
        return false;
    }

    viewport = memory.allocate_pixels(viewport_width * viewport_height);
    @memset(viewport, 0xFF000000);

    page_index = 0;
    zoom = 1;
    buttons = 0;
    edge = 0;
    right_repeat = .{};
    left_repeat = .{};
    load_page();

    loaded = true;
    return true;
}

export fn core_next(_: bool) bool {
    return move(1);
}

export fn core_take_edge() i32 {
    const result = edge;
    edge = 0;
    return result;
}

export fn core_previous() bool {
    return move(-1);
}

export fn core_set_options(_: *const Options) void {}

export fn core_get_keybinds() [*:0]const u8 {
    return controls.keybinds;
}

export fn core_get_keybinds_file() [*:0]const u8 {
    return controls.file;
}

export fn core_set_input(port: u32, value: u32) void {
    if (port == 0) {
        buttons = value;
    }
}

export fn core_set_clock(_: i64) void {}

export fn core_run_frame() void {
    if (!loaded) {
        return;
    }

    if (repeat.update(&right_repeat, buttons & button_right != 0)) {
        if (!move(1) and right_repeat.held == 0) {
            edge = 1;
        }
    } else if (repeat.update(&left_repeat, buttons & button_left != 0)) {
        if (!move(-1) and left_repeat.held == 0) {
            edge = -1;
        }
    }

    const zooming = buttons & (button_r | button_l) != 0;
    if (buttons & button_r != 0) {
        change_zoom(zoom_rate);
    }
    if (buttons & button_l != 0) {
        change_zoom(1 / zoom_rate);
    }

    const before = scroll;
    const before_x = scroll_x;
    if (buttons & button_down != 0) {
        scroll = scroll + scroll_speed;
    }
    if (buttons & button_up != 0) {
        scroll = scroll - scroll_speed;
    }
    if (buttons & button_r2 != 0) {
        scroll_x = scroll_x + scroll_speed;
    }
    if (buttons & button_l2 != 0) {
        scroll_x = scroll_x - scroll_speed;
    }

    if (settle > 0 and !zooming) {
        settle = settle - 1;
        if (settle == 0 and zoom != layout_zoom) {
            layout();
        }
    }

    clamp_scroll();

    if (scroll != before or scroll_x != before_x) {
        dirty = true;
    }
    if (dirty) {
        render();
        dirty = false;
    }
}

export fn core_get_video(target: *Video) void {
    target.* = .{
        .pixels = viewport.ptr,
        .width = viewport_width,
        .height = viewport_height,
        .pitch = viewport_width,
    };
}

export fn core_get_audio(target: *Audio) void {
    target.* = .{
        .samples = &silence,
        .frames = 0,
    };
}

export fn core_get_save(target: *Save) void {
    target.* = .{
        .data = &no_save,
        .size = 0,
        .changed = false,
    };
}

export fn core_unload() void {
    if (!loaded) {
        return;
    }

    free_page();
    free_source();
    core.close();
    page_count = 0;
    memory.free_pixels(viewport);
    viewport = &.{};
    loaded = false;
}

fn free_page() void {
    memory.free_pixels(page);
    page = &.{};
    page_width = 0;
    page_height = 0;
}

fn free_source() void {
    memory.free_pixels(source.pixels);
    source = .{ .pixels = &.{}, .width = 0, .height = 0 };
}

fn display_width() f32 {
    return @as(f32, @floatFromInt(page_width)) * zoom / layout_zoom;
}

fn display_height() f32 {
    return @as(f32, @floatFromInt(page_height)) * zoom / layout_zoom;
}

fn clamp_scroll() void {
    const view_width: f32 = @floatFromInt(viewport_width);
    const view_height: f32 = @floatFromInt(viewport_height);
    scroll = std.math.clamp(scroll, 0, @max(display_height() - view_height, 0));
    scroll_x = std.math.clamp(scroll_x, 0, @max(display_width() - view_width, 0));
}

fn change_zoom(factor: f32) void {
    if (page.len == 0) {
        return;
    }

    const next = std.math.clamp(zoom * factor, zoom_minimum, zoom_maximum);
    if (next == zoom) {
        return;
    }

    const view_width: f32 = @floatFromInt(viewport_width);
    const view_height: f32 = @floatFromInt(viewport_height);
    const old_width = display_width();
    const old_height = display_height();
    const center_x = if (old_width <= view_width) old_width / 2 else scroll_x + view_width / 2;
    const center_y = if (old_height <= view_height) old_height / 2 else scroll + view_height / 2;
    const change = next / zoom;

    zoom = next;
    scroll_x = center_x * change - view_width / 2;
    scroll = center_y * change - view_height / 2;
    clamp_scroll();
    settle = settle_frames;
    dirty = true;
}

fn move(delta: i32) bool {
    if (!loaded) {
        return false;
    }

    if (delta > 0 and page_index + 1 < page_count) {
        page_index = page_index + 1;
    } else if (delta < 0 and page_index > 0) {
        page_index = page_index - 1;
    } else {
        return false;
    }

    load_page();
    return true;
}

fn load_page() void {
    free_page();
    free_source();
    scroll = 0;
    dirty = true;

    const bytes = if (core.page(page_index)) |found| found else return;
    defer core.release(bytes);

    source = if (image.decode(bytes)) |decoded| decoded else return;

    layout();
    scroll_x = @floatFromInt(if (page_width > viewport_width) (page_width - viewport_width) / 2 else 0);
    settle = 0;
}

fn layout() void {
    memory.free_pixels(page);
    page = &.{};

    const width: f32 = @floatFromInt(source.width);
    const height: f32 = @floatFromInt(source.height);
    const view_width: f32 = @floatFromInt(viewport_width);
    const view_height: f32 = @floatFromInt(viewport_height);

    var factor = @min(view_width / width, view_height / height);
    factor = factor * zoom;
    factor = @min(factor, @as(f32, @floatFromInt(page_rows_maximum)) / height);
    factor = @min(factor, @as(f32, @floatFromInt(page_columns_maximum)) / width);

    page_width = @max(@as(usize, @intFromFloat(@round(width * factor))), 1);
    page_height = @max(@as(usize, @intFromFloat(@round(height * factor))), 1);
    page = scale.resize(source, page_width, page_height);
    layout_zoom = zoom;
    dirty = true;
}

fn render() void {
    @memset(viewport, 0xFF000000);

    if (page.len == 0) {
        return;
    }

    const ratio = zoom / layout_zoom;
    const shown_width = @as(usize, @intFromFloat(@round(display_width())));
    const shown_height = @as(usize, @intFromFloat(@round(display_height())));
    const columns = @min(shown_width, viewport_width);
    const rows = @min(shown_height, viewport_height);
    const left = (viewport_width - columns) / 2;
    const top = (viewport_height - rows) / 2;
    const first_x = @min(@as(usize, @intFromFloat(@round(scroll_x))), shown_width - columns);
    const first_y = @min(@as(usize, @intFromFloat(@round(scroll))), shown_height - rows);

    if (ratio == 1) {
        for (0..rows) |row| {
            const target = viewport[(top + row) * viewport_width + left ..][0..columns];
            const row_pixels = page[(first_y + row) * page_width + first_x ..][0..columns];
            @memcpy(target, row_pixels);
        }
        return;
    }

    const inverse = 1 / ratio;
    for (0..rows) |row| {
        const source_y = @min(@as(usize, @intFromFloat(@as(f32, @floatFromInt(first_y + row)) * inverse)), page_height - 1);
        const target = viewport[(top + row) * viewport_width + left ..][0..columns];
        const row_pixels = page[source_y * page_width ..][0..page_width];
        for (0..columns) |column| {
            const source_x = @min(@as(usize, @intFromFloat(@as(f32, @floatFromInt(first_x + column)) * inverse)), page_width - 1);
            target[column] = row_pixels[source_x];
        }
    }
}
