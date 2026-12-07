const list = @import("vc_list.zig");

pub fn DelayedDestructionRing(T: type, ticks_to_destroy: usize) type {
    return struct {
        const Self = @This();

        index: usize = 0,
        elements: [ticks_to_destroy]list.List(T) = @splat(.{}),

        pub fn tick(self: *Self) void {
            self.index = (self.index + 1) % ticks_to_destroy;
            for (0..self.elements[self.index].len) |i| {
                self.elements[self.index].items[i].destroy();
            }
            self.elements[self.index].clear();
        }

        pub fn push(self: *Self, object: T) void {
            self.elements[self.index].push(object);
        }
    };
}
