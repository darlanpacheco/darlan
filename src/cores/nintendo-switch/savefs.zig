const MAX_ENTRIES = 64;
const POOL_SIZE = 16 * 1024 * 1024;
const PATH_SIZE = 128;

const Entry = struct {
    used: bool = false,
    dir: bool = false,
    path: [PATH_SIZE]u8 = @splat(0),
    path_len: usize = 0,
    offset: usize = 0,
    size: usize = 0,
    capacity: usize = 0,
};

var entries: [MAX_ENTRIES]Entry = @splat(.{});
var pool: [POOL_SIZE]u8 = @splat(0);
var pool_used: usize = 0;

const R_PATH_NOT_FOUND: u32 = 0x202;
const R_PATH_EXISTS: u32 = 0x402;
const R_OUT_OF_SPACE: u32 = 0x1d02;

fn trim(path: []const u8) []const u8 {
    var length = path.len;
    if (length > 1 and path[length - 1] == '/') {
        length = length - 1;
    }
    return path[0..length];
}

fn matches(entry: *const Entry, path: []const u8) bool {
    if (!entry.used or entry.path_len != path.len) {
        return false;
    }
    for (0..path.len) |i| {
        if (entry.path[i] != path[i]) {
            return false;
        }
    }
    return true;
}

fn inside(entry: *const Entry, path: []const u8) bool {
    if (!entry.used or entry.path_len <= path.len or entry.path[path.len] != '/') {
        return false;
    }
    for (0..path.len) |i| {
        if (entry.path[i] != path[i]) {
            return false;
        }
    }
    return true;
}

pub fn find(raw: []const u8) ?usize {
    const path = trim(raw);
    for (0..MAX_ENTRIES) |i| {
        if (matches(&entries[i], path)) {
            return i;
        }
    }
    return null;
}

pub fn is_dir(index: usize) bool {
    return entries[index].dir;
}

pub fn size(index: usize) usize {
    return entries[index].size;
}

fn reserve(index: usize, wanted: usize) bool {
    const entry = &entries[index];
    if (wanted <= entry.capacity) {
        return true;
    }
    if (pool_used + wanted > POOL_SIZE) {
        return false;
    }
    for (0..entry.size) |i| {
        pool[pool_used + i] = pool[entry.offset + i];
    }
    entry.offset = pool_used;
    entry.capacity = wanted;
    pool_used = pool_used + wanted;
    return true;
}

pub fn resize(index: usize, wanted: usize) bool {
    if (!reserve(index, wanted)) {
        return false;
    }
    const entry = &entries[index];
    for (entry.size..wanted) |i| {
        pool[entry.offset + i] = 0;
    }
    entry.size = wanted;
    return true;
}

pub fn create(raw: []const u8, dir: bool, length: usize) u32 {
    const path = trim(raw);
    if (find(path) != null) {
        return R_PATH_EXISTS;
    }
    if (path.len > PATH_SIZE) {
        return R_PATH_NOT_FOUND;
    }
    for (0..MAX_ENTRIES) |i| {
        if (!entries[i].used) {
            entries[i] = .{ .used = true, .dir = dir, .path_len = path.len };
            for (0..path.len) |k| {
                entries[i].path[k] = path[k];
            }
            if (!resize(i, length)) {
                entries[i].used = false;
                return R_OUT_OF_SPACE;
            }
            return 0;
        }
    }
    return R_OUT_OF_SPACE;
}

pub fn remove(raw: []const u8, children_only: bool) u32 {
    const path = trim(raw);
    const found = find(path);
    if (found == null and !children_only) {
        return R_PATH_NOT_FOUND;
    }
    for (0..MAX_ENTRIES) |i| {
        if (inside(&entries[i], path) or (!children_only and matches(&entries[i], path))) {
            entries[i].used = false;
        }
    }
    return 0;
}

pub fn rename(raw_old: []const u8, raw_new: []const u8) u32 {
    const old = trim(raw_old);
    const new = trim(raw_new);
    if (find(old) == null) {
        return R_PATH_NOT_FOUND;
    }
    if (find(new) != null or new.len > PATH_SIZE) {
        return R_PATH_EXISTS;
    }
    for (0..MAX_ENTRIES) |i| {
        if (matches(&entries[i], old) or inside(&entries[i], old)) {
            var path: [PATH_SIZE * 2]u8 = @splat(0);
            for (0..new.len) |k| {
                path[k] = new[k];
            }
            const tail = entries[i].path_len - old.len;
            for (0..tail) |k| {
                path[new.len + k] = entries[i].path[old.len + k];
            }
            const length = new.len + tail;
            if (length > PATH_SIZE) {
                return R_OUT_OF_SPACE;
            }
            entries[i].path = @splat(0);
            for (0..length) |k| {
                entries[i].path[k] = path[k];
            }
            entries[i].path_len = length;
        }
    }
    return 0;
}

pub fn read(index: usize, offset: usize, out: []u8) usize {
    const entry = &entries[index];
    if (offset >= entry.size) {
        return 0;
    }
    const count = @min(out.len, entry.size - offset);
    for (0..count) |i| {
        out[i] = pool[entry.offset + offset + i];
    }
    return count;
}

pub fn write(index: usize, offset: usize, data: []const u8) bool {
    if (offset + data.len > entries[index].size and !resize(index, offset + data.len)) {
        return false;
    }
    const entry = &entries[index];
    for (0..data.len) |i| {
        pool[entry.offset + offset + i] = data[i];
    }
    return true;
}
