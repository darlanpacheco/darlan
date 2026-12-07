// Port of ir_opt/global_memory_to_storage_buffer_pass.cpp: global memory instructions become storage buffer
// instructions on the buffer whose address is read from a constant buffer.
const std = @import("std");
const ir = @import("ir.zig");
const passes = @import("passes.zig");

const Opcode = ir.Opcode;
const Value = ir.Value;
const NONE = ir.NONE;

pub const MAX_STORAGE_BUFFERS: usize = 16;
pub const MAX_REPLACE: usize = 256;

// host_info.min_ssbo_alignment of Eden. The render aligns the host buffer base to the same value.
pub const MIN_SSBO_ALIGNMENT: u32 = 16;

pub const Descriptor = struct { cbuf_index: u32 = 0, cbuf_offset: u32 = 0, is_written: bool = false };

pub var descriptors: [MAX_STORAGE_BUFFERS]Descriptor = undefined;
pub var descriptor_count: usize = 0;
// Global memory instructions whose buffer could not be tracked (Eden falls back to real global memory).
pub var untracked: u32 = 0;

const Pending = struct { index: u32, buffer: u32 };
var pending: [MAX_REPLACE]Pending = undefined;
var pending_count: usize = 0;

fn storage_equivalent(comptime opcode: Opcode) ?Opcode {
    const name = @tagName(opcode);
    if (std.mem.startsWith(u8, name, "load_global")) {
        return @field(Opcode, "load_storage" ++ name["load_global".len..]);
    }
    if (std.mem.startsWith(u8, name, "write_global")) {
        return @field(Opcode, "write_storage" ++ name["write_global".len..]);
    }
    if (std.mem.startsWith(u8, name, "global_atomic")) {
        return @field(Opcode, "storage_atomic" ++ name["global_atomic".len..]);
    }
    return null;
}

const opcode_names = @typeInfo(Opcode).@"enum".field_names;

const to_storage: [opcode_names.len]u16 = blk: {
    @setEvalBranchQuota(1000000);
    var table: [opcode_names.len]u16 = @splat(0xFFFF);
    for (opcode_names) |name| {
        const opcode: Opcode = @field(Opcode, name);
        if (storage_equivalent(opcode)) |equivalent| {
            table[@backingInt(opcode)] = @backingInt(equivalent);
        }
    }
    break :blk table;
};

fn global_to_storage(opcode: Opcode) ?Opcode {
    const value = to_storage[@backingInt(opcode)];
    return if (value == 0xFFFF) null else @fromBackingInt(@intCast(value));
}

fn is_write(opcode: Opcode) bool {
    const name = @tagName(opcode);
    return std.mem.startsWith(u8, name, "write_global") or std.mem.startsWith(u8, name, "global_atomic");
}

fn is_load(opcode: Opcode) bool {
    return std.mem.startsWith(u8, @tagName(opcode), "load_global");
}

const LowAddress = struct { value: Value, imm_offset: i32 };

fn track_low_address(index: u32) ?LowAddress {
    const address = ir.resolve(ir.insts[index].args[0]);
    if (address.is_immediate()) {
        return null;
    }
    var address_inst = address.inst_index();
    var imm_offset: i32 = 0;
    if (ir.insts[address_inst].opcode == .i_add64) {
        const offset = ir.resolve(ir.insts[address_inst].args[1]);
        if (offset.kind != .imm_u64) {
            return null;
        }
        imm_offset = @truncate(@as(i64, @bitCast(offset.data)));
        const base = ir.resolve(ir.insts[address_inst].args[0]);
        if (base.is_immediate()) {
            return null;
        }
        address_inst = base.inst_index();
    }
    if (ir.insts[address_inst].opcode == .pack_uint2x32) {
        const vector = ir.resolve(ir.insts[address_inst].args[0]);
        if (vector.is_immediate()) {
            return null;
        }
        address_inst = vector.inst_index();
    }
    if (ir.insts[address_inst].opcode != .composite_construct_u32x2) {
        return null;
    }
    return .{ .value = ir.resolve(ir.insts[address_inst].args[0]), .imm_offset = imm_offset };
}

const Bias = struct { index: u32, begin: u32, end: u32, alignment: u32 };

const Found = struct { index: u32, offset: u32 };

fn track(value: Value, bias: ?Bias) ?Found {
    if (value.is_immediate()) {
        return null;
    }
    var queue: [256]u32 = undefined;
    var visited: [256]u32 = undefined;
    var head: usize = 0;
    var tail: usize = 0;
    var visited_count: usize = 0;
    queue[0] = value.inst_index();
    tail = 1;
    while (head < tail) {
        const current = queue[head];
        head += 1;
        const inst = &ir.insts[current];
        if (inst.opcode == .get_cbuf_u32 or inst.opcode == .get_cbuf_u32x2) {
            const index = ir.resolve(inst.args[0]);
            const offset = ir.resolve(inst.args[1]);
            if (index.kind == .imm_u32 and offset.kind == .imm_u32) {
                const alignment: u32 = if (bias) |b| b.alignment else 8;
                const found: Found = .{ .index = index.u32_bits(), .offset = offset.u32_bits() };
                const meets = if (bias) |b| found.index == b.index and found.offset >= b.begin and found.offset < b.end else true;
                if (found.offset % alignment == 0 and meets) {
                    return found;
                }
            }
        }
        var slot: usize = inst.arg_count;
        while (slot > 0) {
            slot -= 1;
            const argument = ir.resolve(inst.args[slot]);
            if (argument.is_immediate() or argument.kind != .inst) {
                continue;
            }
            const argument_index = argument.inst_index();
            var seen = false;
            for (visited[0..visited_count]) |previous| {
                if (previous == argument_index) {
                    seen = true;
                    break;
                }
            }
            if (!seen and visited_count < visited.len and tail < queue.len) {
                visited[visited_count] = argument_index;
                visited_count += 1;
                queue[tail] = argument_index;
                tail += 1;
            }
        }
    }
    return null;
}

fn find_descriptor(found: Found) ?usize {
    for (0..descriptor_count) |i| {
        if (descriptors[i].cbuf_index == found.index and descriptors[i].cbuf_offset == found.offset) {
            return i;
        }
    }
    return null;
}

fn collect(index: u32) void {
    const low = track_low_address(index) orelse {
        untracked += 1;
        return;
    };
    // NVN puts storage buffers in this range of constant buffer 0.
    const nvn: Bias = .{ .index = 0, .begin = 0x100, .end = 0x700, .alignment = 16 };
    const found = track(low.value, nvn) orelse track(low.value, null) orelse {
        untracked += 1;
        return;
    };
    var slot = find_descriptor(found);
    if (slot == null) {
        if (descriptor_count == MAX_STORAGE_BUFFERS or pending_count == MAX_REPLACE) {
            untracked += 1;
            return;
        }
        descriptors[descriptor_count] = .{ .cbuf_index = found.index, .cbuf_offset = found.offset };
        slot = descriptor_count;
        descriptor_count += 1;
    }
    if (pending_count == MAX_REPLACE) {
        untracked += 1;
        return;
    }
    if (is_write(ir.insts[index].opcode)) {
        descriptors[slot.?].is_written = true;
    }
    pending[pending_count] = .{ .index = index, .buffer = @intCast(slot.?) };
    pending_count += 1;
}

fn replace(entry: Pending) void {
    const index = entry.index;
    const block = ir.insts[index].block;
    const opcode = ir.insts[index].opcode;
    const equivalent = global_to_storage(opcode).?;
    const descriptor = descriptors[entry.buffer];
    var offset: Value = undefined;
    if (track_low_address(index)) |low| {
        offset = low.value;
        if (low.imm_offset != 0) {
            offset = ir.make(block, index, .i_add32, 0, &.{ offset, ir.imm_u32(@bitCast(low.imm_offset)) });
        }
    } else {
        offset = ir.make(block, index, .convert_u32_u64, 0, &.{ir.insts[index].args[0]});
    }
    var low_cbuf = ir.make(block, index, .get_cbuf_u32, 0, &.{ ir.imm_u32(descriptor.cbuf_index), ir.imm_u32(descriptor.cbuf_offset) });
    low_cbuf = ir.make(block, index, .bitwise_and32, 0, &.{ low_cbuf, ir.imm_u32(~(MIN_SSBO_ALIGNMENT - 1)) });
    offset = ir.make(block, index, .i_sub32, 0, &.{ offset, low_cbuf });
    const buffer = ir.imm_u32(entry.buffer);
    if (is_load(opcode)) {
        const value = ir.make(block, index, equivalent, 0, &.{ buffer, offset });
        ir.replace_uses_with(index, value);
    } else if (std.mem.startsWith(u8, @tagName(opcode), "write_global")) {
        _ = ir.make(block, index, equivalent, 0, &.{ buffer, offset, ir.insts[index].args[1] });
        ir.invalidate(index);
    } else {
        const value = ir.make(block, index, equivalent, 0, &.{ buffer, offset, ir.insts[index].args[1] });
        ir.replace_uses_with(index, value);
    }
}

pub fn run() void {
    descriptor_count = 0;
    pending_count = 0;
    untracked = 0;
    var i = passes.order_count;
    while (i > 0) {
        i -= 1;
        var index = ir.blocks[passes.order[i]].first;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == NONE) {
                break;
            }
            if (global_to_storage(ir.insts[index].opcode) != null) {
                collect(index);
            }
            index = ir.insts[index].next;
        }
    }
    for (0..pending_count) |k| {
        replace(pending[k]);
    }
}
