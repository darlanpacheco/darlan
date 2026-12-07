// Port of video_core/buffer_cache/buffer_base.h: range tracking container for one host buffer.
const std = @import("std");

pub const BASE_PAGE_BITS: u6 = 16;
pub const BASE_PAGE_SIZE: u64 = 1 << BASE_PAGE_BITS;

pub const FLAG_PICKED: u32 = 1 << 0;
pub const FLAG_CACHED_WRITES: u32 = 1 << 1;
pub const FLAG_PREEMPTIVE_DOWNLOAD: u32 = 1 << 2;

pub const BufferBase = struct {
    cpu_addr_cached: u64 = 0,
    cpu_addr: u64 = 0,
    flags: u32 = 0,
    stream_score: i32 = 0,
    lru_id: usize = std.math.maxInt(usize),
    size_bytes: u64 = 0,
    write_tick: u64 = 0,

    pub fn init(cpu_addr: u64, size_bytes: u64) BufferBase {
        return .{ .cpu_addr_cached = cpu_addr, .cpu_addr = cpu_addr, .size_bytes = size_bytes };
    }

    pub fn pick(self: *BufferBase) void {
        self.flags |= FLAG_PICKED;
    }

    pub fn mark_preemptive_download(self: *BufferBase) void {
        self.flags |= FLAG_PREEMPTIVE_DOWNLOAD;
    }

    pub fn unpick(self: *BufferBase) void {
        self.flags &= ~FLAG_PICKED;
    }

    pub fn increase_stream_score(self: *BufferBase, score: i32) void {
        self.stream_score += score;
    }

    pub fn is_in_bounds(self: *const BufferBase, addr: u64, size: u64) bool {
        return addr >= self.cpu_addr and addr + size <= self.cpu_addr + self.size_bytes;
    }

    pub fn is_picked(self: *const BufferBase) bool {
        return (self.flags & FLAG_PICKED) != 0;
    }

    pub fn has_cached_writes(self: *const BufferBase) bool {
        return (self.flags & FLAG_CACHED_WRITES) != 0;
    }

    pub fn is_preemptive_download(self: *const BufferBase) bool {
        return (self.flags & FLAG_PREEMPTIVE_DOWNLOAD) != 0;
    }

    pub fn offset(self: *const BufferBase, other_cpu_addr: u64) u32 {
        return @truncate(other_cpu_addr - self.cpu_addr);
    }
};
