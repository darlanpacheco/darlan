const std = @import("std");

fn nextToken(tokenizer: *std.zig.Tokenizer) std.zig.Token {
    for (0..tokenizer.buffer.len + 1) |_| {
        const token = tokenizer.next();
        if (token.tag != .doc_comment and token.tag != .container_doc_comment) {
            return token;
        }
    }
    @panic("tokens error");
}

fn same(left: [:0]const u8, right: [:0]const u8) bool {
    var a = std.zig.Tokenizer.init(left);
    var b = std.zig.Tokenizer.init(right);
    for (0..left.len + 2) |_| {
        const x = nextToken(&a);
        const y = nextToken(&b);
        if (x.tag != y.tag) {
            return false;
        }
        if (!std.mem.eql(u8, left[x.loc.start..x.loc.end], right[y.loc.start..y.loc.end])) {
            return false;
        }
        if (x.tag == .eof) {
            return true;
        }
    }
    return false;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 3 or args.len % 2 == 0) {
        std.debug.print("usage: zig_tokens before.zig after.zig [before after ...]\n", .{});
        return;
    }
    const allocator = init.gpa;
    for (0..(args.len - 1) / 2) |pair| {
        const left = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[1 + pair * 2], allocator, .limited(1 << 27), .of(u8), 0);
        defer allocator.free(left);
        const right = try std.Io.Dir.cwd().readFileAllocOptions(init.io, args[2 + pair * 2], allocator, .limited(1 << 27), .of(u8), 0);
        defer allocator.free(right);
        if (same(left, right)) {
            std.debug.print("same {s}\n", .{args[1 + pair * 2]});
        } else {
            std.debug.print("differ {s}\n", .{args[1 + pair * 2]});
        }
    }
}
