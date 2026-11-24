const state = @import("state.zig");

const Cpu = state.Cpu;
const Size = state.Size;

fn shift_value(cpu: *Cpu, size: Size, kind: u32, left: bool, count: u32, value: u32) u32 {
    const mask = state.size_mask(size);
    const msb = state.size_msb(size);
    var result = value & mask;
    var carry: u32 = 0;
    var overflow: u32 = 0;
    var extend = cpu.flag_x;
    if (count == 0) {
        cpu.flag_c = 0;
        if (kind == 2) {
            cpu.flag_c = extend;
        }
        cpu.flag_v = 0;
        cpu.flag_n = @intFromBool((result & msb) != 0);
        cpu.flag_z = @intFromBool(result == 0);
        return result;
    }
    for (0..count) |_| {
        if (left) {
            carry = @intFromBool((result & msb) != 0);
            var next = (result << 1) & mask;
            if (kind == 2) {
                next = next | extend;
                extend = carry;
            } else if (kind == 3) {
                next = next | carry;
            }
            if (kind == 0 and ((next ^ result) & msb) != 0) {
                overflow = 1;
            }
            result = next;
        } else {
            carry = result & 1;
            var next = result >> 1;
            if (kind == 0) {
                next = next | (result & msb);
            } else if (kind == 2) {
                if (extend != 0) {
                    next = next | msb;
                }
                extend = carry;
            } else if (kind == 3) {
                if (carry != 0) {
                    next = next | msb;
                }
            }
            result = next;
        }
    }
    cpu.flag_c = carry;
    if (kind == 2) {
        cpu.flag_c = extend;
        cpu.flag_x = extend;
    } else if (kind != 3) {
        cpu.flag_x = carry;
    }
    cpu.flag_v = overflow;
    cpu.flag_n = @intFromBool((result & msb) != 0);
    cpu.flag_z = @intFromBool(result == 0);
    return result;
}

pub fn group_e(cpu: *Cpu, op: u32) void {
    const left = (op & 0x100) != 0;
    if (((op >> 6) & 3) == 3) {
        if ((op & 0x800) != 0) {
            state.illegal(cpu);
            return;
        }
        const operand = state.resolve(cpu, (op >> 3) & 7, op & 7, .word);
        if (operand.kind != .memory or !operand.writable) {
            state.illegal(cpu);
            return;
        }
        const value = state.load(cpu, operand, .word);
        const result = shift_value(cpu, .word, (op >> 9) & 3, left, 1, value);
        state.store(cpu, operand, .word, result);
        state.consume(cpu, 8 + operand.cycles);
        return;
    }
    var size: Size = .byte;
    if (((op >> 6) & 3) == 1) {
        size = .word;
    } else if (((op >> 6) & 3) == 2) {
        size = .long;
    }
    var count: u32 = (op >> 9) & 7;
    if ((op & 0x20) != 0) {
        count = cpu.d[count] & 63;
    } else if (count == 0) {
        count = 8;
    }
    const register = op & 7;
    const result = shift_value(cpu, size, (op >> 3) & 3, left, count, cpu.d[register]);
    state.store(cpu, .{ .kind = .data, .value = register, .cycles = 0 }, size, result);
    var cycles: i32 = 6;
    if (size == .long) {
        cycles = 8;
    }
    state.consume(cpu, cycles + @as(i32, @intCast(count * 2)));
}
