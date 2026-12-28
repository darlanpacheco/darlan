const std = @import("std");
const api = @import("platform");
const states = @import("states.zig");
const frontend = @import("frontend");

const Info = extern struct {
    name: [*:0]const u8,
    extension: [*:0]const u8,
    video_mode: u32,
    width: u32,
    height: u32,
    aspect: f32,
    frames_per_second: f64,
    sample_rate: u32,
};

const Options = extern struct {
    resolution_height: u32,
};

const Video = extern struct {
    pixels: [*]const u32,
    width: u32,
    height: u32,
    pitch: u32,
};

const VulkanFrame = extern struct {
    image: ?*anyopaque,
    view: ?*anyopaque,
    format: u32,
    width: u32,
    height: u32,
};

const Audio = extern struct {
    samples: [*]const i16,
    frames: usize,
};

const Save = extern struct {
    data: [*]const u8,
    size: usize,
    changed: bool,
};

const Item = extern struct {
    data: [*]const u8,
    size: usize,
};

pub var list: []const []const u8 = &.{};
var item_slots: []Item = &.{};
var item_maps: [][]u8 = &.{};

const Functions = struct {
    get_info: *const fn (*Info) callconv(.c) void,
    get_keybinds_file: ?*const fn () callconv(.c) [*:0]const u8,
    load_many: ?*const fn ([*]const Item, usize) callconv(.c) bool,
    next: ?*const fn (bool) callconv(.c) bool,
    previous: ?*const fn () callconv(.c) bool,
    take_edge: ?*const fn () callconv(.c) i32,
    load: *const fn ([*]const u8, usize, ?[*]const u8, usize) callconv(.c) bool,
    set_options: *const fn (*const Options) callconv(.c) void,
    renders_3d: bool,
    set_input: *const fn (u32, u32) callconv(.c) void,
    set_players: ?*const fn (u32) callconv(.c) void,
    set_clock: *const fn (i64) callconv(.c) void,
    run_frame: *const fn () callconv(.c) void,
    get_video: *const fn (*Video) callconv(.c) void,
    get_audio: *const fn (*Audio) callconv(.c) void,
    get_save: *const fn (*Save) callconv(.c) void,
    unload: *const fn () callconv(.c) void,
    set_vulkan: ?*const fn (*const api.gpu.Context) callconv(.c) void,
    get_vulkan_frame: ?*const fn (*VulkanFrame) callconv(.c) void,
    set_game: ?*const fn ([*]const u8, usize) callconv(.c) void,
    get_system: ?*const fn () callconv(.c) [*:0]const u8,
    get_keybinds: ?*const fn () callconv(.c) [*:0]const u8,
    set_system: ?*const fn ([*]const u8, usize) callconv(.c) void,
    set_stick_right: ?*const fn (u32, u32) callconv(.c) void,
    get_state: ?*const fn (*states.Blob) callconv(.c) void,
    set_state: ?*const fn ([*]const u8, usize) callconv(.c) bool,
};

const video_mode_vulkan: u32 = 1;

const joypad_map = [16]u4{ 8, 0, 2, 3, 7, 6, 4, 5, 11, 10, 9, 1, 12, 13, 14, 15 };

var library: api.library.Library = undefined;
var functions: Functions = undefined;
var window: api.api = undefined;
var info: Info = undefined;
var loaded = false;
var players: u32 = 1;
var content_data: []u8 = &.{};

var frame_pixels: []u32 = &.{};
var save_file_buffer: [1024]u8 = undefined;
var save_file: []const u8 = "";

pub fn is_native(handle: api.library.Library) bool {
    return api.library.find_symbol(handle, "core_get_info") != null;
}

pub fn start(target_window: api.api, core_path: []const u8, content_path: []const u8) void {
    window = target_window;
    library = api.library.open(core_path);
    load_functions();

    functions.get_info(&info);

    const keybinds_name = if (functions.get_keybinds_file) |get_file| std.mem.span(get_file()) else core_path;
    if (functions.get_keybinds) |get_keybinds| {
        api.input.start(keybinds_name, std.mem.span(get_keybinds()));
    } else {
        api.input.start(core_path, "");
    }

    if (!has_any_extension(content_path, std.mem.span(info.extension))) {
        var message_buffer: [256]u8 = undefined;
        const message = if (std.fmt.bufPrint(&message_buffer, "this core only reads these files: {s}", .{std.mem.span(info.extension)})) |unwrapped| unwrapped else |_| "wrong file type";
        api.global.print(message);
        api.library.close(library);
        return;
    }

    if (info.video_mode == video_mode_vulkan) {
        if (functions.set_vulkan) |set_vulkan| {
            const context = api.gpu.get_context();
            set_vulkan(&context);
        } else {
            api.global.print("this core needs Vulkan and does not export core_set_vulkan");
            api.library.close(library);
            return;
        }
    }

    set_save_file(core_path, content_path);

    content_data = api.file.map(content_path);

    var save_data: []u8 = &.{};
    if (api.file.exists(save_file)) {
        save_data = api.file.read(save_file);
    }
    defer if (save_data.len > 0) api.file.free(save_data);

    var save_pointer: ?[*]const u8 = null;
    if (save_data.len > 0) {
        save_pointer = save_data.ptr;
    }

    functions.set_clock(api.global.get_local_clock());

    players = api.input.update_gamepads();
    if (functions.set_players) |set_players| {
        set_players(players);
    }

    if (functions.set_game) |set_game| {
        const game = get_file_stem(content_path);
        set_game(game.ptr, game.len);
    }

    if (functions.get_system) |get_system| {
        if (functions.set_system) |set_system| {
            if (!load_system_file(core_path, std.mem.span(get_system()), set_system)) {
                api.library.close(library);
                api.file.unmap(content_data);
                content_data = &.{};
                return;
            }
        }
    }

    const options: Options = .{
        .resolution_height = if (frontend.options.current.resolution_scaled == .on) frontend.options.current.resolution else 0,
    };
    functions.set_options(&options);

    if (!load_content(save_pointer, save_data.len)) {
        api.global.print("core load error");
        api.library.close(library);
        api.file.unmap(content_data);
        content_data = &.{};
        return;
    }

    functions.get_info(&info);

    states.start(get_core_name(core_path), get_file_stem(content_path), content_data);
    if (frontend.options.current.auto_load_state == .on) {
        if (functions.set_state) |set_state| {
            states.load(save_data, set_state);
        }
    }

    var title_buffer: [512]u8 = undefined;
    const title = if (std.fmt.bufPrint(&title_buffer, "{s} - {s}", .{ std.mem.span(info.name), get_file_stem(content_path) })) |unwrapped| unwrapped else |_| "frontend";
    api.global.window_title(window, title);

    api.audio.start(info.sample_rate);

    loaded = true;
}

fn load_content(save_pointer: ?[*]const u8, save_size: usize) bool {
    if (functions.load_many) |load_many| {
        if (list.len > 0) {
            const slots = if (std.heap.page_allocator.alloc(Item, list.len)) |unwrapped| unwrapped else |_| @panic("list memory error");
            const maps = if (std.heap.page_allocator.alloc([]u8, list.len)) |unwrapped| unwrapped else |_| @panic("list memory error");
            var count: usize = 0;

            for (list) |path| {
                if (!api.file.exists(path)) {
                    api.global.print(path);
                    continue;
                }
                const data = api.file.map(path);
                if (data.len == 0) {
                    continue;
                }
                maps[count] = data;
                slots[count] = .{ .data = data.ptr, .size = data.len };
                count = count + 1;
            }

            item_slots = slots[0..count];
            item_maps = maps[0..count];
            if (count == 0) {
                free_items();
                return false;
            }
            return load_many(slots.ptr, count);
        }
    }

    return functions.load(content_data.ptr, content_data.len, save_pointer, save_size);
}

fn free_items() void {
    for (item_maps) |data| {
        api.file.unmap(data);
    }
    if (item_slots.len > 0) {
        std.heap.page_allocator.free(item_slots);
    }
    if (item_maps.len > 0) {
        std.heap.page_allocator.free(item_maps);
    }
    item_slots = &.{};
    item_maps = &.{};
}

pub fn next(wrap: bool) bool {
    if (!loaded) {
        return false;
    }
    if (functions.next) |next_function| {
        return next_function(wrap);
    }
    return false;
}

pub fn take_edge() i32 {
    if (!loaded) {
        return 0;
    }
    if (functions.take_edge) |edge_function| {
        return edge_function();
    }
    return 0;
}

pub fn previous() bool {
    if (!loaded) {
        return false;
    }
    if (functions.previous) |previous_function| {
        return previous_function();
    }
    return false;
}

pub fn stop() void {
    if (!loaded) {
        return;
    }

    api.audio.stop();
    write_save(true);
    write_state();

    functions.unload();
    free_items();
    api.library.close(library);
    api.file.unmap(content_data);
    content_data = &.{};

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
    return 1.0 / info.frames_per_second;
}

pub fn run() void {
    send_input();
    functions.set_clock(api.global.get_local_clock());
    functions.run_frame();

    var audio: Audio = undefined;
    functions.get_audio(&audio);
    if (audio.frames > 0) {
        api.audio.write(audio.samples, audio.frames);
    }

    write_save(false);
}

fn send_input() void {
    const connected = api.input.update_gamepads();
    const previous_players = players;

    if (connected != players) {
        players = connected;
        for (connected..@max(connected, previous_players)) |port| {
            send_port_released(@intCast(port));
        }
        if (functions.set_players) |set_players| {
            set_players(connected);
        }
    }

    for (0..connected) |port| {
        send_port(port);
    }
}

fn send_port_released(port: u32) void {
    functions.set_input(port, 0);
    if (functions.set_stick_right) |set_stick_right| {
        set_stick_right(port, 0);
    }
}

fn send_port(port: usize) void {
    const stick = api.input.get_stick(port);
    const stick_bits = (@as(u32, @as(u8, @bitCast(stick[0]))) << 16) | (@as(u32, @as(u8, @bitCast(stick[1]))) << 24);
    // A core that exports core_set_stick_right reads the left stick as an axis: the frontend does not also send it as
    // D-pad bits, or a menu moves two steps
    const joypad = if (functions.set_stick_right != null) api.input.get_joypad_digital(window, port) else api.input.get_joypad(window, port);
    functions.set_input(@intCast(port), convert_joypad(joypad) | stick_bits);
    if (functions.set_stick_right) |set_stick_right| {
        const right = api.input.get_stick_right(port);
        set_stick_right(@intCast(port), (@as(u32, @as(u8, @bitCast(right[0])))) | (@as(u32, @as(u8, @bitCast(right[1]))) << 8));
    }
}

pub fn get_frame() ?api.gpu.Frame {
    if (info.video_mode == video_mode_vulkan) {
        return get_vulkan_frame();
    }

    var video: Video = undefined;
    functions.get_video(&video);

    const count = @as(usize, video.width) * @as(usize, video.height);

    if (frame_pixels.len < count) {
        if (frame_pixels.len > 0) {
            std.heap.page_allocator.free(frame_pixels);
        }
        frame_pixels = if (std.heap.page_allocator.alloc(u32, count)) |unwrapped| unwrapped else |_| @panic("frame memory error");
    }

    for (0..video.height) |y| {
        const source = video.pixels + y * video.pitch;
        const target = frame_pixels[y * video.width .. y * video.width + video.width];
        for (0..video.width) |x| {
            target[x] = source[x] | 0xFF000000;
        }
    }

    return .{
        .pixels = frame_pixels[0..count],
        .width = video.width,
        .height = video.height,
        .aspect = info.aspect,
        .three_dimensional = functions.renders_3d,
    };
}

fn get_vulkan_frame() ?api.gpu.Frame {
    const get_frame_function = if (functions.get_vulkan_frame) |unwrapped| unwrapped else return null;

    var frame: VulkanFrame = undefined;
    get_frame_function(&frame);

    if (frame.view == null or frame.width == 0 or frame.height == 0) {
        return null;
    }

    return .{
        .pixels = &.{},
        .width = frame.width,
        .height = frame.height,
        .aspect = info.aspect,
        .external = .{ .view = @ptrCast(frame.view) },
        .three_dimensional = true,
    };
}

fn convert_joypad(buttons: u16) u32 {
    var result: u32 = 0;

    for (joypad_map, 0..) |source, target| {
        if ((buttons >> source) & 1 != 0) {
            result = result | (@as(u32, 1) << @intCast(target));
        }
    }

    return result;
}

fn write_save(force: bool) void {
    var save: Save = undefined;
    functions.get_save(&save);

    if (save.size == 0) {
        return;
    }
    if (!save.changed and !force) {
        return;
    }

    api.file.write(save_file, save.data[0..save.size]);
}

fn write_state() void {
    if (frontend.options.current.auto_save_state != .on) {
        return;
    }
    const get_state = functions.get_state orelse return;

    var state: states.Blob = undefined;
    get_state(&state);
    if (state.size == 0) {
        return;
    }
    // the state goes with the save as it is on the disk, which is what the next run reads
    var save_data: []u8 = &.{};
    if (api.file.exists(save_file)) {
        save_data = api.file.read(save_file);
    }
    defer if (save_data.len > 0) api.file.free(save_data);
    states.write(save_data, state.data[0..state.size]);
}

fn load_functions() void {
    functions = .{
        .get_info = @ptrCast(api.library.get_symbol(library, "core_get_info")),
        .get_keybinds_file = @ptrCast(api.library.find_symbol(library, "core_get_keybinds_file")),
        .load = @ptrCast(api.library.get_symbol(library, "core_load")),
        .set_options = @ptrCast(api.library.get_symbol(library, "core_set_options")),
        .set_input = @ptrCast(api.library.get_symbol(library, "core_set_input")),
        .set_players = @ptrCast(api.library.find_symbol(library, "core_set_players")),
        .set_clock = @ptrCast(api.library.get_symbol(library, "core_set_clock")),
        .run_frame = @ptrCast(api.library.get_symbol(library, "core_run_frame")),
        .get_video = @ptrCast(api.library.get_symbol(library, "core_get_video")),
        .get_audio = @ptrCast(api.library.get_symbol(library, "core_get_audio")),
        .get_save = @ptrCast(api.library.get_symbol(library, "core_get_save")),
        .unload = @ptrCast(api.library.get_symbol(library, "core_unload")),
        .set_vulkan = @ptrCast(api.library.find_symbol(library, "core_set_vulkan")),
        .renders_3d = api.library.find_symbol(library, "core_renders_3d") != null,
        .get_vulkan_frame = @ptrCast(api.library.find_symbol(library, "core_get_vulkan_frame")),
        .load_many = @ptrCast(api.library.find_symbol(library, "core_load_many")),
        .next = @ptrCast(api.library.find_symbol(library, "core_next")),
        .previous = @ptrCast(api.library.find_symbol(library, "core_previous")),
        .take_edge = @ptrCast(api.library.find_symbol(library, "core_take_edge")),
        .set_game = @ptrCast(api.library.find_symbol(library, "core_set_game")),
        .get_system = @ptrCast(api.library.find_symbol(library, "core_get_system")),
        .get_keybinds = @ptrCast(api.library.find_symbol(library, "core_get_keybinds")),
        .set_system = @ptrCast(api.library.find_symbol(library, "core_set_system")),
        .set_stick_right = @ptrCast(api.library.find_symbol(library, "core_set_stick_right")),
        .get_state = @ptrCast(api.library.find_symbol(library, "core_get_state")),
        .set_state = @ptrCast(api.library.find_symbol(library, "core_set_state")),
    };
}

fn has_any_extension(path: []const u8, extensions: []const u8) bool {
    var iterator = std.mem.tokenizeAny(u8, extensions, " |,");
    while (iterator.next()) |extension| {
        if (has_extension(path, extension)) {
            return true;
        }
    }
    return false;
}

fn has_extension(path: []const u8, extension: []const u8) bool {
    if (path.len < extension.len + 1) {
        return false;
    }

    const suffix = path[path.len - extension.len ..];
    return path[path.len - extension.len - 1] == '.' and std.ascii.eqlIgnoreCase(suffix, extension);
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

fn get_core_name(path: []const u8) []const u8 {
    return get_file_stem(path);
}

fn load_system_file(core_path: []const u8, name: []const u8, set_system: *const fn ([*]const u8, usize) callconv(.c) void) bool {
    var path_buffer: [1024]u8 = undefined;
    const path = if (std.fmt.bufPrint(&path_buffer, "{s}/.config/frontend/system/{s}/{s}", .{ api.file.get_home(), get_core_name(core_path), name })) |unwrapped| unwrapped else |_| @panic("system file error");

    if (!api.file.exists(path)) {
        var message_buffer: [1200]u8 = undefined;
        const message = if (std.fmt.bufPrint(&message_buffer, "this core needs the file {s}", .{path})) |unwrapped| unwrapped else |_| "missing system file";
        api.global.print(message);
        return false;
    }

    const data = api.file.read(path);
    defer api.file.free(data);
    set_system(data.ptr, data.len);
    return true;
}

fn set_save_file(core_path: []const u8, content_path: []const u8) void {
    const home = api.file.get_home();

    var directory_buffer: [1024]u8 = undefined;
    const directories = [_][]const u8{ "/.config", "/.config/frontend", "/.config/frontend/saves" };
    for (directories) |directory| {
        if (std.fmt.bufPrint(&directory_buffer, "{s}{s}", .{ home, directory })) |path| {
            api.file.make_directory(path);
        } else |_| {
            @panic("save directory error");
        }
    }
    if (std.fmt.bufPrint(&directory_buffer, "{s}/.config/frontend/saves/{s}", .{ home, get_core_name(core_path) })) |path| {
        api.file.make_directory(path);
    } else |_| {
        @panic("save directory error");
    }
    save_file = if (std.fmt.bufPrint(&save_file_buffer, "{s}/.config/frontend/saves/{s}/{s}.save", .{ home, get_core_name(core_path), get_file_stem(content_path) })) |unwrapped| unwrapped else |_| @panic("save file error");
}
