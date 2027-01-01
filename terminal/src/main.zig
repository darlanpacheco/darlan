const std = @import("std");
const c = @import("c");
const images = @import("images.zig");
const term_ = @import("term.zig");
const Term = term_.Term;
const Cell = term_.Cell;
const Font = @import("font.zig").Font;
const atlas_size = @import("font.zig").atlas_size;
const render = @import("render.zig");
const Quad = render.Quad;

test {
    _ = term_;
    _ = @import("gif.zig");
    _ = colors;
}

const colors = @import("palette.zig");
const background = colors.background;
const foreground = colors.text;
const padding = 0;

const Point = struct { line: u64, col: usize };

const App = struct {
    gpa: std.mem.Allocator,
    window: ?*c.GLFWwindow,
    term: Term,
    font: Font,
    renderer: render.Renderer,
    pty: c_int,
    quads: std.ArrayList(Quad) = .empty,
    batches: std.ArrayList(render.Batch) = .empty,
    out: std.ArrayList(u8) = .empty,
    dirty: bool = true,
    resized: bool = true,
    next_frame: ?u64 = null,
    back: usize = 0,
    anchor: ?Point = null,
    head: Point = .{ .line = 0, .col = 0 },
    selecting: bool = false,
    pressed: ?u8 = null,
    wheel: f64 = 0,
    swallow_char: bool = false,
    focused: bool = true,

    fn send(app: *App, bytes: []const u8) void {
        app.out.appendSlice(app.gpa, bytes) catch return;
    }

    fn flush(app: *App) void {
        while (app.out.items.len > 0) {
            const n = c.write(app.pty, app.out.items.ptr, app.out.items.len);
            if (n <= 0) return;
            app.out.replaceRangeAssumeCapacity(0, @intCast(n), &.{});
        }
    }

    fn gridSize(app: *App) struct { cols: usize, rows: usize, width: u32, height: u32 } {
        var width: c_int = 0;
        var height: c_int = 0;
        c.glfwGetFramebufferSize(app.window, &width, &height);
        const w: u32 = @intCast(@max(width, 1));
        const h: u32 = @intCast(@max(height, 1));
        return .{ .cols = @max(2, (w -| 2 * padding) / app.font.cell_w), .rows = @max(1, (h -| 2 * padding) / app.font.cell_h), .width = w, .height = h };
    }

    fn resize(app: *App) !void {
        app.resized = false;
        app.dirty = true;
        const size = app.gridSize();
        try app.term.resize(size.cols, size.rows);
        app.term.cell_w = app.font.cell_w;
        app.term.cell_h = app.font.cell_h;
        app.back = @min(app.back, app.term.history.items.len);
        var window_size: c.struct_winsize = .{
            .ws_row = @intCast(size.rows),
            .ws_col = @intCast(size.cols),
            .ws_xpixel = @intCast(@min(size.cols * app.font.cell_w, 65535)),
            .ws_ypixel = @intCast(@min(size.rows * app.font.cell_h, 65535)),
        };
        _ = c.ioctl(app.pty, c.TIOCSWINSZ, &window_size);
        try app.renderer.recreateSwapchain(size.width, size.height);
    }

    fn scrollView(app: *App, lines: i64) void {
        const limit: i64 = if (app.term.on_alternate) 0 else @intCast(app.term.history.items.len);
        const next: usize = @intCast(std.math.clamp(@as(i64, @intCast(app.back)) + lines, 0, limit));
        if (next != app.back) app.dirty = true;
        app.back = next;
    }

    fn mouseCell(app: *App) struct { col: usize, row: usize } {
        var x: f64 = 0;
        var y: f64 = 0;
        c.glfwGetCursorPos(app.window, &x, &y);
        var window_w: c_int = 1;
        var window_h: c_int = 1;
        var width: c_int = 1;
        var height: c_int = 1;
        c.glfwGetWindowSize(app.window, &window_w, &window_h);
        c.glfwGetFramebufferSize(app.window, &width, &height);
        x = x * @as(f64, @floatFromInt(width)) / @as(f64, @floatFromInt(@max(window_w, 1))) - padding;
        y = y * @as(f64, @floatFromInt(height)) / @as(f64, @floatFromInt(@max(window_h, 1))) - padding;
        const col: usize = @intFromFloat(std.math.clamp(x / @as(f64, @floatFromInt(app.font.cell_w)), 0, 100000));
        const row: usize = @intFromFloat(std.math.clamp(y / @as(f64, @floatFromInt(app.font.cell_h)), 0, 100000));
        return .{ .col = @min(col, app.term.cols - 1), .row = @min(row, app.term.rows - 1) };
    }

    fn report(app: *App, button: u8, press: bool) void {
        const at = app.mouseCell();
        var buffer: [48]u8 = undefined;
        if (app.term.mouse_sgr) {
            app.send(std.fmt.bufPrint(&buffer, "\x1b[<{d};{d};{d}{c}", .{ button, at.col + 1, at.row + 1, @as(u8, if (press) 'M' else 'm') }) catch return);
        } else if (at.col < 223 and at.row < 223) {
            app.send(&.{ 0x1b, '[', 'M', 32 + (if (press) button else 3), @intCast(33 + at.col), @intCast(33 + at.row) });
        }
    }

    fn selection(app: *App) ?[2]Point {
        const a = app.anchor orelse return null;
        const b = app.head;
        if (a.line == b.line and a.col == b.col) return null;
        return if (a.line < b.line or (a.line == b.line and a.col < b.col)) .{ a, b } else .{ b, a };
    }

    fn viewTop(app: *App) u64 {
        return app.term.base() - @as(u64, if (app.term.on_alternate) 0 else app.back);
    }

    fn copy(app: *App) !void {
        const range = app.selection() orelse return;
        var text: std.ArrayList(u8) = .empty;
        defer text.deinit(app.gpa);
        const top = app.viewTop();
        var line = range[0].line;
        while (line <= range[1].line) : (line += 1) {
            const row = @as(i64, @intCast(line)) - @as(i64, @intCast(top));
            const index = row + @as(i64, @intCast(app.term.history.items.len)) - @as(i64, @intCast(app.back));
            const cells: []const Cell = if (app.term.on_alternate) blk: {
                if (row < 0 or row >= app.term.rows) continue;
                break :blk app.term.alternate.lines[@intCast(row)];
            } else blk: {
                if (index < 0 or index >= app.term.history.items.len + app.term.rows) continue;
                const i: usize = @intCast(index);
                break :blk if (i < app.term.history.items.len) app.term.history.items[i] else app.term.primary.lines[i - app.term.history.items.len];
            };
            const from = if (line == range[0].line) range[0].col else 0;
            const to = if (line == range[1].line) range[1].col + 1 else cells.len;
            const start = text.items.len;
            for (cells[@min(from, cells.len)..@min(to, cells.len)]) |cell| {
                if (cell.attrs.spacer) continue;
                var encoded: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(cell.cp, &encoded) catch continue;
                try text.appendSlice(app.gpa, encoded[0..n]);
            }
            while (text.items.len > start and text.items[text.items.len - 1] == ' ') _ = text.pop();
            if (line != range[1].line) try text.append(app.gpa, '\n');
        }
        try text.append(app.gpa, 0);
        c.glfwSetClipboardString(app.window, text.items.ptr);
    }

    fn paste(app: *App) void {
        const clipboard = c.glfwGetClipboardString(app.window) orelse return;
        if (app.term.bracketed_paste) app.send("\x1b[200~");
        for (std.mem.span(clipboard)) |byte| {
            if (byte == 0x1b) continue;
            app.send(&.{if (byte == '\n') '\r' else byte});
        }
        if (app.term.bracketed_paste) app.send("\x1b[201~");
    }

    fn color(app: *App, value: u32, fallback: u32, bold: bool) u32 {
        if (value == term_.default_color) return fallback;
        if (value >> 24 == 1) return value & 0xffffff;
        var n = value & 255;
        if (bold and n < 8) n += 8;
        if (app.term.palette[n]) |chosen| return chosen;
        if (n < 16) return colors.ansi[n];
        if (n >= 232) {
            const gray = 8 + (n - 232) * 10;
            return gray << 16 | gray << 8 | gray;
        }
        const levels = [_]u32{ 0, 95, 135, 175, 215, 255 };
        const cube = n - 16;
        return levels[cube / 36] << 16 | levels[cube / 6 % 6] << 8 | levels[cube % 6];
    }

    fn quad(app: *App, x: f32, y: f32, w: f32, h: f32, source: [4]f32, rgb: u32) !void {
        const packed_color = 0xff000000 | (rgb & 0xff) << 16 | (rgb & 0xff00) | (rgb >> 16);
        try app.quads.append(app.gpa, .{ .destination = .{ x, y, w, h }, .source = source, .color = packed_color });
        app.batches.items[app.batches.items.len - 1].count += 1;
    }

    fn rect(app: *App, x: f32, y: f32, w: f32, h: f32, rgb: u32) !void {
        const texel = 1.0 / @as(f32, atlas_size);
        try app.quad(x, y, w, h, .{ texel, texel, 0, 0 }, rgb);
    }

    fn batch(app: *App, texture: u64) !void {
        try app.batches.append(app.gpa, .{ .texture = texture, .first = @intCast(app.quads.items.len), .count = 0 });
    }

    fn pictures(app: *App, below: bool) !void {
        const t = &app.term;
        const top: i64 = @intCast(app.viewTop());
        for (t.images.placements.items) |p| {
            if (p.alternate != t.on_alternate or (p.z < 0) != below) continue;
            const row = @as(i64, @intCast(p.line)) - top;
            if (row >= @as(i64, @intCast(t.rows)) or row + p.rows <= 0) continue;
            const image = t.images.find(p.image) orelse continue;
            const now = images.milliseconds();
            if (!try app.renderer.useImage(image)) continue;
            if (image.delays.len > 1) {
                const change = now + image.frameAt(now).remaining;
                app.next_frame = if (app.next_frame) |other| @min(other, change) else change;
            }
            try app.batch(image.serial);
            const x: f32 = @floatFromInt(padding + @as(i64, p.col * app.font.cell_w) + p.offset_x);
            const y: f32 = @floatFromInt(padding + row * app.font.cell_h + p.offset_y);
            const iw: f32 = @floatFromInt(image.width);
            const ih: f32 = @floatFromInt(image.height);
            const source = [4]f32{
                @as(f32, @floatFromInt(p.source[0])) / iw,
                @as(f32, @floatFromInt(p.source[1])) / ih,
                @as(f32, @floatFromInt(p.source[2])) / iw,
                @as(f32, @floatFromInt(p.source[3])) / ih,
            };
            try app.quad(x, y, @floatFromInt(p.width), @floatFromInt(p.height), source, 0xffffff);
        }
    }

    fn build(app: *App) !void {
        app.next_frame = null;
        app.quads.clearRetainingCapacity();
        app.batches.clearRetainingCapacity();
        const t = &app.term;
        const cw: f32 = @floatFromInt(app.font.cell_w);
        const ch: f32 = @floatFromInt(app.font.cell_h);
        const cursor = t.screen().cursor;
        const show_cursor = t.cursor_visible and app.back == 0;
        const range = app.selection();
        const top = app.viewTop();

        try app.batch(0);
        for (0..t.rows) |row| {
            const line = t.viewLine(row, if (t.on_alternate) 0 else app.back);
            const absolute = top + row;
            for (line, 0..) |cell, col| {
                var fg = colors.nearest(app.color(cell.fg, foreground, cell.attrs.bold));
                var bg = colors.behind(app.color(cell.bg, background, false));
                if (cell.attrs.inverse) std.mem.swap(u32, &fg, &bg);
                if (range) |r| {
                    const after = absolute > r[0].line or (absolute == r[0].line and col >= r[0].col);
                    const before = absolute < r[1].line or (absolute == r[1].line and col <= r[1].col);
                    if (after and before) {
                        bg = foreground;
                    }
                }
                const x = padding + cw * @as(f32, @floatFromInt(col));
                const y = padding + ch * @as(f32, @floatFromInt(row));
                if (show_cursor and row == cursor.y and col == cursor.x) {
                    if (app.focused) bg = foreground else {
                        try app.rect(x, y, cw, 1, foreground);
                        try app.rect(x, y + ch - 1, cw, 1, foreground);
                        try app.rect(x, y, 1, ch, foreground);
                        try app.rect(x + cw - 1, y, 1, ch, foreground);
                    }
                }
                if (bg != background) try app.rect(x, y, cw, ch, bg);
            }
        }
        try app.pictures(true);
        try app.batch(0);
        for (0..t.rows) |row| {
            const line = t.viewLine(row, if (t.on_alternate) 0 else app.back);
            for (line, 0..) |cell, col| {
                var fg = colors.nearest(app.color(cell.fg, foreground, cell.attrs.bold));
                var bg = colors.behind(app.color(cell.bg, background, false));
                if (cell.attrs.inverse) std.mem.swap(u32, &fg, &bg);
                if (range) |r| {
                    const absolute = top + row;
                    const after = absolute > r[0].line or (absolute == r[0].line and col >= r[0].col);
                    const before = absolute < r[1].line or (absolute == r[1].line and col <= r[1].col);
                    if (after and before) bg = foreground;
                }
                fg = colors.readable(fg, bg);
                if (show_cursor and app.focused and row == cursor.y and col == cursor.x) fg = background;
                const x = padding + cw * @as(f32, @floatFromInt(col));
                const y = padding + ch * @as(f32, @floatFromInt(row));
                const wide: f32 = if (cell.attrs.wide) 2 else 1;
                if (cell.attrs.underline) try app.rect(x, y + ch - 2, cw * wide, 1, fg);
                if (cell.attrs.strike) try app.rect(x, y + @floor(ch / 2), cw * wide, 1, fg);
                if (cell.cp == ' ' or cell.attrs.spacer) continue;
                const style: u2 = @intCast(@as(u2, @intFromBool(cell.attrs.bold)) | @as(u2, @intFromBool(cell.attrs.italic)) << 1);
                const generation = app.font.glyphs.count();
                const glyph = try app.font.glyph(cell.cp, style);
                if (app.font.glyphs.count() < generation) app.dirty = true;
                if (glyph.width == 0) continue;
                const size = @as(f32, atlas_size);
                try app.quad(
                    x + @as(f32, @floatFromInt(glyph.left)),
                    y + @as(f32, @floatFromInt(app.font.baseline + glyph.top)),
                    @floatFromInt(glyph.width),
                    @floatFromInt(glyph.height),
                    .{ @as(f32, @floatFromInt(glyph.x)) / size, @as(f32, @floatFromInt(glyph.y)) / size, @as(f32, @floatFromInt(glyph.width)) / size, @as(f32, @floatFromInt(glyph.height)) / size },
                    fg,
                );
            }
        }
        try app.pictures(false);
    }

    fn sleep(app: *App) void {
        const change = app.next_frame orelse return c.glfwWaitEvents();
        const left = change -| images.milliseconds();
        if (left > 0) c.glfwWaitEventsTimeout(@as(f64, @floatFromInt(left)) / 1000);
    }

    fn frame(app: *App) !void {
        app.dirty = false;
        try app.build();
        const bg = [3]f32{ 0x0f.0 / 255.0, 0x0f.0 / 255.0, 0x0f.0 / 255.0 };
        if (!try app.renderer.draw(&app.font, app.quads.items, app.batches.items, bg)) app.resized = true;
    }
};

fn get(window: ?*c.GLFWwindow) *App {
    return @ptrCast(@alignCast(c.glfwGetWindowUserPointer(window).?));
}

fn onChar(window: ?*c.GLFWwindow, codepoint: c_uint) callconv(.c) void {
    const app = get(window);
    if (app.swallow_char) return;
    var buffer: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(std.math.cast(u21, codepoint) orelse return, &buffer) catch return;
    app.back = 0;
    app.anchor = null;
    app.dirty = true;
    app.send(buffer[0..n]);
}

fn onKey(window: ?*c.GLFWwindow, key: c_int, scancode: c_int, action: c_int, mods: c_int) callconv(.c) void {
    const app = get(window);
    app.swallow_char = false;
    if (action == c.GLFW_RELEASE) return;
    const shift = mods & c.GLFW_MOD_SHIFT != 0;
    const ctrl = mods & c.GLFW_MOD_CONTROL != 0;
    const alt = mods & c.GLFW_MOD_ALT != 0 and c.glfwGetKey(window, c.GLFW_KEY_LEFT_ALT) == c.GLFW_PRESS;
    const name: ?[*c]const u8 = c.glfwGetKeyName(key, scancode);
    const letter: u8 = if (name) |n| (if (n != null and n[0] != 0 and n[1] == 0 and n[0] < 128) n[0] else 0) else 0;

    if (ctrl and shift and letter == 'c') return app.copy() catch {};
    if ((ctrl and shift and letter == 'v') or (shift and key == c.GLFW_KEY_INSERT)) return app.paste();
    if (shift and (key == c.GLFW_KEY_PAGE_UP or key == c.GLFW_KEY_PAGE_DOWN)) {
        const page: i64 = @intCast(app.term.rows);
        return app.scrollView(if (key == c.GLFW_KEY_PAGE_UP) page else -page);
    }
    if (ctrl and (letter == '=' or letter == '+' or letter == '-' or letter == '0' or key == c.GLFW_KEY_KP_ADD or key == c.GLFW_KEY_KP_SUBTRACT)) {
        var scale: f32 = 1;
        c.glfwGetWindowContentScale(window, &scale, null);
        const size = if (letter == '0') 14.0 * 96.0 / 72.0 * scale else if (letter == '-' or key == c.GLFW_KEY_KP_SUBTRACT) app.font.size - 1 else app.font.size + 1;
        app.font.setSize(size);
        app.resized = true;
        app.swallow_char = true;
        return;
    }

    var buffer: [16]u8 = undefined;
    const modifier: u8 = 1 + @as(u8, @intFromBool(shift)) + 2 * @as(u8, @intFromBool(alt)) + 4 * @as(u8, @intFromBool(ctrl));
    var sequence: []const u8 = "";
    const final: u8 = switch (key) {
        c.GLFW_KEY_UP => 'A',
        c.GLFW_KEY_DOWN => 'B',
        c.GLFW_KEY_RIGHT => 'C',
        c.GLFW_KEY_LEFT => 'D',
        c.GLFW_KEY_HOME => 'H',
        c.GLFW_KEY_END => 'F',
        c.GLFW_KEY_F1 => 'P',
        c.GLFW_KEY_F2 => 'Q',
        c.GLFW_KEY_F3 => 'R',
        c.GLFW_KEY_F4 => 'S',
        else => 0,
    };
    const number: u8 = switch (key) {
        c.GLFW_KEY_INSERT => 2,
        c.GLFW_KEY_DELETE => 3,
        c.GLFW_KEY_PAGE_UP => 5,
        c.GLFW_KEY_PAGE_DOWN => 6,
        c.GLFW_KEY_F5 => 15,
        c.GLFW_KEY_F6 => 17,
        c.GLFW_KEY_F7 => 18,
        c.GLFW_KEY_F8 => 19,
        c.GLFW_KEY_F9 => 20,
        c.GLFW_KEY_F10 => 21,
        c.GLFW_KEY_F11 => 23,
        c.GLFW_KEY_F12 => 24,
        else => 0,
    };
    if (final != 0) {
        const ss3 = key >= c.GLFW_KEY_F1 or app.term.app_cursor;
        sequence = if (modifier > 1)
            std.fmt.bufPrint(&buffer, "\x1b[1;{d}{c}", .{ modifier, final }) catch return
        else
            std.fmt.bufPrint(&buffer, "\x1b{c}{c}", .{ @as(u8, if (ss3) 'O' else '['), final }) catch return;
    } else if (number != 0) {
        sequence = if (modifier > 1)
            std.fmt.bufPrint(&buffer, "\x1b[{d};{d}~", .{ number, modifier }) catch return
        else
            std.fmt.bufPrint(&buffer, "\x1b[{d}~", .{number}) catch return;
    } else switch (key) {
        c.GLFW_KEY_ENTER, c.GLFW_KEY_KP_ENTER => sequence = if (alt or shift) "\x1b\r" else "\r",
        c.GLFW_KEY_BACKSPACE => sequence = if (alt) "\x1b\x7f" else if (ctrl) "\x17" else "\x7f",
        c.GLFW_KEY_TAB => sequence = if (shift) "\x1b[Z" else "\t",
        c.GLFW_KEY_ESCAPE => sequence = "\x1b",
        else => {
            var byte: ?u8 = null;
            if (ctrl) {
                if (key == c.GLFW_KEY_SPACE) byte = 0 else if (letter >= 'a' and letter <= 'z') byte = letter - 'a' + 1 else switch (letter) {
                    '[' => byte = 27,
                    '\\' => byte = 28,
                    ']' => byte = 29,
                    '/' => byte = 31,
                    else => {},
                }
            } else if (alt and letter != 0) {
                byte = if (shift) std.ascii.toUpper(letter) else letter;
            }
            const value = byte orelse return;
            var n: usize = 0;
            if (alt) {
                buffer[0] = 0x1b;
                n = 1;
            }
            buffer[n] = value;
            sequence = buffer[0 .. n + 1];
            app.swallow_char = true;
        },
    }
    app.back = 0;
    app.anchor = null;
    app.dirty = true;
    app.send(sequence);
}

fn onButton(window: ?*c.GLFWwindow, button: c_int, action: c_int, mods: c_int) callconv(.c) void {
    const app = get(window);
    const code: u8 = switch (button) {
        c.GLFW_MOUSE_BUTTON_LEFT => 0,
        c.GLFW_MOUSE_BUTTON_MIDDLE => 1,
        c.GLFW_MOUSE_BUTTON_RIGHT => 2,
        else => return,
    };
    const press = action == c.GLFW_PRESS;
    const shift = mods & c.GLFW_MOD_SHIFT != 0;
    if (app.term.mouse != .off and !shift) {
        app.pressed = if (press) code else null;
        return app.report(code, press);
    }
    if (code == 1 and press) return app.paste();
    if (code != 0) return;
    app.selecting = press;
    if (press) {
        const at = app.mouseCell();
        app.head = .{ .line = app.viewTop() + at.row, .col = at.col };
        if (!shift or app.anchor == null) app.anchor = app.head;
        app.dirty = true;
    }
}

fn onMove(window: ?*c.GLFWwindow, _: f64, _: f64) callconv(.c) void {
    const app = get(window);
    if (app.selecting) {
        const at = app.mouseCell();
        app.head = .{ .line = app.viewTop() + at.row, .col = at.col };
        app.dirty = true;
        return;
    }
    const State = struct {
        var col: usize = 0;
        var row: usize = 0;
    };
    const at = app.mouseCell();
    if (at.col == State.col and at.row == State.row) return;
    State.col = at.col;
    State.row = at.row;
    if (app.term.mouse == .motion) app.report(32 + @as(u8, app.pressed orelse 3), true);
    if (app.term.mouse == .drag) if (app.pressed) |code| app.report(32 + code, true);
}

fn onScroll(window: ?*c.GLFWwindow, _: f64, y: f64) callconv(.c) void {
    const app = get(window);
    app.wheel += y * 3;
    const lines: i64 = @intFromFloat(@trunc(app.wheel));
    app.wheel -= @floatFromInt(lines);
    if (lines == 0) return;
    const count: usize = @intCast(@min(@abs(lines), 30));
    if (app.term.mouse != .off) {
        for (0..@max(count / 3, 1)) |_| app.report(if (lines > 0) 64 else 65, true);
    } else if (app.term.on_alternate) {
        const arrow: []const u8 = if (lines > 0) (if (app.term.app_cursor) "\x1bOA" else "\x1b[A") else (if (app.term.app_cursor) "\x1bOB" else "\x1b[B");
        for (0..count) |_| app.send(arrow);
    } else app.scrollView(lines);
}

fn onFocus(window: ?*c.GLFWwindow, focused: c_int) callconv(.c) void {
    const app = get(window);
    app.focused = focused != 0;
    app.dirty = true;
}
fn onResize(window: ?*c.GLFWwindow, _: c_int, _: c_int) callconv(.c) void {
    get(window).resized = true;
}
fn onRefresh(window: ?*c.GLFWwindow) callconv(.c) void {
    get(window).dirty = true;
}

const Watcher = struct {
    fd: c_int,
    drained: c.sem_t = undefined,

    fn run(argument: ?*anyopaque) callconv(.c) ?*anyopaque {
        const watcher: *Watcher = @ptrCast(@alignCast(argument.?));
        while (true) {
            var poll: c.struct_pollfd = .{ .fd = watcher.fd, .events = c.POLLIN, .revents = 0 };
            if (c.poll(&poll, 1, -1) < 0) continue;
            c.glfwPostEmptyEvent();
            while (c.sem_wait(&watcher.drained) != 0) {}
        }
    }
};

const Child = struct {
    pid: c.pid_t = 0,
    gone: std.atomic.Value(bool) = .init(false),

    fn run(argument: ?*anyopaque) callconv(.c) ?*anyopaque {
        const child: *Child = @ptrCast(@alignCast(argument.?));
        while (c.waitpid(child.pid, null, 0) < 0 and c.__errno_location().* == c.EINTR) {}
        child.gone.store(true, .release);
        c.glfwPostEmptyEvent();
        return null;
    }
};

fn spawnShell(command: []const ?[*:0]const u8, initial: c.struct_winsize, child: *Child) !c_int {
    var master: c_int = -1;
    var size = initial;
    const pid = c.forkpty(&master, null, null, &size);
    if (pid < 0) return error.Fork;
    child.pid = pid;
    if (pid == 0) {
        _ = c.setenv("TERM", "xterm-256color", 1);
        _ = c.setenv("COLORTERM", "truecolor", 1);
        _ = c.setenv("TERM_PROGRAM", "dterm", 1);
        _ = c.unsetenv("COLUMNS");
        _ = c.unsetenv("LINES");
        _ = c.signal(c.SIGPIPE, c.SIG_DFL);
        if (command.len > 1) {
            _ = c.execvp(command[0].?, @ptrCast(@constCast(command.ptr)));
        } else {
            const shell: [*c]const u8 = c.getenv("SHELL") orelse @constCast("/bin/sh");
            _ = c.execl(shell, shell, @as(?*anyopaque, null));
        }
        c._exit(127);
    }
    _ = c.fcntl(master, c.F_SETFL, c.fcntl(master, c.F_GETFL) | c.O_NONBLOCK);
    _ = c.fcntl(master, c.F_SETFD, c.FD_CLOEXEC);
    return master;
}

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.c_allocator;
    _ = c.setlocale(c.LC_CTYPE, "");
    _ = c.signal(c.SIGPIPE, c.SIG_IGN);

    var class: [*:0]const u8 = "dterm";
    var command: std.ArrayList(?[*:0]const u8) = .empty;
    var args = init.minimal.args.iterate();
    _ = args.skip();
    var rest = false;
    while (args.next()) |arg| {
        if (rest) {
            try command.append(gpa, arg.ptr);
        } else if (std.mem.eql(u8, arg, "-e")) {
            rest = true;
        } else if (std.mem.eql(u8, arg, "--class")) {
            if (args.next()) |value| class = value.ptr;
        }
    }
    try command.append(gpa, null);

    c.glfwInitHint(c.GLFW_WAYLAND_LIBDECOR, c.GLFW_WAYLAND_DISABLE_LIBDECOR);
    if (c.glfwInit() == 0) return error.NoWindowSystem;
    defer c.glfwTerminate();
    c.glfwWindowHint(c.GLFW_CLIENT_API, c.GLFW_NO_API);
    c.glfwWindowHintString(c.GLFW_WAYLAND_APP_ID, class);
    c.glfwWindowHintString(c.GLFW_X11_CLASS_NAME, class);
    const window = c.glfwCreateWindow(900, 560, "dterm", null, null) orelse return error.NoWindow;
    var scale: f32 = 1;
    c.glfwGetWindowContentScale(window, &scale, null);

    const font = try Font.init(gpa, 14.0 * 96.0 / 72.0 * scale);
    var width: c_int = 0;
    var height: c_int = 0;
    c.glfwPollEvents();
    c.glfwGetFramebufferSize(window, &width, &height);
    const cols: usize = @max(2, @as(u32, @intCast(@max(width, 1))) / font.cell_w);
    const rows: usize = @max(1, @as(u32, @intCast(@max(height, 1))) / font.cell_h);
    var child: Child = .{};
    const pty = try spawnShell(command.items, .{
        .ws_row = @intCast(rows),
        .ws_col = @intCast(cols),
        .ws_xpixel = @intCast(cols * font.cell_w),
        .ws_ypixel = @intCast(rows * font.cell_h),
    }, &child);

    var app: App = .{
        .gpa = gpa,
        .window = window,
        .term = try Term.init(gpa, cols, rows),
        .font = font,
        .renderer = try render.Renderer.init(gpa, window),
        .pty = pty,
    };
    c.glfwSetCursor(window, c.glfwCreateStandardCursor(c.GLFW_IBEAM_CURSOR));
    c.glfwSetWindowUserPointer(window, &app);
    _ = c.glfwSetCharCallback(window, onChar);
    _ = c.glfwSetKeyCallback(window, onKey);
    _ = c.glfwSetMouseButtonCallback(window, onButton);
    _ = c.glfwSetCursorPosCallback(window, onMove);
    _ = c.glfwSetScrollCallback(window, onScroll);
    _ = c.glfwSetWindowFocusCallback(window, onFocus);
    _ = c.glfwSetFramebufferSizeCallback(window, onResize);
    _ = c.glfwSetWindowRefreshCallback(window, onRefresh);

    var watcher: Watcher = .{ .fd = pty };
    _ = c.sem_init(&watcher.drained, 0, 0);
    var thread: c.pthread_t = undefined;
    if (c.pthread_create(&thread, null, Watcher.run, &watcher) != 0) return error.Thread;

    var waiter: c.pthread_t = undefined;
    if (c.pthread_create(&waiter, null, Child.run, &child) != 0) return error.Thread;

    var buffer: [65536]u8 = undefined;
    var open = true;
    var waiting = true;
    while (open and !child.gone.load(.acquire) and c.glfwWindowShouldClose(window) == 0) {
        if (app.next_frame) |change| if (images.milliseconds() >= change) {
            app.dirty = true;
        };
        if (app.resized) try app.resize();
        if (app.dirty) try app.frame();
        if (!waiting) c.glfwPollEvents() else if (app.out.items.len > 0) c.glfwWaitEventsTimeout(0.005) else if (!app.dirty and !app.resized) app.sleep() else c.glfwPollEvents();

        var total: usize = 0;
        var drained = false;
        while (total < 1 << 20) {
            const n = c.read(pty, &buffer, buffer.len);
            if (n > 0) {
                try app.term.feed(buffer[0..@intCast(n)]);
                total += @intCast(n);
                continue;
            }
            const err = c.__errno_location().*;
            if (n < 0 and (err == c.EAGAIN or err == c.EINTR)) drained = true else open = false;
            break;
        }
        if (total > 0) {
            app.dirty = true;
            if (app.back > 0) app.back = @min(app.back, app.term.history.items.len);
        }
        if (drained) {
            var value: c_int = 0;
            _ = c.sem_getvalue(&watcher.drained, &value);
            if (value == 0 and total > 0) _ = c.sem_post(&watcher.drained);
            waiting = true;
        } else waiting = false;

        app.send(app.term.reply.items);
        app.term.reply.clearRetainingCapacity();
        app.flush();
        if (app.term.title_changed) {
            app.term.title_changed = false;
            try app.term.title.append(gpa, 0);
            c.glfwSetWindowTitle(window, app.term.title.items.ptr);
            _ = app.term.title.pop();
        }
    }
    _ = c.close(pty);
}
