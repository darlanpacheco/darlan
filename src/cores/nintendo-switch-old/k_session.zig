const k = @import("k_thread.zig");
const sch = @import("k_scheduler.zig");
const results = @import("svc_results.zig");

pub const NONE: u32 = 0xFFFFFFFF;
pub const MAX_SESSIONS: usize = 64;
pub const MAX_PORTS: usize = 32;
pub const MAX_REQUESTS: usize = 64;
pub const MAX_PENDING_SESSIONS: usize = 64;
pub const SYNC_SERVER_SESSION_BASE: u32 = 512;
pub const SYNC_SERVER_PORT_BASE: u32 = 576;

pub const Request = struct {
    used: bool = false,
    thread: u32 = NONE,
    message: u64 = 0,
    size: u64 = 0,
    light: bool = false,
    data: [8]u64 = @splat(0),
    event: u32 = NONE,
};

pub const Session = struct {
    used: bool = false,
    port: u32 = NONE,
    light: bool = false,
    client_open: bool = false,
    server_open: bool = false,
    queue: [MAX_REQUESTS]u32 = @splat(NONE),
    queue_count: usize = 0,
    current: u32 = NONE,
    light_waiter: u32 = NONE,
};

pub const Port = struct {
    used: bool = false,
    light: bool = false,
    max_sessions: i32 = 0,
    num_sessions: i32 = 0,
    client_open: bool = false,
    server_open: bool = false,
    queue: [MAX_PENDING_SESSIONS]u32 = @splat(NONE),
    queue_count: usize = 0,
    name: [12]u8 = @splat(0),
    named: bool = false,
};

pub var sessions: [MAX_SESSIONS]Session = @splat(.{});
pub var ports: [MAX_PORTS]Port = @splat(.{});
pub var requests: [MAX_REQUESTS]Request = @splat(.{});

pub fn reset() void {
    sessions = @splat(.{});
    ports = @splat(.{});
    requests = @splat(.{});
}

pub fn server_session_signaled(index: u32) bool {
    const session = &sessions[index];
    if (!session.client_open) {
        return true;
    }
    return session.queue_count != 0 and session.current == NONE;
}

pub fn update_session_signal(kernel: *k.Kernel, index: u32) void {
    const object = SYNC_SERVER_SESSION_BASE + index;
    kernel.sync_objects[object].signaled = server_session_signaled(index);
    if (kernel.sync_objects[object].signaled) {
        kernel.notify_available_object(object);
    }
}

pub fn update_port_signal(kernel: *k.Kernel, index: u32) void {
    const object = SYNC_SERVER_PORT_BASE + index;
    kernel.sync_objects[object].signaled = ports[index].queue_count != 0 or !ports[index].client_open;
    if (kernel.sync_objects[object].signaled) {
        kernel.notify_available_object(object);
    }
}

pub fn request_alloc() u32 {
    for (0..MAX_REQUESTS) |i| {
        if (!requests[i].used) {
            requests[i] = .{ .used = true };
            return @intCast(i);
        }
    }
    return NONE;
}

pub fn request_free(index: u32) void {
    requests[index] = .{};
}

pub fn session_create(light: bool, port: u32) u32 {
    for (0..MAX_SESSIONS) |i| {
        if (!sessions[i].used) {
            sessions[i] = .{ .used = true, .light = light, .port = port, .client_open = true, .server_open = true };
            return @intCast(i);
        }
    }
    return NONE;
}

pub fn port_create(light: bool, max_sessions: i32) u32 {
    for (0..MAX_PORTS) |i| {
        if (!ports[i].used) {
            ports[i] = .{ .used = true, .light = light, .max_sessions = max_sessions, .client_open = true, .server_open = true };
            return @intCast(i);
        }
    }
    return NONE;
}

pub fn complete_request(kernel: *k.Kernel, request: u32, result: u32) void {
    const thread = requests[request].thread;
    const event = requests[request].event;
    if (thread != NONE) {
        kernel.end_wait(thread, result);
    }
    if (event != NONE) {
        kernel.sync_objects[k.SYNC_EVENT_BASE + event].signaled = true;
        kernel.notify_available_object(k.SYNC_EVENT_BASE + event);
    }
    request_free(request);
}

pub fn on_request(kernel: *k.Kernel, session_index: u32, request: u32) u32 {
    const session = &sessions[session_index];
    if (!session.server_open) {
        return results.SESSION_CLOSED;
    }
    if (!session.client_open) {
        return results.SESSION_CLOSED;
    }
    session.queue[session.queue_count] = request;
    session.queue_count = session.queue_count + 1;
    update_session_signal(kernel, session_index);
    return results.SUCCESS;
}

pub fn cleanup_requests(kernel: *k.Kernel, session_index: u32) void {
    const session = &sessions[session_index];
    for (0..session.queue_count) |i| {
        complete_request(kernel, session.queue[i], results.SESSION_CLOSED);
    }
    session.queue_count = 0;
    if (session.current != NONE) {
        complete_request(kernel, session.current, results.SESSION_CLOSED);
        session.current = NONE;
    }
}

pub fn close_client(kernel: *k.Kernel, session_index: u32) void {
    const session = &sessions[session_index];
    session.client_open = false;
    update_session_signal(kernel, session_index);
    if (session.port != NONE) {
        ports[session.port].num_sessions = ports[session.port].num_sessions - 1;
    }
    if (!session.server_open) {
        session.used = false;
    }
}

pub fn close_server(kernel: *k.Kernel, session_index: u32) void {
    const session = &sessions[session_index];
    session.server_open = false;
    cleanup_requests(kernel, session_index);
    kernel.sync_objects[SYNC_SERVER_SESSION_BASE + session_index] = .{};
    if (!session.client_open) {
        session.used = false;
    }
}

pub fn receive_request(kernel: *k.Kernel, session_index: u32, out_request: *u32) u32 {
    const session = &sessions[session_index];
    if (!session.client_open) {
        return results.SESSION_CLOSED;
    }
    if (session.current != NONE) {
        return results.NOT_FOUND;
    }
    if (session.queue_count == 0) {
        return results.NOT_FOUND;
    }
    const request = session.queue[0];
    for (1..session.queue_count) |i| {
        session.queue[i - 1] = session.queue[i];
    }
    session.queue_count = session.queue_count - 1;
    session.current = request;
    update_session_signal(kernel, session_index);
    out_request.* = request;
    return results.SUCCESS;
}

pub fn send_reply(kernel: *k.Kernel, session_index: u32, result: u32) u32 {
    const session = &sessions[session_index];
    if (session.current == NONE) {
        return results.INVALID_STATE;
    }
    const request = session.current;
    session.current = NONE;
    complete_request(kernel, request, result);
    update_session_signal(kernel, session_index);
    return results.SUCCESS;
}

pub fn port_create_session(kernel: *k.Kernel, port_index: u32, out_session: *u32) u32 {
    const port = &ports[port_index];
    if (!port.server_open) {
        return results.PORT_CLOSED;
    }
    if (port.num_sessions >= port.max_sessions) {
        return results.OUT_OF_SESSIONS;
    }
    if (port.queue_count >= MAX_PENDING_SESSIONS) {
        return results.OUT_OF_SESSIONS;
    }
    const session = session_create(port.light, port_index);
    if (session == NONE) {
        return results.OUT_OF_RESOURCE;
    }
    port.num_sessions = port.num_sessions + 1;
    port.queue[port.queue_count] = session;
    port.queue_count = port.queue_count + 1;
    update_port_signal(kernel, port_index);
    out_session.* = session;
    return results.SUCCESS;
}

pub fn port_accept_session(kernel: *k.Kernel, port_index: u32) u32 {
    const port = &ports[port_index];
    if (port.queue_count == 0) {
        return NONE;
    }
    const session = port.queue[0];
    for (1..port.queue_count) |i| {
        port.queue[i - 1] = port.queue[i];
    }
    port.queue_count = port.queue_count - 1;
    update_port_signal(kernel, port_index);
    return session;
}

pub fn close_server_port(kernel: *k.Kernel, port_index: u32) void {
    const port = &ports[port_index];
    port.server_open = false;
    kernel.sync_objects[SYNC_SERVER_PORT_BASE + port_index] = .{};
    if (!port.client_open) {
        port.used = false;
    }
}

pub fn close_client_port(kernel: *k.Kernel, port_index: u32) void {
    const port = &ports[port_index];
    port.client_open = false;
    update_port_signal(kernel, port_index);
    if (!port.server_open) {
        port.used = false;
    }
}
