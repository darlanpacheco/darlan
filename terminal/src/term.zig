const std = @import("std");
const c = @import("c");
const images = @import("images.zig");
const colors = @import("palette.zig");

pub const Cell = struct {
    cp: u21 = ' ',
    fg: u32 = default_color,
    bg: u32 = default_color,
    attrs: Attrs = .{},
};
pub const Attrs = packed struct(u8) {
    bold: bool = false,
    italic: bool = false,
    underline: bool = false,
    inverse: bool = false,
    dim: bool = false,
    strike: bool = false,
    wide: bool = false,
    spacer: bool = false,
};

pub const default_color: u32 = 0;
pub fn indexed(n: u32) u32 {
    return 0x0200_0000 | n;
}
pub fn rgb(value: u32) u32 {
    return 0x0100_0000 | value;
}

const Cursor = struct {
    x: usize = 0,
    y: usize = 0,
    pen: Cell = .{},
    wrap_pending: bool = false,
    graphics: [2]bool = .{ false, false },
    charset: u1 = 0,
};

pub const Screen = struct {
    lines: [][]Cell = &.{},
    cursor: Cursor = .{},
    saved: Cursor = .{},
    top: usize = 0,
    bottom: usize = 0,
};

pub const Mouse = enum { off, click, drag, motion };

const State = enum { ground, escape, escape_intermediate, csi, string, string_escape };
const max_scrollback = 10_000;
const max_string = 32 * 1024 * 1024;

pub const Term = struct {
    gpa: std.mem.Allocator,
    cols: usize,
    rows: usize,
    cell_w: usize = 8,
    cell_h: usize = 16,
    primary: Screen = .{},
    alternate: Screen = .{},
    on_alternate: bool = false,
    history: std.ArrayList([]Cell) = .empty,
    scrolled: u64 = 0,
    images: images.Store,
    reply: std.ArrayList(u8) = .empty,
    title: std.ArrayList(u8) = .empty,
    title_changed: bool = false,
    palette: [256]?u32 = @splat(null),

    autowrap: bool = true,
    cursor_visible: bool = true,
    app_cursor: bool = false,
    bracketed_paste: bool = false,
    mouse: Mouse = .off,
    mouse_sgr: bool = false,

    state: State = .ground,
    params: [16]u32 = @splat(0),
    colon: [16]bool = @splat(false),
    param_count: usize = 0,
    private: u8 = 0,
    intermediate: u8 = 0,
    string_kind: u8 = 0,
    string: std.ArrayList(u8) = .empty,
    utf8: u21 = 0,
    utf8_left: u3 = 0,

    pub fn init(gpa: std.mem.Allocator, cols: usize, rows: usize) !Term {
        var term: Term = .{ .gpa = gpa, .cols = cols, .rows = rows, .images = .{ .gpa = gpa } };
        term.primary = try term.newScreen(cols, rows);
        term.alternate = try term.newScreen(cols, rows);
        return term;
    }

    pub fn deinit(t: *Term) void {
        for ([_]*Screen{ &t.primary, &t.alternate }) |s| {
            for (s.lines) |line| t.gpa.free(line);
            t.gpa.free(s.lines);
        }
        for (t.history.items) |line| t.gpa.free(line);
        t.history.deinit(t.gpa);
        t.images.deinit();
        t.reply.deinit(t.gpa);
        t.title.deinit(t.gpa);
        t.string.deinit(t.gpa);
    }

    fn newLine(t: *Term, cols: usize, fill: Cell) ![]Cell {
        const line = try t.gpa.alloc(Cell, cols);
        @memset(line, fill);
        return line;
    }

    fn newScreen(t: *Term, cols: usize, rows: usize) !Screen {
        const lines = try t.gpa.alloc([]Cell, rows);
        for (lines) |*line| line.* = try t.newLine(cols, .{});
        return .{ .lines = lines, .bottom = rows - 1 };
    }

    pub fn screen(t: *Term) *Screen {
        return if (t.on_alternate) &t.alternate else &t.primary;
    }

    pub fn viewLine(t: *Term, row: usize, back: usize) []const Cell {
        if (t.on_alternate) return t.alternate.lines[row];
        const index = t.history.items.len - back + row;
        if (index < t.history.items.len) return t.history.items[index];
        return t.primary.lines[index - t.history.items.len];
    }

    pub fn resize(t: *Term, cols: usize, rows: usize) !void {
        if (cols == t.cols and rows == t.rows) return;
        for ([_]*Screen{ &t.primary, &t.alternate }, 0..) |s, which| {
            const lines = try t.gpa.alloc([]Cell, rows);
            const drop = if (s.cursor.y >= rows) s.cursor.y - rows + 1 else 0;
            for (lines, 0..) |*line, y| {
                line.* = try t.newLine(cols, .{});
                if (y + drop < s.lines.len) {
                    const old = s.lines[y + drop];
                    const n = @min(cols, old.len);
                    @memcpy(line.*[0..n], old[0..n]);
                }
            }
            for (s.lines, 0..) |old, y| {
                if (which == 0 and y < drop) try t.pushHistory(old) else t.gpa.free(old);
            }
            t.gpa.free(s.lines);
            s.lines = lines;
            s.cursor.y -= drop;
            s.cursor.x = @min(s.cursor.x, cols - 1);
            s.cursor.wrap_pending = false;
            s.saved.x = @min(s.saved.x, cols - 1);
            s.saved.y = @min(s.saved.y, rows - 1);
            s.top = 0;
            s.bottom = rows - 1;
        }
        for (t.history.items) |*line| {
            if (line.len == cols) continue;
            const old = line.len;
            line.* = try t.gpa.realloc(line.*, cols);
            if (cols > old) @memset(line.*[old..], .{});
        }
        t.cols = cols;
        t.rows = rows;
    }

    fn pushHistory(t: *Term, line: []Cell) !void {
        try t.history.append(t.gpa, line);
        t.scrolled += 1;
        if (t.history.items.len > max_scrollback) {
            t.gpa.free(t.history.orderedRemove(0));
            t.images.forgetBefore(t.scrolled - max_scrollback);
        }
    }

    fn blank(t: *Term) Cell {
        return .{ .bg = t.screen().cursor.pen.bg };
    }

    pub fn scrollUp(t: *Term, count: usize) !void {
        const s = t.screen();
        const height = s.bottom - s.top + 1;
        const keep = !t.on_alternate and s.top == 0;
        var i: usize = 0;
        while (i < @min(count, height)) : (i += 1) {
            const first = s.lines[s.top];
            std.mem.copyForwards([]Cell, s.lines[s.top..s.bottom], s.lines[s.top + 1 .. s.bottom + 1]);
            if (keep) {
                s.lines[s.bottom] = try t.newLine(t.cols, t.blank());
                try t.pushHistory(first);
            } else {
                @memset(first, t.blank());
                s.lines[s.bottom] = first;
                t.images.scroll(t.on_alternate, t.base() + s.top, t.base() + s.bottom, -1);
            }
        }
    }

    fn scrollDown(t: *Term, count: usize) void {
        const s = t.screen();
        const height = s.bottom - s.top + 1;
        var i: usize = 0;
        while (i < @min(count, height)) : (i += 1) {
            const last = s.lines[s.bottom];
            std.mem.copyBackwards([]Cell, s.lines[s.top + 1 .. s.bottom + 1], s.lines[s.top..s.bottom]);
            @memset(last, t.blank());
            s.lines[s.top] = last;
            t.images.scroll(t.on_alternate, t.base() + s.top, t.base() + s.bottom, 1);
        }
    }

    pub fn base(t: *Term) u64 {
        return if (t.on_alternate) 0 else t.scrolled;
    }

    pub fn lineFeed(t: *Term) !void {
        const s = t.screen();
        s.cursor.wrap_pending = false;
        if (s.cursor.y == s.bottom) try t.scrollUp(1) else if (s.cursor.y + 1 < t.rows) s.cursor.y += 1;
    }

    fn reverseLineFeed(t: *Term) void {
        const s = t.screen();
        if (s.cursor.y == s.top) t.scrollDown(1) else if (s.cursor.y > 0) s.cursor.y -= 1;
    }

    fn put(t: *Term, cp_in: u21) !void {
        const s = t.screen();
        var cp = cp_in;
        if (s.cursor.graphics[s.cursor.charset] and cp >= 0x60 and cp <= 0x7e) {
            const table = [_]u21{ '◆', '▒', '␉', '␌', '␍', '␊', '°', '±', '␤', '␋', '┘', '┐', '┌', '└', '┼', '⎺', '⎻', '─', '⎼', '⎽', '├', '┤', '┴', '┬', '│', '≤', '≥', 'π', '≠', '£', '·' };
            cp = table[cp - 0x60];
        }
        const width: usize = if (cp < 0x300) 1 else blk: {
            const w = c.wcwidth(@intCast(cp));
            break :blk if (w < 0) 1 else @intCast(w);
        };
        if (width == 0) return;
        if (s.cursor.wrap_pending or s.cursor.x + width > t.cols) {
            if (t.autowrap) {
                s.cursor.x = 0;
                try t.lineFeed();
            } else s.cursor.x = t.cols - width;
            s.cursor.wrap_pending = false;
        }
        const line = s.lines[s.cursor.y];
        t.breakWide(line, s.cursor.x);
        if (width == 2) t.breakWide(line, s.cursor.x + 1);
        var cell = s.cursor.pen;
        cell.cp = cp;
        cell.attrs.wide = width == 2;
        line[s.cursor.x] = cell;
        if (width == 2) {
            cell.cp = ' ';
            cell.attrs.wide = false;
            cell.attrs.spacer = true;
            line[s.cursor.x + 1] = cell;
        }
        if (s.cursor.x + width >= t.cols) {
            s.cursor.x = t.cols - 1;
            s.cursor.wrap_pending = true;
        } else s.cursor.x += width;
    }

    fn breakWide(t: *Term, line: []Cell, x: usize) void {
        if (line[x].attrs.spacer and x > 0) line[x - 1] = .{ .bg = line[x - 1].bg };
        if (line[x].attrs.wide and x + 1 < t.cols) line[x + 1] = .{ .bg = line[x + 1].bg };
    }

    fn erase(t: *Term, y: usize, from: usize, to: usize) void {
        const line = t.screen().lines[y];
        @memset(line[from..@min(to, t.cols)], t.blank());
    }

    fn respond(t: *Term, comptime format: []const u8, args: anytype) !void {
        try t.reply.print(t.gpa, format, args);
    }

    pub fn feed(t: *Term, bytes: []const u8) !void {
        for (bytes) |byte| try t.step(byte);
    }

    fn step(t: *Term, byte: u8) !void {
        if (t.state == .string) {
            switch (byte) {
                0x07 => try t.finishString(),
                0x1b => t.state = .string_escape,
                0x18, 0x1a => t.state = .ground,
                else => if (t.string.items.len < max_string) try t.string.append(t.gpa, byte),
            }
            return;
        }
        if (t.state == .string_escape) {
            if (byte == '\\') return t.finishString();
            t.state = .escape;
            t.intermediate = 0;
            return t.step(byte);
        }
        if (byte < 0x20 or byte == 0x7f) return t.control(byte);
        switch (t.state) {
            .ground => try t.text(byte),
            .escape, .escape_intermediate => try t.escape(byte),
            .csi => try t.csi(byte),
            .string, .string_escape => unreachable,
        }
    }

    fn text(t: *Term, byte: u8) !void {
        if (t.utf8_left > 0) {
            if (byte & 0xc0 == 0x80) {
                t.utf8 = (t.utf8 << 6) | (byte & 0x3f);
                t.utf8_left -= 1;
                if (t.utf8_left == 0) try t.put(t.utf8);
                return;
            }
            t.utf8_left = 0;
            try t.put(0xfffd);
        }
        if (byte < 0x80) return t.put(byte);
        if (byte & 0xe0 == 0xc0) {
            t.utf8 = byte & 0x1f;
            t.utf8_left = 1;
        } else if (byte & 0xf0 == 0xe0) {
            t.utf8 = byte & 0x0f;
            t.utf8_left = 2;
        } else if (byte & 0xf8 == 0xf0) {
            t.utf8 = byte & 0x07;
            t.utf8_left = 3;
        } else try t.put(0xfffd);
    }

    fn control(t: *Term, byte: u8) !void {
        const s = t.screen();
        switch (byte) {
            0x08 => {
                s.cursor.x -|= 1;
                s.cursor.wrap_pending = false;
            },
            0x09 => s.cursor.x = @min(t.cols - 1, (s.cursor.x / 8 + 1) * 8),
            0x0a, 0x0b, 0x0c => try t.lineFeed(),
            0x0d => {
                s.cursor.x = 0;
                s.cursor.wrap_pending = false;
            },
            0x0e => s.cursor.charset = 1,
            0x0f => s.cursor.charset = 0,
            0x18, 0x1a => t.state = .ground,
            0x1b => {
                t.state = .escape;
                t.intermediate = 0;
                t.utf8_left = 0;
            },
            else => {},
        }
    }

    fn escape(t: *Term, byte: u8) !void {
        const s = t.screen();
        if (byte >= 0x20 and byte <= 0x2f) {
            t.intermediate = byte;
            t.state = .escape_intermediate;
            return;
        }
        const intermediate = t.intermediate;
        t.state = .ground;
        if (intermediate == '(' or intermediate == ')') {
            s.cursor.graphics[@intFromBool(intermediate == ')')] = byte == '0';
            return;
        }
        if (intermediate != 0) return;
        switch (byte) {
            '[' => {
                t.state = .csi;
                t.params = @splat(0);
                t.colon = @splat(false);
                t.param_count = 0;
                t.private = 0;
                t.intermediate = 0;
            },
            ']', '_', 'P', '^', 'X' => {
                t.state = .string;
                t.string_kind = byte;
                t.string.clearRetainingCapacity();
            },
            '7' => s.saved = s.cursor,
            '8' => s.cursor = s.saved,
            'D' => try t.lineFeed(),
            'E' => {
                s.cursor.x = 0;
                try t.lineFeed();
            },
            'M' => t.reverseLineFeed(),
            'c' => try t.reset(),
            else => {},
        }
    }

    fn reset(t: *Term) !void {
        t.on_alternate = false;
        for ([_]*Screen{ &t.primary, &t.alternate }) |s| {
            for (s.lines) |line| @memset(line, .{});
            s.cursor = .{};
            s.saved = .{};
            s.top = 0;
            s.bottom = t.rows - 1;
        }
        t.images.clear();
        t.palette = @splat(null);
        t.autowrap = true;
        t.cursor_visible = true;
        t.app_cursor = false;
        t.bracketed_paste = false;
        t.mouse = .off;
        t.mouse_sgr = false;
    }

    fn csi(t: *Term, byte: u8) !void {
        switch (byte) {
            '0'...'9' => {
                if (t.param_count == 0) t.param_count = 1;
                const p = &t.params[t.param_count - 1];
                p.* = @min(p.* *| 10 +| (byte - '0'), 65535);
            },
            ';', ':' => {
                if (t.param_count == 0) t.param_count = 1;
                if (t.param_count < t.params.len) {
                    t.colon[t.param_count] = byte == ':';
                    t.param_count += 1;
                }
            },
            '<'...'?' => t.private = byte,
            0x20...0x2f => t.intermediate = byte,
            0x40...0x7e => {
                t.state = .ground;
                try t.dispatch(byte);
            },
            else => t.state = .ground,
        }
    }

    fn param(t: *Term, i: usize, fallback: u32) usize {
        return if (i < t.param_count and t.params[i] != 0) t.params[i] else fallback;
    }

    fn dispatch(t: *Term, final: u8) !void {
        const s = t.screen();
        const cur = &s.cursor;
        const n = t.param(0, 1);
        if (t.private == '?') {
            if (final == 'h' or final == 'l') {
                for (t.params[0..t.param_count]) |mode| try t.setMode(mode, final == 'h');
            } else if (final == 'p' and t.intermediate == '$') {
                try t.respond("\x1b[?{d};0$y", .{t.params[0]});
            }
            return;
        }
        if (t.private == '>') {
            if (final == 'c') try t.respond("\x1b[>0;1;0c", .{});
            return;
        }
        if (t.private != 0 or t.intermediate != 0) return;
        switch (final) {
            'A' => cur.y -|= @min(n, cur.y),
            'B', 'e' => cur.y = @min(t.rows - 1, cur.y + n),
            'C', 'a' => cur.x = @min(t.cols - 1, cur.x + n),
            'D' => cur.x -|= n,
            'E' => {
                cur.y = @min(t.rows - 1, cur.y + n);
                cur.x = 0;
            },
            'F' => {
                cur.y -|= n;
                cur.x = 0;
            },
            'G', '`' => cur.x = @min(t.cols, n) - 1,
            'd' => cur.y = @min(t.rows, n) - 1,
            'H', 'f' => {
                cur.y = @min(t.rows, n) - 1;
                cur.x = @min(t.cols, t.param(1, 1)) - 1;
            },
            'J' => switch (t.params[0]) {
                0 => {
                    t.erase(cur.y, cur.x, t.cols);
                    for (cur.y + 1..t.rows) |y| t.erase(y, 0, t.cols);
                    t.images.eraseRows(t.on_alternate, t.base() + cur.y + @intFromBool(cur.x > 0), t.base() + t.rows);
                },
                1 => {
                    for (0..cur.y) |y| t.erase(y, 0, t.cols);
                    t.erase(cur.y, 0, cur.x + 1);
                },
                2 => {
                    for (0..t.rows) |y| t.erase(y, 0, t.cols);
                    t.images.eraseRows(t.on_alternate, t.base(), t.base() + t.rows);
                },
                3 => {
                    for (t.history.items) |line| t.gpa.free(line);
                    t.history.clearRetainingCapacity();
                },
                else => {},
            },
            'K' => switch (t.params[0]) {
                0 => t.erase(cur.y, cur.x, t.cols),
                1 => t.erase(cur.y, 0, cur.x + 1),
                2 => t.erase(cur.y, 0, t.cols),
                else => {},
            },
            'L', 'M' => if (cur.y >= s.top and cur.y <= s.bottom) {
                const top = s.top;
                s.top = cur.y;
                defer s.top = top;
                if (final == 'L') {
                    t.scrollDown(n);
                } else {
                    const height = s.bottom - s.top + 1;
                    for (0..@min(n, height)) |_| {
                        const first = s.lines[s.top];
                        std.mem.copyForwards([]Cell, s.lines[s.top..s.bottom], s.lines[s.top + 1 .. s.bottom + 1]);
                        @memset(first, t.blank());
                        s.lines[s.bottom] = first;
                    }
                }
                cur.x = 0;
            },
            '@' => {
                const line = s.lines[cur.y];
                const count = @min(n, t.cols - cur.x);
                std.mem.copyBackwards(Cell, line[cur.x + count ..], line[cur.x .. t.cols - count]);
                t.erase(cur.y, cur.x, cur.x + count);
            },
            'P' => {
                const line = s.lines[cur.y];
                const count = @min(n, t.cols - cur.x);
                std.mem.copyForwards(Cell, line[cur.x .. t.cols - count], line[cur.x + count ..]);
                t.erase(cur.y, t.cols - count, t.cols);
            },
            'X' => t.erase(cur.y, cur.x, cur.x + n),
            'S' => try t.scrollUp(n),
            'T' => t.scrollDown(n),
            'b' => if (cur.x > 0) {
                const previous = s.lines[cur.y][if (cur.wrap_pending) cur.x else cur.x - 1].cp;
                for (0..@min(n, t.cols * t.rows)) |_| try t.put(previous);
            },
            'r' => {
                const top = t.param(0, 1) - 1;
                const bottom = @min(t.rows, t.param(1, @intCast(t.rows))) - 1;
                if (top < bottom) {
                    s.top = top;
                    s.bottom = bottom;
                    cur.x = 0;
                    cur.y = 0;
                }
            },
            's' => s.saved = cur.*,
            'u' => cur.* = s.saved,
            'm' => t.sgr(),
            'n' => switch (t.params[0]) {
                5 => try t.respond("\x1b[0n", .{}),
                6 => try t.respond("\x1b[{d};{d}R", .{ cur.y + 1, cur.x + 1 }),
                else => {},
            },
            'c' => try t.respond("\x1b[?62;22c", .{}),
            't' => switch (t.params[0]) {
                14 => try t.respond("\x1b[4;{d};{d}t", .{ t.rows * t.cell_h, t.cols * t.cell_w }),
                16 => try t.respond("\x1b[6;{d};{d}t", .{ t.cell_h, t.cell_w }),
                18 => try t.respond("\x1b[8;{d};{d}t", .{ t.rows, t.cols }),
                else => {},
            },
            else => {},
        }
        if (final != 'm' and final != 'b') cur.wrap_pending = false;
    }

    fn setMode(t: *Term, mode: u32, on: bool) !void {
        switch (mode) {
            1 => t.app_cursor = on,
            7 => t.autowrap = on,
            25 => t.cursor_visible = on,
            1000 => t.mouse = if (on) .click else .off,
            1002 => t.mouse = if (on) .drag else .off,
            1003 => t.mouse = if (on) .motion else .off,
            1006 => t.mouse_sgr = on,
            2004 => t.bracketed_paste = on,
            47, 1047, 1049 => {
                if (on == t.on_alternate) return;
                if (mode == 1049 and on) t.primary.saved = t.primary.cursor;
                t.on_alternate = on;
                if (on) {
                    for (t.alternate.lines) |line| @memset(line, .{});
                    t.alternate.cursor = t.primary.cursor;
                    t.alternate.top = 0;
                    t.alternate.bottom = t.rows - 1;
                    t.images.eraseRows(true, 0, std.math.maxInt(u64));
                } else if (mode == 1049) t.primary.cursor = t.primary.saved;
            },
            else => {},
        }
    }

    fn sgr(t: *Term) void {
        const pen = &t.screen().cursor.pen;
        const count = @max(t.param_count, 1);
        var i: usize = 0;
        while (i < count) : (i += 1) {
            const p = t.params[i];
            switch (p) {
                0 => pen.* = .{},
                1 => pen.attrs.bold = true,
                2 => pen.attrs.dim = true,
                3 => pen.attrs.italic = true,
                4 => {
                    const sub = i + 1 < count and t.colon[i + 1];
                    pen.attrs.underline = !sub or t.params[i + 1] != 0;
                    if (sub) i += 1;
                },
                7 => pen.attrs.inverse = true,
                9 => pen.attrs.strike = true,
                22 => {
                    pen.attrs.bold = false;
                    pen.attrs.dim = false;
                },
                23 => pen.attrs.italic = false,
                24 => pen.attrs.underline = false,
                27 => pen.attrs.inverse = false,
                29 => pen.attrs.strike = false,
                30...37 => pen.fg = indexed(p - 30),
                39 => pen.fg = default_color,
                40...47 => pen.bg = indexed(p - 40),
                49 => pen.bg = default_color,
                90...97 => pen.fg = indexed(p - 90 + 8),
                100...107 => pen.bg = indexed(p - 100 + 8),
                38, 48, 58 => {
                    var color: ?u32 = null;
                    if (i + 2 < count and t.params[i + 1] == 5) {
                        color = indexed(t.params[i + 2] & 255);
                        i += 2;
                    } else if (i + 4 < count and t.params[i + 1] == 2) {
                        var at = i + 2;
                        if (t.colon[i + 1] and i + 5 < count and t.colon[i + 5]) at += 1;
                        color = rgb((t.params[at] & 255) << 16 | (t.params[at + 1] & 255) << 8 | (t.params[at + 2] & 255));
                        i = at + 2;
                    } else break;
                    if (p == 38) pen.fg = color.? else if (p == 48) pen.bg = color.?;
                },
                else => {},
            }
        }
    }

    fn reportColor(t: *Term, code: u8, color: u32) !void {
        const r = color >> 16 & 255;
        const g = color >> 8 & 255;
        const b = color & 255;
        try t.respond("\x1b]{d};rgb:{x:0>2}{x:0>2}/{x:0>2}{x:0>2}/{x:0>2}{x:0>2}\x1b\\", .{ code, r, r, g, g, b, b });
    }

    fn setColors(t: *Term, value: []const u8) void {
        var parts = std.mem.splitScalar(u8, value, ';');
        while (parts.next()) |index| {
            const color = parseColor(parts.next() orelse return) orelse continue;
            t.palette[std.fmt.parseInt(u8, index, 10) catch continue] = color;
        }
    }

    fn resetColors(t: *Term, value: []const u8) void {
        var parts = std.mem.splitScalar(u8, value, ';');
        while (parts.next()) |index| t.palette[std.fmt.parseInt(u8, index, 10) catch continue] = null;
    }

    fn finishString(t: *Term) !void {
        t.state = .ground;
        const data = t.string.items;
        switch (t.string_kind) {
            ']' => {
                if (std.mem.eql(u8, data, "104")) t.palette = @splat(null);
                const split = std.mem.indexOfScalar(u8, data, ';') orelse return;
                const command = data[0..split];
                const value = data[split + 1 ..];
                if (std.mem.eql(u8, command, "0") or std.mem.eql(u8, command, "2")) {
                    t.title.clearRetainingCapacity();
                    try t.title.appendSlice(t.gpa, value);
                    t.title_changed = true;
                } else if (std.mem.eql(u8, command, "4")) {
                    t.setColors(value);
                } else if (std.mem.eql(u8, command, "104")) {
                    t.resetColors(value);
                } else if (std.mem.eql(u8, value, "?")) {
                    if (std.mem.eql(u8, command, "10")) try t.reportColor(10, colors.text);
                    if (std.mem.eql(u8, command, "11")) try t.reportColor(11, colors.background);
                }
            },
            '_' => if (data.len > 0 and data[0] == 'G') try images.command(t, data[1..]),
            else => {},
        }
        if (t.string.capacity > 1 << 20) t.string.clearAndFree(t.gpa);
    }
};

fn parseColor(spec: []const u8) ?u32 {
    if (!std.mem.startsWith(u8, spec, "rgb:")) return null;
    var parts = std.mem.splitScalar(u8, spec[4..], '/');
    var color: u32 = 0;
    for (0..3) |_| {
        const digits = parts.next() orelse return null;
        if (digits.len == 0 or digits.len > 4) return null;
        const number = std.fmt.parseInt(u32, digits, 16) catch return null;
        const maximum = (@as(u32, 1) << @intCast(digits.len * 4)) - 1;
        color = color << 8 | number * 255 / maximum;
    }
    return color;
}

test "palette colors are set and reset" {
    var t = try Term.init(std.testing.allocator, 10, 3);
    defer t.deinit();
    try t.feed("\x1b]4;200;rgb:A4/BD/71;201;rgb:ffff/0000/0000\x1b\\");
    try std.testing.expectEqual(0xa4bd71, t.palette[200].?);
    try std.testing.expectEqual(0xff0000, t.palette[201].?);
    try t.feed("\x1b]104;200\x07");
    try std.testing.expectEqual(null, t.palette[200]);
    try t.feed("\x1b]104\x07");
    try std.testing.expectEqual(null, t.palette[201]);
}

fn testLine(t: *Term, y: usize, out: []u8) []const u8 {
    for (t.screen().lines[y], 0..) |cell, x| out[x] = @intCast(cell.cp);
    return std.mem.trimEnd(u8, out[0..t.cols], " ");
}

test "text, wrap, scroll and history" {
    var t = try Term.init(std.testing.allocator, 5, 2);
    defer t.deinit();
    var out: [8]u8 = undefined;
    try t.feed("abcdefg\r\nxy");
    try std.testing.expectEqualStrings("fg", testLine(&t, 0, &out));
    try std.testing.expectEqualStrings("xy", testLine(&t, 1, &out));
    try std.testing.expectEqual(1, t.history.items.len);
}

test "cursor moves, erase, colors and replies" {
    var t = try Term.init(std.testing.allocator, 10, 3);
    defer t.deinit();
    var out: [16]u8 = undefined;
    try t.feed("hello\x1b[1;3H\x1b[K\x1b[38;2;1;2;3mZ\x1b[38:5:9mY\x1b[6n");
    try std.testing.expectEqualStrings("heZY", testLine(&t, 0, &out));
    try std.testing.expectEqual(rgb(0x010203), t.screen().lines[0][2].fg);
    try std.testing.expectEqual(indexed(9), t.screen().lines[0][3].fg);
    try std.testing.expectEqualStrings("\x1b[1;5R", t.reply.items);
}

test "alternate screen keeps the primary one" {
    var t = try Term.init(std.testing.allocator, 10, 3);
    defer t.deinit();
    var out: [16]u8 = undefined;
    try t.feed("one\x1b[?1049h\x1b[Htwo\x1b[?1049l");
    try std.testing.expectEqualStrings("one", testLine(&t, 0, &out));
    try t.resize(4, 2);
    try std.testing.expectEqualStrings("one", testLine(&t, 0, &out));
}

test "kitty graphics: query and a raw image" {
    var t = try Term.init(std.testing.allocator, 10, 5);
    defer t.deinit();
    try t.feed("\x1b_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\");
    try std.testing.expectEqualStrings("\x1b_Gi=31;OK\x1b\\", t.reply.items);
    try t.feed("\x1b_Ga=T,f=32,s=2,v=1,m=1;/wAA/w\x1b\\\x1b_Gm=0;D/AP8=\x1b\\");
    try std.testing.expectEqual(1, t.images.placements.items.len);
    try std.testing.expectEqual(@as(u32, 2), t.images.list.items[0].width);
    try t.feed("\x1b[2J");
    try std.testing.expectEqual(0, t.images.placements.items.len);
}
