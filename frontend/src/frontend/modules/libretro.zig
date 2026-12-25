const std = @import("std");
const api = @import("platform");
const retro = api.global.retro;

const PIXEL_FORMAT_0RGB1555: u32 = 0;
const PIXEL_FORMAT_XRGB8888: u32 = 1;
const PIXEL_FORMAT_RGB565: u32 = 2;

const DEVICE_NONE: u32 = 0;
const DEVICE_JOYPAD: u32 = 1;
const DEVICE_ID_JOYPAD_MASK: u32 = 256;
const MEMORY_SAVE_RAM: u32 = 0;
const HARDWARE_FRAME_VALID: usize = std.math.maxInt(usize);

const RetroInit = *const fn () callconv(.c) void;
const RetroDeinit = *const fn () callconv(.c) void;
const RetroRun = *const fn () callconv(.c) void;
const RetroGetSystemInfo = *const fn (*retro.retro_system_info) callconv(.c) void;
const RetroGetSystemAvInfo = *const fn (*retro.retro_system_av_info) callconv(.c) void;
const RetroSetEnvironment = *const fn (*const fn (c_uint, ?*anyopaque) callconv(.c) bool) callconv(.c) void;
const RetroSetVideoRefresh = *const fn (*const fn (?*const anyopaque, c_uint, c_uint, usize) callconv(.c) void) callconv(.c) void;
const RetroSetAudioSample = *const fn (*const fn (i16, i16) callconv(.c) void) callconv(.c) void;
const RetroSetAudioSampleBatch = *const fn (*const fn ([*c]const i16, usize) callconv(.c) usize) callconv(.c) void;
const RetroSetInputPoll = *const fn (*const fn () callconv(.c) void) callconv(.c) void;
const RetroSetInputState = *const fn (*const fn (c_uint, c_uint, c_uint, c_uint) callconv(.c) i16) callconv(.c) void;
const RetroSetControllerPortDevice = *const fn (c_uint, c_uint) callconv(.c) void;
const RetroLoadGame = *const fn (*const retro.retro_game_info) callconv(.c) bool;
const RetroUnloadGame = *const fn () callconv(.c) void;
const RetroGetMemoryData = *const fn (c_uint) callconv(.c) ?*anyopaque;
const RetroGetMemorySize = *const fn (c_uint) callconv(.c) usize;

const Functions = struct {
    init: RetroInit,
    deinit: RetroDeinit,
    run: RetroRun,
    get_system_info: RetroGetSystemInfo,
    get_system_av_info: RetroGetSystemAvInfo,
    set_environment: RetroSetEnvironment,
    set_video_refresh: RetroSetVideoRefresh,
    set_audio_sample: RetroSetAudioSample,
    set_audio_sample_batch: RetroSetAudioSampleBatch,
    set_input_poll: RetroSetInputPoll,
    set_input_state: RetroSetInputState,
    set_controller_port_device: RetroSetControllerPortDevice,
    load_game: RetroLoadGame,
    unload_game: RetroUnloadGame,
    get_memory_data: RetroGetMemoryData,
    get_memory_size: RetroGetMemorySize,
};

var library: api.library.Library = undefined;
var functions: Functions = undefined;
var window: api.api = undefined;
var loaded = false;

var pixel_format: u32 = PIXEL_FORMAT_0RGB1555;
var frame_pixels: []u32 = &.{};
var frame_width: u32 = 0;
var frame_height: u32 = 0;
var frame_ready = false;

var aspect: f32 = 4.0 / 3.0;
var frames_per_second: f64 = 60;
var joypads: [api.input.PLAYERS]u16 = @splat(0);
var players: u32 = 0;

var content_data: []u8 = &.{};
var content_path_buffer: [1024]u8 = undefined;
var system_path_buffer: [1024]u8 = undefined;
var save_path_buffer: [1024]u8 = undefined;
var save_file_buffer: [1024]u8 = undefined;
var system_path: [:0]const u8 = "";
var save_path: [:0]const u8 = "";
var save_file: []const u8 = "";

pub fn start(target_window: api.api, core_path: []const u8, content_path: []const u8) void {
    window = target_window;

    create_directories();

    library = api.library.open(core_path);
    load_functions();

    functions.set_environment(&on_environment);
    functions.set_video_refresh(&on_video_refresh);
    functions.set_audio_sample(&on_audio_sample);
    functions.set_audio_sample_batch(&on_audio_sample_batch);
    functions.set_input_poll(&on_input_poll);
    functions.set_input_state(&on_input_state);

    functions.init();
    api.input.start(core_path, "");

    var system_info = std.mem.zeroes(retro.retro_system_info);
    functions.get_system_info(&system_info);

    const c_content_path = api.global.c_string(&content_path_buffer, content_path);

    var game_info = std.mem.zeroes(retro.retro_game_info);
    game_info.path = c_content_path.ptr;

    if (!system_info.need_fullpath) {
        content_data = api.file.read(content_path);
        game_info.data = content_data.ptr;
        game_info.size = content_data.len;
    }

    if (!functions.load_game(&game_info)) {
        @panic("core load game error");
    }

    players = 0;
    connect_ports(api.input.update_gamepads());

    var av_info = std.mem.zeroes(retro.retro_system_av_info);
    functions.get_system_av_info(&av_info);
    apply_av_info(av_info);

    set_save_file(content_path);
    load_save_ram();

    var title_buffer: [512]u8 = undefined;
    const title = if (std.fmt.bufPrint(&title_buffer, "{s} - {s}", .{ std.mem.span(system_info.library_name), get_file_stem(content_path) })) |unwrapped| unwrapped else |_| "frontend";
    api.global.window_title(window, title);

    api.audio.start(@intFromFloat(@round(av_info.timing.sample_rate)));

    loaded = true;
}
pub fn stop() void {
    if (!loaded) {
        return;
    }

    api.audio.stop();
    write_save_ram();

    functions.unload_game();
    functions.deinit();
    api.library.close(library);

    if (content_data.len > 0) {
        api.file.free(content_data);
        content_data = &.{};
    }
    if (frame_pixels.len > 0) {
        std.heap.page_allocator.free(frame_pixels);
        frame_pixels = &.{};
    }

    loaded = false;
}

pub fn get_loaded() bool {
    return loaded;
}

pub fn get_frame_time() f64 {
    return 1.0 / frames_per_second;
}

pub fn run() void {
    functions.run();
}

pub fn get_frame() ?api.gpu.Frame {
    if (!frame_ready) {
        return null;
    }

    return .{
        .pixels = frame_pixels[0 .. frame_width * frame_height],
        .width = frame_width,
        .height = frame_height,
        .aspect = aspect,
    };
}

fn load_functions() void {
    functions = .{
        .init = @ptrCast(api.library.get_symbol(library, "retro_init")),
        .deinit = @ptrCast(api.library.get_symbol(library, "retro_deinit")),
        .run = @ptrCast(api.library.get_symbol(library, "retro_run")),
        .get_system_info = @ptrCast(api.library.get_symbol(library, "retro_get_system_info")),
        .get_system_av_info = @ptrCast(api.library.get_symbol(library, "retro_get_system_av_info")),
        .set_environment = @ptrCast(api.library.get_symbol(library, "retro_set_environment")),
        .set_video_refresh = @ptrCast(api.library.get_symbol(library, "retro_set_video_refresh")),
        .set_audio_sample = @ptrCast(api.library.get_symbol(library, "retro_set_audio_sample")),
        .set_audio_sample_batch = @ptrCast(api.library.get_symbol(library, "retro_set_audio_sample_batch")),
        .set_input_poll = @ptrCast(api.library.get_symbol(library, "retro_set_input_poll")),
        .set_input_state = @ptrCast(api.library.get_symbol(library, "retro_set_input_state")),
        .set_controller_port_device = @ptrCast(api.library.get_symbol(library, "retro_set_controller_port_device")),
        .load_game = @ptrCast(api.library.get_symbol(library, "retro_load_game")),
        .unload_game = @ptrCast(api.library.get_symbol(library, "retro_unload_game")),
        .get_memory_data = @ptrCast(api.library.get_symbol(library, "retro_get_memory_data")),
        .get_memory_size = @ptrCast(api.library.get_symbol(library, "retro_get_memory_size")),
    };
}

fn create_directories() void {
    const home = api.file.get_home();

    var buffer: [1024]u8 = undefined;
    const directories = [_][]const u8{ "/.config", "/.config/frontend", "/.config/frontend/system", "/.config/frontend/saves" };

    for (directories) |directory| {
        if (std.fmt.bufPrint(&buffer, "{s}{s}", .{ home, directory })) |path| {
            api.file.make_directory(path);
        } else |_| {
            @panic("directory path error");
        }
    }

    system_path = if (std.fmt.bufPrintSentinel(&system_path_buffer, "{s}/.config/frontend/system", .{home}, 0)) |unwrapped| unwrapped else |_| @panic("system path error");
    save_path = if (std.fmt.bufPrintSentinel(&save_path_buffer, "{s}/.config/frontend/saves", .{home}, 0)) |unwrapped| unwrapped else |_| @panic("save path error");
}

fn get_file_stem(path: []const u8) []const u8 {
    var stem_start: usize = 0;
    var end: usize = path.len;

    for (path, 0..) |character, index| {
        if (character == '/') {
            stem_start = index + 1;
            end = path.len;
        }
        if (character == '.' and index > stem_start) {
            end = index;
        }
    }

    return path[stem_start..end];
}

fn set_save_file(content_path: []const u8) void {
    save_file = if (std.fmt.bufPrint(&save_file_buffer, "{s}/{s}.srm", .{ save_path, get_file_stem(content_path) })) |unwrapped| unwrapped else |_| @panic("save file error");
}

fn get_save_ram() []u8 {
    const size = functions.get_memory_size(MEMORY_SAVE_RAM);
    const data = functions.get_memory_data(MEMORY_SAVE_RAM);

    if (size == 0 or data == null) {
        return &.{};
    }

    const bytes: [*]u8 = @ptrCast(data);
    return bytes[0..size];
}

fn load_save_ram() void {
    const memory = get_save_ram();

    if (memory.len == 0 or !api.file.exists(save_file)) {
        return;
    }

    const data = api.file.read(save_file);
    defer api.file.free(data);

    const size = @min(data.len, memory.len);
    @memcpy(memory[0..size], data[0..size]);
}

fn write_save_ram() void {
    const memory = get_save_ram();

    if (memory.len == 0) {
        return;
    }

    api.file.write(save_file, memory);
}

fn apply_geometry(geometry: retro.retro_game_geometry) void {
    if (geometry.aspect_ratio > 0) {
        aspect = geometry.aspect_ratio;
    } else if (geometry.base_height > 0) {
        aspect = @as(f32, @floatFromInt(geometry.base_width)) / @as(f32, @floatFromInt(geometry.base_height));
    }

    ensure_frame_pixels(geometry.max_width, geometry.max_height);
}

fn apply_av_info(av_info: retro.retro_system_av_info) void {
    if (av_info.timing.fps > 0) {
        frames_per_second = av_info.timing.fps;
    }

    apply_geometry(av_info.geometry);
}

fn ensure_frame_pixels(width: u32, height: u32) void {
    const count = @as(usize, width) * @as(usize, height);

    if (count <= frame_pixels.len) {
        return;
    }

    if (frame_pixels.len > 0) {
        std.heap.page_allocator.free(frame_pixels);
    }

    frame_pixels = if (std.heap.page_allocator.alloc(u32, count)) |unwrapped| unwrapped else |_| @panic("frame memory error");
}

fn on_environment(command: c_uint, data: ?*anyopaque) callconv(.c) bool {
    const id = command & 0xFFFF;

    switch (id) {
        3 => {
            const value: *bool = @ptrCast(@alignCast(data));
            value.* = true;
            return true;
        },
        61 => {
            const value: *c_uint = @ptrCast(@alignCast(data));
            value.* = api.input.PLAYERS;
            return true;
        },
        9 => {
            const value: *[*c]const u8 = @ptrCast(@alignCast(data));
            value.* = system_path.ptr;
            return true;
        },
        31 => {
            const value: *[*c]const u8 = @ptrCast(@alignCast(data));
            value.* = save_path.ptr;
            return true;
        },
        10 => {
            const value: *const c_uint = @ptrCast(@alignCast(data));
            if (value.* > PIXEL_FORMAT_RGB565) {
                return false;
            }
            pixel_format = value.*;
            return true;
        },
        15 => {
            const value: *retro.retro_variable = @ptrCast(@alignCast(data));
            value.value = null;
            return false;
        },
        17 => {
            const value: *bool = @ptrCast(@alignCast(data));
            value.* = false;
            return true;
        },
        32 => {
            const value: *const retro.retro_system_av_info = @ptrCast(@alignCast(data));
            apply_av_info(value.*);
            return true;
        },
        37 => {
            const value: *const retro.retro_game_geometry = @ptrCast(@alignCast(data));
            apply_geometry(value.*);
            return true;
        },
        39 => {
            const value: *c_uint = @ptrCast(@alignCast(data));
            value.* = 0;
            return true;
        },
        47 => {
            if (data) |pointer| {
                const value: *c_int = @ptrCast(@alignCast(pointer));
                value.* = 3;
            }
            return true;
        },
        52 => {
            const value: *c_uint = @ptrCast(@alignCast(data));
            value.* = 0;
            return true;
        },
        8, 11, 16, 18, 35, 36, 51 => {
            return true;
        },
        else => {
            return false;
        },
    }
}

fn on_video_refresh(data: ?*const anyopaque, width: c_uint, height: c_uint, pitch: usize) callconv(.c) void {
    const pointer = if (data) |unwrapped| unwrapped else return;

    if (@intFromPtr(pointer) == HARDWARE_FRAME_VALID or width == 0 or height == 0) {
        return;
    }

    ensure_frame_pixels(width, height);

    const source: [*]const u8 = @ptrCast(pointer);

    for (0..height) |y| {
        const row = source + y * pitch;
        const target = frame_pixels[y * width .. y * width + width];

        if (pixel_format == PIXEL_FORMAT_XRGB8888) {
            const pixels: [*]const u32 = @ptrCast(@alignCast(row));
            for (0..width) |x| {
                target[x] = pixels[x] | 0xFF000000;
            }
        } else if (pixel_format == PIXEL_FORMAT_RGB565) {
            const pixels: [*]const u16 = @ptrCast(@alignCast(row));
            for (0..width) |x| {
                target[x] = convert_rgb565(pixels[x]);
            }
        } else {
            const pixels: [*]const u16 = @ptrCast(@alignCast(row));
            for (0..width) |x| {
                target[x] = convert_0rgb1555(pixels[x]);
            }
        }
    }

    frame_width = width;
    frame_height = height;
    frame_ready = true;
}

fn convert_rgb565(pixel: u16) u32 {
    const red: u32 = (pixel >> 11) & 0x1F;
    const green: u32 = (pixel >> 5) & 0x3F;
    const blue: u32 = pixel & 0x1F;

    const red_8 = (red << 3) | (red >> 2);
    const green_8 = (green << 2) | (green >> 4);
    const blue_8 = (blue << 3) | (blue >> 2);

    return 0xFF000000 | (red_8 << 16) | (green_8 << 8) | blue_8;
}

fn convert_0rgb1555(pixel: u16) u32 {
    const red: u32 = (pixel >> 10) & 0x1F;
    const green: u32 = (pixel >> 5) & 0x1F;
    const blue: u32 = pixel & 0x1F;

    const red_8 = (red << 3) | (red >> 2);
    const green_8 = (green << 3) | (green >> 2);
    const blue_8 = (blue << 3) | (blue >> 2);

    return 0xFF000000 | (red_8 << 16) | (green_8 << 8) | blue_8;
}

fn on_audio_sample(left: i16, right: i16) callconv(.c) void {
    const samples = [2]i16{ left, right };
    api.audio.write(&samples, 1);
}

fn on_audio_sample_batch(data: [*c]const i16, frames: usize) callconv(.c) usize {
    if (data == null) {
        return frames;
    }

    api.audio.write(data, frames);
    return frames;
}

fn connect_ports(connected: u32) void {
    for (@min(connected, players)..@max(connected, players)) |port| {
        const device: c_uint = if (port < connected) DEVICE_JOYPAD else DEVICE_NONE;
        functions.set_controller_port_device(@intCast(port), device);
    }
    players = connected;
}

fn on_input_poll() callconv(.c) void {
    const connected = api.input.update_gamepads();
    if (connected != players) {
        connect_ports(connected);
    }

    for (&joypads, 0..) |*joypad, port| {
        joypad.* = api.input.get_joypad(window, port);
    }
}

fn on_input_state(port: c_uint, device: c_uint, _: c_uint, id: c_uint) callconv(.c) i16 {
    if (port >= api.input.PLAYERS or device != DEVICE_JOYPAD) {
        return 0;
    }

    const joypad = joypads[port];

    if (id == DEVICE_ID_JOYPAD_MASK) {
        return @bitCast(joypad);
    }

    if (id > 15) {
        return 0;
    }

    return @intCast((joypad >> @intCast(id)) & 1);
}
