const types = @import("vc_types.zig");

pub const RenderTargets = struct {
    color_buffer_ids: [types.NUM_RT]u32 = @splat(types.NULL_ID),
    depth_buffer_id: u32 = types.NULL_ID,
    draw_buffers: [types.NUM_RT]u8 = @splat(0),
    size: types.Extent2D = .{},
    is_rescaled: bool = false,

    pub fn eql(self: *const RenderTargets, other: *const RenderTargets) bool {
        for (0..types.NUM_RT) |i| {
            if (self.color_buffer_ids[i] != other.color_buffer_ids[i] or self.draw_buffers[i] != other.draw_buffers[i]) {
                return false;
            }
        }
        return self.depth_buffer_id == other.depth_buffer_id and self.size.width == other.size.width and self.size.height == other.size.height and self.is_rescaled == other.is_rescaled;
    }

    pub fn contains(self: *const RenderTargets, elements: []const u32) bool {
        for (0..elements.len) |e| {
            for (0..types.NUM_RT) |i| {
                if (self.color_buffer_ids[i] == elements[e]) {
                    return true;
                }
            }
            if (self.depth_buffer_id == elements[e]) {
                return true;
            }
        }
        return false;
    }
};
