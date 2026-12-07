const kernel = @import("kernel.zig");
const krl = @import("k_resource_limit.zig");

pub const Event = struct {
    index: u32 = 0,
    created: bool = false,

    pub fn ensure(self: *Event) void {
        if (!self.created) {
            if (kernel.event_create()) |found| {
                self.index = found;
                self.created = true;
            }
        }
    }

    pub fn signal(self: *Event) void {
        self.ensure();
        if (self.created) {
            kernel.event_signal(self.index);
        }
    }

    pub fn clear(self: *Event) void {
        self.ensure();
        if (self.created) {
            kernel.event_clear(self.index);
        }
    }

    pub fn handle(self: *Event) u32 {
        self.ensure();
        if (!self.created) {
            return 0;
        }
        kernel.events[self.index].references = kernel.events[self.index].references + 1;
        return kernel.handle_add(.event, self.index);
    }

    pub fn destroy(self: *Event) void {
        if (!self.created) {
            return;
        }
        const e = &kernel.events[self.index];
        e.references = e.references - 1;
        if (e.references == 0) {
            e.used = false;
            kernel.resource_limit.release(krl.EVENT_COUNT_MAX, 1);
            kernel.kern.sync_objects[kernel.SYNC_EVENT_BASE + self.index] = .{};
        }
        self.created = false;
    }
};
