const std = @import("std");

pub fn allocate_bytes(count: usize) []u8 {
    return if (std.heap.page_allocator.alloc(u8, count)) |value| value else |_| @panic("memory error");
}

pub fn allocate_pixels(count: usize) []u32 {
    return if (std.heap.page_allocator.alloc(u32, count)) |value| value else |_| @panic("memory error");
}

pub fn allocate_floats(count: usize) []f32 {
    return if (std.heap.page_allocator.alloc(f32, count)) |value| value else |_| @panic("memory error");
}

pub fn allocate_coefficients(count: usize) []i16 {
    return if (std.heap.page_allocator.alloc(i16, count)) |value| value else |_| @panic("memory error");
}

pub fn free_bytes(data: []u8) void {
    std.heap.page_allocator.free(data);
}

pub fn free_pixels(data: []u32) void {
    std.heap.page_allocator.free(data);
}

pub fn free_floats(data: []f32) void {
    std.heap.page_allocator.free(data);
}

pub fn free_coefficients(data: []i16) void {
    std.heap.page_allocator.free(data);
}

pub fn allocate_sizes(count: usize) []usize {
    return if (std.heap.page_allocator.alloc(usize, count)) |value| value else |_| @panic("memory error");
}

pub fn free_sizes(data: []usize) void {
    std.heap.page_allocator.free(data);
}
