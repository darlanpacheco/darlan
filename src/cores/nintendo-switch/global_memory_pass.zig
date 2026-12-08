const std = @import("std");
const ir = @import("ir.zig");
const passes = @import("passes.zig");

const Opcode = ir.Opcode;
const Value = ir.Value;
const NONE = ir.NONE;

pub const MAX_STORAGE_BUFFERS: usize = 16;
pub const MAX_REPLACE: usize = 256;

pub const MIN_SSBO_ALIGNMENT: u32 = 16;

pub const Descriptor = struct { cbuf_index: u32 = 0, cbuf_offset: u32 = 0, is_written: bool = false };

pub var descriptors: [MAX_STORAGE_BUFFERS]Descriptor = undefined;
pub var descriptor_count: usize = 0;
pub var untracked: u32 = 0;

const Pending = struct { index: u32, buffer: u32 };
var pending: [MAX_REPLACE]Pending = undefined;
var pending_count: usize = 0;

fn global_to_storage(opcode: Opcode) ?Opcode {
    return switch (opcode) {
        .load_global_u8 => .load_storage_u8,
        .load_global_s8 => .load_storage_s8,
        .load_global_u16 => .load_storage_u16,
        .load_global_s16 => .load_storage_s16,
        .load_global32 => .load_storage32,
        .load_global64 => .load_storage64,
        .load_global128 => .load_storage128,
        .write_global_u8 => .write_storage_u8,
        .write_global_s8 => .write_storage_s8,
        .write_global_u16 => .write_storage_u16,
        .write_global_s16 => .write_storage_s16,
        .write_global32 => .write_storage32,
        .write_global64 => .write_storage64,
        .write_global128 => .write_storage128,
        .global_atomic_i_add32 => .storage_atomic_i_add32,
        .global_atomic_s_min32 => .storage_atomic_s_min32,
        .global_atomic_u_min32 => .storage_atomic_u_min32,
        .global_atomic_s_max32 => .storage_atomic_s_max32,
        .global_atomic_u_max32 => .storage_atomic_u_max32,
        .global_atomic_inc32 => .storage_atomic_inc32,
        .global_atomic_dec32 => .storage_atomic_dec32,
        .global_atomic_and32 => .storage_atomic_and32,
        .global_atomic_or32 => .storage_atomic_or32,
        .global_atomic_xor32 => .storage_atomic_xor32,
        .global_atomic_exchange32 => .storage_atomic_exchange32,
        .global_atomic_i_add64 => .storage_atomic_i_add64,
        .global_atomic_s_min64 => .storage_atomic_s_min64,
        .global_atomic_u_min64 => .storage_atomic_u_min64,
        .global_atomic_s_max64 => .storage_atomic_s_max64,
        .global_atomic_u_max64 => .storage_atomic_u_max64,
        .global_atomic_and64 => .storage_atomic_and64,
        .global_atomic_or64 => .storage_atomic_or64,
        .global_atomic_xor64 => .storage_atomic_xor64,
        .global_atomic_exchange64 => .storage_atomic_exchange64,
        .global_atomic_i_add32x2 => .storage_atomic_i_add32x2,
        .global_atomic_s_min32x2 => .storage_atomic_s_min32x2,
        .global_atomic_u_min32x2 => .storage_atomic_u_min32x2,
        .global_atomic_s_max32x2 => .storage_atomic_s_max32x2,
        .global_atomic_u_max32x2 => .storage_atomic_u_max32x2,
        .global_atomic_and32x2 => .storage_atomic_and32x2,
        .global_atomic_or32x2 => .storage_atomic_or32x2,
        .global_atomic_xor32x2 => .storage_atomic_xor32x2,
        .global_atomic_exchange32x2 => .storage_atomic_exchange32x2,
        .global_atomic_add_f32 => .storage_atomic_add_f32,
        .global_atomic_add_f16x2 => .storage_atomic_add_f16x2,
        .global_atomic_add_f32x2 => .storage_atomic_add_f32x2,
        .global_atomic_min_f16x2 => .storage_atomic_min_f16x2,
        .global_atomic_min_f32x2 => .storage_atomic_min_f32x2,
        .global_atomic_max_f16x2 => .storage_atomic_max_f16x2,
        .global_atomic_max_f32x2 => .storage_atomic_max_f32x2,
        else => null,
    };
}

fn is_write(opcode: Opcode) bool {
    return switch (opcode) {
        .write_global_u8, .write_global_s8, .write_global_u16, .write_global_s16, .write_global32, .write_global64, .write_global128, .global_atomic_i_add32, .global_atomic_s_min32, .global_atomic_u_min32, .global_atomic_s_max32, .global_atomic_u_max32, .global_atomic_inc32, .global_atomic_dec32, .global_atomic_and32, .global_atomic_or32, .global_atomic_xor32, .global_atomic_exchange32, .global_atomic_i_add64, .global_atomic_s_min64, .global_atomic_u_min64, .global_atomic_s_max64, .global_atomic_u_max64, .global_atomic_and64, .global_atomic_or64, .global_atomic_xor64, .global_atomic_exchange64, .global_atomic_i_add32x2, .global_atomic_s_min32x2, .global_atomic_u_min32x2, .global_atomic_s_max32x2, .global_atomic_u_max32x2, .global_atomic_and32x2, .global_atomic_or32x2, .global_atomic_xor32x2, .global_atomic_exchange32x2, .global_atomic_add_f32, .global_atomic_add_f16x2, .global_atomic_add_f32x2, .global_atomic_min_f16x2, .global_atomic_min_f32x2, .global_atomic_max_f16x2, .global_atomic_max_f32x2 => true,
        else => false,
    };
}

fn is_load(opcode: Opcode) bool {
    return switch (opcode) {
        .load_global_u8, .load_global_s8, .load_global_u16, .load_global_s16, .load_global32, .load_global64, .load_global128 => true,
        else => false,
    };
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
    for (0..queue.len) |_| {
        if (head >= tail) {
            break;
        }
        const current = queue[head];
        head = head + 1;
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
        for (0..inst.arg_count) |reverse| {
            const slot: usize = inst.arg_count - 1 - reverse;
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
                visited_count = visited_count + 1;
                queue[tail] = argument_index;
                tail = tail + 1;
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
    const low = if (track_low_address(index)) |value| value else {
        untracked = untracked + 1;
        return;
    };
    const nvn: Bias = .{ .index = 0, .begin = 0x100, .end = 0x700, .alignment = 16 };
    const found = if (track(low.value, nvn)) |value| value else if (track(low.value, null)) |value| value else {
        untracked = untracked + 1;
        return;
    };
    var slot = find_descriptor(found);
    if (slot == null) {
        if (descriptor_count == MAX_STORAGE_BUFFERS or pending_count == MAX_REPLACE) {
            untracked = untracked + 1;
            return;
        }
        descriptors[descriptor_count] = .{ .cbuf_index = found.index, .cbuf_offset = found.offset };
        slot = descriptor_count;
        descriptor_count = descriptor_count + 1;
    }
    if (pending_count == MAX_REPLACE) {
        untracked = untracked + 1;
        return;
    }
    if (is_write(ir.insts[index].opcode)) {
        descriptors[slot.?].is_written = true;
    }
    pending[pending_count] = .{ .index = index, .buffer = @intCast(slot.?) };
    pending_count = pending_count + 1;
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
    for (0..passes.order_count) |reverse| {
        const i = passes.order_count - 1 - reverse;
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
