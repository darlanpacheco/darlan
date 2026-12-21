const std = @import("std");
const types = @import("types.zig");

pub const sps_maximum = 32;
pub const pps_maximum = 256;
pub const slots_maximum = 17;
pub const operations_maximum = 16;

pub const Sps = struct {
    present: bool,
    std: types.Sps,
    scaling: types.ScalingLists,
    offsets: [255]i32,
    width: u32,
    height: u32,
    coded_width: u32,
    coded_height: u32,
    full_range: bool,
    matrix: u8,
    max_frame_num: u32,
    profile: u8,
    constraint: u8,
};

pub const Pps = struct {
    present: bool,
    std: types.Pps,
    scaling: types.ScalingLists,
};

pub const Parameters = struct {
    sps: [sps_maximum]Sps,
    pps: [pps_maximum]Pps,
};

pub const Operation = struct {
    code: u32,
    a: u32,
    b: u32,
};

pub const Slice = struct {
    nal_type: u32,
    nal_ref_idc: u32,
    first_mb: u32,
    slice_type: u32,
    pps_id: u32,
    frame_num: u32,
    field_pic: bool,
    bottom_field: bool,
    idr: bool,
    idr_pic_id: u32,
    poc_lsb: u32,
    delta_poc_bottom: i32,
    delta_poc: [2]i32,
    long_term_reference: bool,
    adaptive: bool,
    operations: [operations_maximum]Operation,
    operation_count: usize,
};

const bits = @import("bits.zig");
const Reader = bits.Reader;
const unescape = bits.unescape;

fn read_scaling_list(reader: *Reader, list: []u8, index: u32, scaling: *types.ScalingLists) void {
    var last: i32 = 8;
    var next: i32 = 8;
    scaling.present_mask = scaling.present_mask | (@as(u16, 1) << @as(u4, @intCast(index)));
    for (0..list.len) |step| {
        if (next != 0) {
            const delta = reader.se();
            next = @mod(last + delta + 256, 256);
            if (step == 0 and next == 0) {
                scaling.default_mask = scaling.default_mask | (@as(u16, 1) << @as(u4, @intCast(index)));
            }
        }
        const value: i32 = if (next == 0) last else next;
        list[step] = @intCast(value);
        last = value;
    }
}

fn read_scaling_lists(reader: *Reader, count: u32, scaling: *types.ScalingLists) void {
    scaling.* = std.mem.zeroes(types.ScalingLists);
    for (0..count) |index| {
        if (reader.bit() == 1) {
            if (index < 6) {
                read_scaling_list(reader, &scaling.list4[index], @intCast(index), scaling);
            } else {
                read_scaling_list(reader, &scaling.list8[index - 6], @intCast(index), scaling);
            }
        }
    }
}

fn level_index(level: u32, profile: u32, constraint: u32) i32 {
    const table = [_]u32{ 10, 11, 12, 13, 20, 21, 22, 30, 31, 32, 40, 41, 42, 50, 51, 52, 60, 61, 62 };
    if (level == 11 and constraint & 0x10 != 0 and (profile == 66 or profile == 77 or profile == 88)) {
        return 0;
    }
    for (table, 0..) |value, index| {
        if (value == level) {
            return @intCast(index);
        }
    }
    return 18;
}

pub fn parse_sps(parameters: *Parameters, nal: []const u8) bool {
    var scratch: [4096]u8 = undefined;
    const data = unescape(nal, &scratch);
    if (data.len < 5) {
        return false;
    }
    var reader = Reader.init(data[1..]);
    const profile = reader.bits(8);
    const constraint = reader.bits(8);
    const level = reader.bits(8);
    const id = reader.ue();
    if (id >= sps_maximum) {
        return false;
    }
    const entry = &parameters.sps[id];
    entry.* = std.mem.zeroes(Sps);
    var flags: u32 = 0;
    var chroma: u32 = 1;
    var luma_depth: u32 = 0;
    var chroma_depth: u32 = 0;
    entry.scaling = std.mem.zeroes(types.ScalingLists);

    if (constraint & 0x80 != 0) {
        flags = flags | 1;
    }
    if (constraint & 0x40 != 0) {
        flags = flags | 2;
    }
    if (constraint & 0x20 != 0) {
        flags = flags | 4;
    }
    if (constraint & 0x10 != 0) {
        flags = flags | 8;
    }
    if (constraint & 0x08 != 0) {
        flags = flags | 16;
    }
    if (constraint & 0x04 != 0) {
        flags = flags | 32;
    }

    const high = profile == 100 or profile == 110 or profile == 122 or profile == 244 or profile == 44 or profile == 83 or profile == 86 or profile == 118 or profile == 128 or profile == 138 or profile == 139 or profile == 134 or profile == 135;
    if (high) {
        chroma = reader.ue();
        if (chroma == 3) {
            if (reader.bit() == 1) {
                flags = flags | types.sps_separate_colour_plane;
            }
        }
        luma_depth = reader.ue();
        chroma_depth = reader.ue();
        if (reader.bit() == 1) {
            flags = flags | types.sps_qpprime_bypass;
        }
        if (reader.bit() == 1) {
            flags = flags | types.sps_scaling_matrix_present;
            read_scaling_lists(&reader, if (chroma != 3) 8 else 12, &entry.scaling);
        }
    }

    const log2_frame = reader.ue();
    const poc_type = reader.ue();
    var log2_poc: u32 = 0;
    var offset_non_ref: i32 = 0;
    var offset_top_bottom: i32 = 0;
    var cycle: u32 = 0;
    if (poc_type == 0) {
        log2_poc = reader.ue();
    } else if (poc_type == 1) {
        if (reader.bit() == 1) {
            flags = flags | types.sps_delta_pic_order_always_zero;
        }
        offset_non_ref = reader.se();
        offset_top_bottom = reader.se();
        cycle = reader.ue();
        if (cycle > 255) {
            return false;
        }
        for (0..cycle) |index| {
            entry.offsets[index] = reader.se();
        }
    }
    const references = reader.ue();
    if (reader.bit() == 1) {
        flags = flags | types.sps_gaps_in_frame_num;
    }
    const width_mbs = reader.ue();
    const height_units = reader.ue();
    const frame_only = reader.bit();
    if (frame_only == 1) {
        flags = flags | types.sps_frame_mbs_only;
    } else {
        if (reader.bit() == 1) {
            flags = flags | types.sps_mb_adaptive_frame_field;
        }
    }
    if (reader.bit() == 1) {
        flags = flags | types.sps_direct_8x8_inference;
    }
    var crop = [4]u32{ 0, 0, 0, 0 };
    if (reader.bit() == 1) {
        flags = flags | types.sps_frame_cropping;
        for (0..4) |index| {
            crop[index] = reader.ue();
        }
    }
    var full_range = false;
    var matrix: u8 = 2;
    if (reader.bit() == 1) {
        if (reader.bit() == 1) {
            const idc = reader.bits(8);
            if (idc == 255) {
                _ = reader.bits(32);
            }
        }
        if (reader.bit() == 1) {
            _ = reader.bit();
        }
        if (reader.bit() == 1) {
            _ = reader.bits(3);
            full_range = reader.bit() == 1;
            if (reader.bit() == 1) {
                _ = reader.bits(16);
                matrix = @intCast(reader.bits(8));
            }
        }
    }

    if (width_mbs > 1000 or height_units > 1000 or references > 16 or log2_frame > 12 or log2_poc > 12 or chroma != 1 or luma_depth != 0 or chroma_depth != 0) {
        return false;
    }

    entry.present = true;
    entry.profile = @intCast(profile);
    entry.constraint = @intCast(constraint);
    entry.std = types.Sps{
        .flags = flags,
        .profile_idc = if (profile == 66) 66 else if (profile == 77) 77 else 100,
        .level_idc = level_index(level, profile, constraint),
        .chroma_format_idc = @intCast(chroma),
        .seq_parameter_set_id = @intCast(id),
        .bit_depth_luma_minus8 = @intCast(luma_depth),
        .bit_depth_chroma_minus8 = @intCast(chroma_depth),
        .log2_max_frame_num_minus4 = @intCast(log2_frame),
        .pic_order_cnt_type = @intCast(poc_type),
        .offset_for_non_ref_pic = offset_non_ref,
        .offset_for_top_to_bottom_field = offset_top_bottom,
        .log2_max_pic_order_cnt_lsb_minus4 = @intCast(log2_poc),
        .num_ref_frames_in_pic_order_cnt_cycle = @intCast(cycle),
        .max_num_ref_frames = @intCast(references),
        .reserved1 = 0,
        .pic_width_in_mbs_minus1 = width_mbs,
        .pic_height_in_map_units_minus1 = height_units,
        .frame_crop_left_offset = crop[0],
        .frame_crop_right_offset = crop[1],
        .frame_crop_top_offset = crop[2],
        .frame_crop_bottom_offset = crop[3],
        .reserved2 = 0,
        .offset_for_ref_frame = null,
        .scaling_lists = null,
        .vui = null,
    };
    entry.std.offset_for_ref_frame = &entry.offsets;
    if (flags & types.sps_scaling_matrix_present != 0) {
        entry.std.scaling_lists = &entry.scaling;
    }
    const map_height: u32 = (height_units + 1) * (2 - frame_only);
    entry.coded_width = (width_mbs + 1) * 16;
    entry.coded_height = map_height * 16;
    const unit_x: u32 = 2;
    const unit_y: u32 = 2 * (2 - frame_only);
    entry.width = entry.coded_width - unit_x * (crop[0] + crop[1]);
    entry.height = entry.coded_height - unit_y * (crop[2] + crop[3]);
    entry.full_range = full_range;
    entry.matrix = matrix;
    entry.max_frame_num = @as(u32, 1) << @as(u5, @intCast(log2_frame + 4));
    return true;
}

pub fn parse_pps(parameters: *Parameters, nal: []const u8) bool {
    var scratch: [4096]u8 = undefined;
    const data = unescape(nal, &scratch);
    if (data.len < 3) {
        return false;
    }
    var reader = Reader.init(data[1..]);
    const id = reader.ue();
    const sps_id = reader.ue();
    if (id >= pps_maximum or sps_id >= sps_maximum or !parameters.sps[sps_id].present) {
        return false;
    }
    const entry = &parameters.pps[id];
    entry.* = std.mem.zeroes(Pps);
    var flags: u32 = 0;
    if (reader.bit() == 1) {
        flags = flags | types.pps_entropy_coding;
    }
    if (reader.bit() == 1) {
        flags = flags | types.pps_bottom_field_pic_order;
    }
    if (reader.ue() != 0) {
        return false;
    }
    const l0 = reader.ue();
    const l1 = reader.ue();
    if (reader.bit() == 1) {
        flags = flags | types.pps_weighted_pred;
    }
    const bipred = reader.bits(2);
    const qp = reader.se();
    const qs = reader.se();
    const chroma_offset = reader.se();
    if (reader.bit() == 1) {
        flags = flags | types.pps_deblocking_control;
    }
    if (reader.bit() == 1) {
        flags = flags | types.pps_constrained_intra;
    }
    if (reader.bit() == 1) {
        flags = flags | types.pps_redundant_pic_cnt;
    }
    var second = chroma_offset;
    entry.scaling = std.mem.zeroes(types.ScalingLists);
    if (reader.more()) {
        if (reader.bit() == 1) {
            flags = flags | types.pps_transform_8x8;
        }
        if (reader.bit() == 1) {
            flags = flags | types.pps_scaling_matrix_present;
            const transform: u32 = if (flags & types.pps_transform_8x8 != 0) 1 else 0;
            const chroma: u32 = @intCast(parameters.sps[sps_id].std.chroma_format_idc);
            read_scaling_lists(&reader, 6 + (if (chroma != 3) @as(u32, 2) else 6) * transform, &entry.scaling);
        }
        second = reader.se();
    }
    entry.present = true;
    entry.std = types.Pps{
        .flags = flags,
        .seq_parameter_set_id = @intCast(sps_id),
        .pic_parameter_set_id = @intCast(id),
        .num_ref_idx_l0_default_active_minus1 = @intCast(l0),
        .num_ref_idx_l1_default_active_minus1 = @intCast(l1),
        .weighted_bipred_idc = @intCast(bipred),
        .pic_init_qp_minus26 = @intCast(qp),
        .pic_init_qs_minus26 = @intCast(qs),
        .chroma_qp_index_offset = @intCast(chroma_offset),
        .second_chroma_qp_index_offset = @intCast(second),
        .scaling_lists = null,
    };
    if (flags & types.pps_scaling_matrix_present != 0) {
        entry.std.scaling_lists = &entry.scaling;
    }
    return true;
}

pub fn parse_slice(parameters: *const Parameters, nal: []const u8, slice: *Slice) bool {
    if (nal.len < 2) {
        return false;
    }
    var scratch: [2048]u8 = undefined;
    const data = unescape(nal[0..@min(nal.len, 2048)], &scratch);
    slice.* = std.mem.zeroes(Slice);
    slice.nal_type = data[0] & 31;
    slice.nal_ref_idc = (data[0] >> 5) & 3;
    slice.idr = slice.nal_type == 5;
    var reader = Reader.init(data[1..]);
    reader.end = reader.data.len * 8;

    slice.first_mb = reader.ue();
    slice.slice_type = reader.ue() % 5;
    slice.pps_id = reader.ue();
    if (slice.pps_id >= pps_maximum or !parameters.pps[slice.pps_id].present) {
        return false;
    }
    const pps = &parameters.pps[slice.pps_id];
    const sps = &parameters.sps[pps.std.seq_parameter_set_id];
    if (sps.std.flags & types.sps_separate_colour_plane != 0) {
        _ = reader.bits(2);
    }
    slice.frame_num = reader.bits(sps.std.log2_max_frame_num_minus4 + 4);
    if (sps.std.flags & types.sps_frame_mbs_only == 0) {
        slice.field_pic = reader.bit() == 1;
        if (slice.field_pic) {
            slice.bottom_field = reader.bit() == 1;
        }
    }
    if (slice.idr) {
        slice.idr_pic_id = reader.ue();
    }
    const poc_type: u32 = @intCast(sps.std.pic_order_cnt_type);
    if (poc_type == 0) {
        slice.poc_lsb = reader.bits(sps.std.log2_max_pic_order_cnt_lsb_minus4 + 4);
        if (pps.std.flags & types.pps_bottom_field_pic_order != 0 and !slice.field_pic) {
            slice.delta_poc_bottom = reader.se();
        }
    }
    if (poc_type == 1 and sps.std.flags & types.sps_delta_pic_order_always_zero == 0) {
        slice.delta_poc[0] = reader.se();
        if (pps.std.flags & types.pps_bottom_field_pic_order != 0 and !slice.field_pic) {
            slice.delta_poc[1] = reader.se();
        }
    }
    if (pps.std.flags & types.pps_redundant_pic_cnt != 0) {
        _ = reader.ue();
    }
    const is_b = slice.slice_type == 1;
    const is_p = slice.slice_type == 0 or slice.slice_type == 3;
    var l0: u32 = @as(u32, pps.std.num_ref_idx_l0_default_active_minus1) + 1;
    var l1: u32 = @as(u32, pps.std.num_ref_idx_l1_default_active_minus1) + 1;
    if (is_b) {
        _ = reader.bit();
    }
    if (is_p or is_b) {
        if (reader.bit() == 1) {
            l0 = reader.ue() + 1;
            if (is_b) {
                l1 = reader.ue() + 1;
            }
        }
        const lists: u32 = if (is_b) 2 else 1;
        for (0..lists) |_| {
            if (reader.bit() == 1) {
                for (0..256) |_| {
                    const idc = reader.ue();
                    if (idc == 3 or idc > 3) {
                        break;
                    }
                    _ = reader.ue();
                }
            }
        }
    }
    const weighted = (pps.std.flags & types.pps_weighted_pred != 0 and is_p) or (pps.std.weighted_bipred_idc == 1 and is_b);
    if (weighted) {
        _ = reader.ue();
        const chroma = sps.std.chroma_format_idc != 0 and sps.std.flags & types.sps_separate_colour_plane == 0;
        if (chroma) {
            _ = reader.ue();
        }
        const lists: u32 = if (is_b) 2 else 1;
        for (0..lists) |list| {
            const count: u32 = if (list == 0) l0 else l1;
            for (0..count) |_| {
                if (reader.bit() == 1) {
                    _ = reader.se();
                    _ = reader.se();
                }
                if (chroma) {
                    if (reader.bit() == 1) {
                        for (0..2) |_| {
                            _ = reader.se();
                            _ = reader.se();
                        }
                    }
                }
            }
        }
    }
    if (slice.nal_ref_idc != 0) {
        if (slice.idr) {
            _ = reader.bit();
            slice.long_term_reference = reader.bit() == 1;
        } else {
            slice.adaptive = reader.bit() == 1;
            if (slice.adaptive) {
                for (0..operations_maximum) |_| {
                    const code = reader.ue();
                    if (code == 0 or code > 6) {
                        break;
                    }
                    var a: u32 = 0;
                    var b: u32 = 0;
                    if (code == 1 or code == 3) {
                        a = reader.ue();
                    }
                    if (code == 2) {
                        a = reader.ue();
                    }
                    if (code == 3) {
                        b = reader.ue();
                    }
                    if (code == 6 or code == 4) {
                        a = reader.ue();
                    }
                    slice.operations[slice.operation_count] = Operation{ .code = code, .a = a, .b = b };
                    slice.operation_count = slice.operation_count + 1;
                }
            }
        }
    }
    return true;
}

pub const Reference = struct {
    used: bool,
    long_term: bool,
    frame_num: u32,
    long_index: u32,
    poc: [2]i32,
};

pub const Picture = struct {
    info: types.PictureInfo,
    slot: usize,
    reference: bool,
    intra: bool,
    poc: i32,
};

pub const State = struct {
    slots: [slots_maximum]Reference,
    slot_count: usize,
    prev_poc_msb: i32,
    prev_poc_lsb: i32,
    prev_frame_num_offset: i32,
    prev_frame_num: u32,
    max_long_index: i32,
    frame_num_offset: i32,
    poc_msb: i32,
    poc: [2]i32,
    pending_slot: usize,
};

pub fn reset(state: *State, slot_count: usize) void {
    state.* = std.mem.zeroes(State);
    state.slot_count = @min(slot_count, slots_maximum);
    state.max_long_index = -1;
}

pub fn begin_picture(state: *State, parameters: *const Parameters, slice: *const Slice, picture: *Picture) bool {
    if (slice.field_pic) {
        return false;
    }
    const pps = &parameters.pps[slice.pps_id];
    const sps = &parameters.sps[pps.std.seq_parameter_set_id];
    const max_frame_num: i32 = @intCast(sps.max_frame_num);
    const poc_type: u32 = @intCast(sps.std.pic_order_cnt_type);

    if (slice.idr) {
        state.prev_poc_msb = 0;
        state.prev_poc_lsb = 0;
        state.prev_frame_num_offset = 0;
    }

    var top: i32 = 0;
    var bottom: i32 = 0;
    if (poc_type == 0) {
        const max_lsb: i32 = @as(i32, 1) << @as(u5, @intCast(sps.std.log2_max_pic_order_cnt_lsb_minus4 + 4));
        const lsb: i32 = @intCast(slice.poc_lsb);
        var msb = state.prev_poc_msb;
        if (lsb < state.prev_poc_lsb and state.prev_poc_lsb - lsb >= @divTrunc(max_lsb, 2)) {
            msb = state.prev_poc_msb + max_lsb;
        } else if (lsb > state.prev_poc_lsb and lsb - state.prev_poc_lsb > @divTrunc(max_lsb, 2)) {
            msb = state.prev_poc_msb - max_lsb;
        }
        state.poc_msb = msb;
        top = msb + lsb;
        bottom = top + slice.delta_poc_bottom;
    } else {
        var offset: i32 = 0;
        const frame_num: i32 = @intCast(slice.frame_num);
        if (!slice.idr) {
            if (@as(i32, @intCast(state.prev_frame_num)) > frame_num) {
                offset = state.prev_frame_num_offset + max_frame_num;
            } else {
                offset = state.prev_frame_num_offset;
            }
        }
        state.frame_num_offset = offset;
        if (poc_type == 2) {
            var temp: i32 = 0;
            if (!slice.idr) {
                temp = 2 * (offset + frame_num);
                if (slice.nal_ref_idc == 0) {
                    temp = temp - 1;
                }
            }
            top = temp;
            bottom = temp;
        } else {
            const cycle: i32 = sps.std.num_ref_frames_in_pic_order_cnt_cycle;
            var absolute: i32 = if (cycle != 0) offset + frame_num else 0;
            if (slice.nal_ref_idc == 0 and absolute > 0) {
                absolute = absolute - 1;
            }
            var expected: i32 = 0;
            if (absolute > 0) {
                const cycle_count = @divTrunc(absolute - 1, cycle);
                const in_cycle: usize = @intCast(@mod(absolute - 1, cycle));
                var delta: i32 = 0;
                for (0..@intCast(cycle)) |index| {
                    delta = delta + sps.offsets[index];
                }
                expected = cycle_count * delta;
                for (0..in_cycle + 1) |index| {
                    expected = expected + sps.offsets[index];
                }
            }
            if (slice.nal_ref_idc == 0) {
                expected = expected + sps.std.offset_for_non_ref_pic;
            }
            top = expected + slice.delta_poc[0];
            bottom = top + sps.std.offset_for_top_to_bottom_field + slice.delta_poc[1];
        }
    }
    state.poc = .{ top, bottom };

    var slot: usize = state.slot_count;
    for (0..state.slot_count) |index| {
        if (!state.slots[index].used) {
            slot = index;
            break;
        }
    }
    if (slot == state.slot_count) {
        return false;
    }
    state.pending_slot = slot;

    const intra = slice.slice_type == 2 or slice.slice_type == 4;
    var flags: u32 = 0;
    if (intra) {
        flags = flags | types.picture_intra;
    }
    if (slice.idr) {
        flags = flags | types.picture_idr;
    }
    if (slice.nal_ref_idc != 0) {
        flags = flags | types.picture_reference;
    }
    picture.info = types.PictureInfo{
        .flags = flags,
        .seq_parameter_set_id = pps.std.seq_parameter_set_id,
        .pic_parameter_set_id = @intCast(slice.pps_id),
        .reserved1 = 0,
        .reserved2 = 0,
        .frame_num = @intCast(slice.frame_num),
        .idr_pic_id = @intCast(slice.idr_pic_id),
        .pic_order_cnt = .{ top, bottom },
    };
    picture.slot = slot;
    picture.reference = slice.nal_ref_idc != 0;
    picture.intra = intra;
    picture.poc = @min(top, bottom);
    return true;
}

fn frame_num_wrap(state: *const State, index: usize, current: u32, max_frame_num: u32) i32 {
    const value: i32 = @intCast(state.slots[index].frame_num);
    if (state.slots[index].frame_num > current) {
        return value - @as(i32, @intCast(max_frame_num));
    }
    return value;
}

pub fn end_picture(state: *State, parameters: *const Parameters, slice: *const Slice) void {
    const pps = &parameters.pps[slice.pps_id];
    const sps = &parameters.sps[pps.std.seq_parameter_set_id];
    const slot = state.pending_slot;
    var frame_num = slice.frame_num;
    var top = state.poc[0];
    var bottom = state.poc[1];
    var had_mmco5 = false;

    if (slice.nal_ref_idc != 0) {
        if (slice.idr) {
            for (0..state.slot_count) |index| {
                state.slots[index].used = false;
            }
            state.slots[slot] = Reference{ .used = true, .long_term = slice.long_term_reference, .frame_num = frame_num, .long_index = 0, .poc = .{ top, bottom } };
            state.max_long_index = if (slice.long_term_reference) 0 else -1;
        } else {
            var current_long = false;
            var current_long_index: u32 = 0;
            if (slice.adaptive) {
                for (0..slice.operation_count) |step| {
                    const operation = slice.operations[step];
                    if (operation.code == 1) {
                        const target: i32 = @as(i32, @intCast(frame_num)) - @as(i32, @intCast(operation.a + 1));
                        for (0..state.slot_count) |index| {
                            if (state.slots[index].used and !state.slots[index].long_term and frame_num_wrap(state, index, frame_num, sps.max_frame_num) == target) {
                                state.slots[index].used = false;
                            }
                        }
                    } else if (operation.code == 2) {
                        for (0..state.slot_count) |index| {
                            if (state.slots[index].used and state.slots[index].long_term and state.slots[index].long_index == operation.a) {
                                state.slots[index].used = false;
                            }
                        }
                    } else if (operation.code == 3) {
                        const target: i32 = @as(i32, @intCast(frame_num)) - @as(i32, @intCast(operation.a + 1));
                        for (0..state.slot_count) |index| {
                            if (state.slots[index].used and state.slots[index].long_term and state.slots[index].long_index == operation.b) {
                                state.slots[index].used = false;
                            }
                        }
                        for (0..state.slot_count) |index| {
                            if (state.slots[index].used and !state.slots[index].long_term and frame_num_wrap(state, index, frame_num, sps.max_frame_num) == target) {
                                state.slots[index].long_term = true;
                                state.slots[index].long_index = operation.b;
                            }
                        }
                    } else if (operation.code == 4) {
                        state.max_long_index = @as(i32, @intCast(operation.a)) - 1;
                        for (0..state.slot_count) |index| {
                            if (state.slots[index].used and state.slots[index].long_term and @as(i32, @intCast(state.slots[index].long_index)) > state.max_long_index) {
                                state.slots[index].used = false;
                            }
                        }
                    } else if (operation.code == 5) {
                        for (0..state.slot_count) |index| {
                            state.slots[index].used = false;
                        }
                        state.max_long_index = -1;
                        had_mmco5 = true;
                    } else if (operation.code == 6) {
                        for (0..state.slot_count) |index| {
                            if (state.slots[index].used and state.slots[index].long_term and state.slots[index].long_index == operation.a) {
                                state.slots[index].used = false;
                            }
                        }
                        current_long = true;
                        current_long_index = operation.a;
                    }
                }
            } else {
                var short: usize = 0;
                var total: usize = 0;
                for (0..state.slot_count) |index| {
                    if (state.slots[index].used) {
                        total = total + 1;
                        if (!state.slots[index].long_term) {
                            short = short + 1;
                        }
                    }
                }
                const limit: usize = @max(sps.std.max_num_ref_frames, 1);
                if (total >= limit and short > 0) {
                    var oldest: usize = state.slot_count;
                    var oldest_wrap: i32 = 0;
                    for (0..state.slot_count) |index| {
                        if (state.slots[index].used and !state.slots[index].long_term) {
                            const wrap = frame_num_wrap(state, index, frame_num, sps.max_frame_num);
                            if (oldest == state.slot_count or wrap < oldest_wrap) {
                                oldest = index;
                                oldest_wrap = wrap;
                            }
                        }
                    }
                    if (oldest < state.slot_count) {
                        state.slots[oldest].used = false;
                    }
                }
            }
            if (had_mmco5) {
                const temp = @min(top, bottom);
                top = top - temp;
                bottom = bottom - temp;
                frame_num = 0;
            }
            state.slots[slot] = Reference{ .used = true, .long_term = current_long, .frame_num = frame_num, .long_index = current_long_index, .poc = .{ top, bottom } };
        }
        if (had_mmco5) {
            state.prev_poc_msb = 0;
            state.prev_poc_lsb = top;
        } else {
            state.prev_poc_msb = state.poc_msb;
            state.prev_poc_lsb = @intCast(slice.poc_lsb);
        }
    }

    if (had_mmco5) {
        state.prev_frame_num_offset = 0;
        state.prev_frame_num = 0;
    } else {
        state.prev_frame_num_offset = state.frame_num_offset;
        state.prev_frame_num = slice.frame_num;
    }
}
