const kernel = @import("kernel.zig");
const ipc = @import("ipc.zig");
const services = @import("services.zig");
const Event = @import("service_event.zig").Event;

const Ctx = services.Ctx;

pub fn in_u8(ctx: *Ctx, offset: usize) u8 {
    return ctx.request.raw[ctx.request.param(offset)];
}

pub fn in_bool(ctx: *Ctx, offset: usize) bool {
    return in_u8(ctx, offset) != 0;
}

pub fn in_u32(ctx: *Ctx, offset: usize) u32 {
    return ctx.request.u32_at(ctx.request.param(offset));
}

pub fn in_u64(ctx: *Ctx, offset: usize) u64 {
    return ctx.request.u64_at(ctx.request.param(offset));
}

pub fn push_bool(ctx: *Ctx, value: bool) void {
    ctx.response.push32(if (value) 1 else 0);
}

pub fn out_event(ctx: *Ctx, event: *Event) void {
    const handle = event.handle();
    if (handle == 0) {
        ctx.response.result = services.R_OUT_OF_HANDLES;
        return;
    }
    ctx.response.add_copy(handle);
}

pub fn in_buffer(ctx: *Ctx) ?ipc.Descriptor {
    if (ctx.request.a_count != 0 and ctx.request.a[0].size != 0) {
        return ctx.request.a[0];
    }
    if (ctx.request.x_count != 0 and ctx.request.x[0].size != 0) {
        return ctx.request.x[0];
    }
    return null;
}

pub fn out_buffer(ctx: *Ctx) ?ipc.Descriptor {
    if (ctx.request.b_count != 0 and ctx.request.b[0].size != 0) {
        return ctx.request.b[0];
    }
    if (ctx.request.c_count != 0 and ctx.request.c[0].size != 0) {
        return ctx.request.c[0];
    }
    return null;
}

pub const InputObject = struct { service: u32, data: u32 };

pub fn input_object(ctx: *Ctx, index: usize) ?InputObject {
    if (services.is_domain_session(ctx.session_index)) {
        if (index >= ctx.request.domain_input_count) {
            return null;
        }
        const packed_object = services.domain_object(ctx.session_index, ctx.request.input_objects[index]);
        if (packed_object == 0) {
            return null;
        }
        return .{ .service = packed_object & 0xFF, .data = packed_object >> 8 };
    }
    var handle: u32 = 0;
    if (index < ctx.request.copy_count) {
        handle = ctx.request.copy_handles[index];
    } else if (index < ctx.request.move_count) {
        handle = ctx.request.move_handles[index];
    } else {
        return null;
    }
    const entry = if (kernel.handle_get(handle)) |found| found else return null;
    if (entry.kind != .session) {
        return null;
    }
    const session = &kernel.sessions[entry.index];
    return .{ .service = session.service, .data = session.object };
}


