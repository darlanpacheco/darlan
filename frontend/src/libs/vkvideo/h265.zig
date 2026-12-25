const std = @import("std");
const types = @import("types.zig");
const bits = @import("bits.zig");
const Reader = bits.Reader;

pub const vps_maximum = 16;
pub const sps_maximum = 16;
pub const pps_maximum = 64;
pub const slots_maximum = 16;
pub const no_reference: u8 = 0xFF;

pub const Rps = struct {
    num_negative: u32,
    num_positive: u32,
    delta_s0: [16]i32,
    used_s0: [16]bool,
    delta_s1: [16]i32,
    used_s1: [16]bool,
};

pub const Vps = struct {
    present: bool,
    std: types.H265Vps,
    ptl: types.H265ProfileTierLevel,
    dpb: types.H265DecPicBufMgr,
};

pub const Sps = struct {
    present: bool,
    std: types.H265Sps,
    ptl: types.H265ProfileTierLevel,
    dpb: types.H265DecPicBufMgr,
    scaling: types.H265ScalingLists,
    sets: [65]types.H265ShortTermRefPicSet,
    set_data: [65]Rps,
    long_term: types.H265LongTermRefPicsSps,
    width: u32,
    height: u32,
    coded_width: u32,
    coded_height: u32,
    full_range: bool,
    matrix: u8,
    log2_max_lsb: u32,
    slots: u32,
    ctb_log2: u32,
    ctbs: u32,
    sets_count: u32,
    long_term_count: u32,
};

pub const Pps = struct {
    present: bool,
    std: types.H265Pps,
    scaling: types.H265ScalingLists,
};

pub const Parameters = struct {
    vps: [vps_maximum]Vps,
    sps: [sps_maximum]Sps,
    pps: [pps_maximum]Pps,
};

pub const Slice = struct {
    nal_type: u32,
    temporal_id: u32,
    first: bool,
    no_output_of_prior_pics: bool,
    pps_id: u32,
    sps_id: u32,
    slice_type: u32,
    output: bool,
    poc_lsb: u32,
    st_sps_flag: bool,
    st_index: u32,
    st_bits: u32,
    rps: Rps,
    rps_std: types.H265ShortTermRefPicSet,
    ref_rps_deltas: u32,
    lt_count: u32,
    lt_lsb: [32]u32,
    lt_used: [32]bool,
    lt_msb_present: [32]bool,
    lt_msb_cycle: [32]u32,
};

fn read_ptl(reader: *Reader, max_sub_layers_minus1: u32, ptl: *types.H265ProfileTierLevel) void {
    _ = reader.bits(2);
    var flags: u32 = 0;
    if (reader.bit() == 1) {
        flags = flags | 1;
    }
    const profile = reader.bits(5);
    _ = reader.bits(32);
    if (reader.bit() == 1) {
        flags = flags | 2;
    }
    if (reader.bit() == 1) {
        flags = flags | 4;
    }
    if (reader.bit() == 1) {
        flags = flags | 8;
    }
    if (reader.bit() == 1) {
        flags = flags | 16;
    }
    _ = reader.bits(32);
    _ = reader.bits(12);
    const level = reader.bits(8);
    var profile_present: [8]bool = undefined;
    var level_present: [8]bool = undefined;
    for (0..max_sub_layers_minus1) |index| {
        profile_present[index] = reader.bit() == 1;
        level_present[index] = reader.bit() == 1;
    }
    if (max_sub_layers_minus1 > 0) {
        for (max_sub_layers_minus1..8) |_| {
            _ = reader.bits(2);
        }
    }
    for (0..max_sub_layers_minus1) |index| {
        if (profile_present[index]) {
            _ = reader.bits(32);
            _ = reader.bits(32);
            _ = reader.bits(24);
        }
        if (level_present[index]) {
            _ = reader.bits(8);
        }
    }
    const level_table = [_]u32{ 30, 60, 63, 90, 93, 120, 123, 150, 153, 156, 180, 183, 186 };
    var level_index: i32 = 12;
    for (level_table, 0..) |value, index| {
        if (value >= level) {
            level_index = @intCast(index);
            break;
        }
    }
    ptl.* = types.H265ProfileTierLevel{
        .flags = flags,
        .general_profile_idc = if (profile == 2) 2 else if (profile == 3) 3 else if (profile == 4) 4 else 1,
        .general_level_idc = level_index,
    };
}

const intra_default = [64]u8{
    16, 16, 16, 16, 17, 18, 21, 24, 16, 16, 16, 16, 17, 19, 22, 25, 16, 16, 17, 18, 20, 22, 25, 29, 16, 16, 18, 21, 24, 27, 31, 36,
    17, 17, 20, 24, 30, 35, 41, 47, 18, 19, 22, 27, 35, 44, 54, 65, 21, 22, 25, 31, 41, 54, 70, 88, 24, 25, 29, 36, 47, 65, 88, 115,
};

const inter_default = [64]u8{
    16, 16, 16, 16, 17, 18, 20, 24, 16, 16, 16, 17, 18, 20, 24, 25, 16, 16, 17, 18, 20, 24, 25, 28, 16, 17, 18, 20, 24, 25, 28, 33,
    17, 18, 20, 24, 25, 28, 33, 41, 18, 20, 24, 25, 28, 33, 41, 54, 20, 24, 25, 28, 33, 41, 54, 71, 24, 25, 28, 33, 41, 54, 71, 91,
};

fn diagonal(size: u32, scan: []u8) void {
    var x: i32 = 0;
    var y: i32 = 0;
    var count: usize = 0;
    const limit: i32 = @intCast(size);
    for (0..4096) |_| {
        if (count >= size * size) {
            break;
        }
        for (0..4096) |_| {
            if (y < 0 or x >= limit) {
                break;
            }
            if (y < limit and x < limit) {
                scan[count] = @intCast(@as(u32, @intCast(y)) * size + @as(u32, @intCast(x)));
                count = count + 1;
            }
            y = y - 1;
            x = x + 1;
        }
        y = x;
        x = 0;
        if (y >= limit) {
            x = y - (limit - 1);
            y = limit - 1;
        }
    }
}

fn default_list(size_id: u32, matrix: u32, out: []u8) void {
    if (size_id == 0) {
        for (0..16) |index| {
            out[index] = 16;
        }
        return;
    }
    var scan: [64]u8 = undefined;
    diagonal(8, &scan);
    const intra = matrix < 3;
    for (0..64) |index| {
        out[index] = if (intra) intra_default[scan[index]] else inter_default[scan[index]];
    }
}

fn list_slice(lists: *types.H265ScalingLists, size_id: u32, matrix: u32) []u8 {
    if (size_id == 0) {
        return &lists.list4[matrix];
    }
    if (size_id == 1) {
        return &lists.list8[matrix];
    }
    if (size_id == 2) {
        return &lists.list16[matrix];
    }
    return &lists.list32[matrix / 3];
}

fn read_scaling_lists(reader: *Reader, lists: *types.H265ScalingLists) bool {
    lists.* = std.mem.zeroes(types.H265ScalingLists);
    for (0..4) |size_index| {
        const size_id: u32 = @intCast(size_index);
        const step: u32 = if (size_id == 3) 3 else 1;
        var matrix: u32 = 0;
        for (0..6) |_| {
            if (matrix >= 6) {
                break;
            }
            const target = list_slice(lists, size_id, matrix);
            const count: u32 = if (size_id == 0) 16 else 64;
            if (reader.bit() == 0) {
                const delta = reader.ue();
                if (delta == 0) {
                    default_list(size_id, matrix, target);
                    if (size_id == 2) {
                        lists.dc16[matrix] = 16;
                    } else if (size_id == 3) {
                        lists.dc32[matrix / 3] = 16;
                    }
                } else {
                    if (delta * step > matrix) {
                        return false;
                    }
                    const reference = matrix - delta * step;
                    const source = list_slice(lists, size_id, reference);
                    @memcpy(target[0..count], source[0..count]);
                    if (size_id == 2) {
                        lists.dc16[matrix] = lists.dc16[reference];
                    } else if (size_id == 3) {
                        lists.dc32[matrix / 3] = lists.dc32[reference / 3];
                    }
                }
            } else {
                var next: i32 = 8;
                if (size_id > 1) {
                    const dc = reader.se() + 8;
                    next = dc;
                    if (size_id == 2) {
                        lists.dc16[matrix] = @intCast(dc);
                    } else {
                        lists.dc32[matrix / 3] = @intCast(dc);
                    }
                }
                for (0..count) |index| {
                    const delta = reader.se();
                    next = @mod(next + delta + 256, 256);
                    target[index] = @intCast(next);
                }
            }
            matrix = matrix + step;
        }
    }
    return true;
}

fn read_rps(reader: *Reader, index: u32, count: u32, sets: []const Rps, out: *Rps, std_out: *types.H265ShortTermRefPicSet) bool {
    out.* = std.mem.zeroes(Rps);
    std_out.* = std.mem.zeroes(types.H265ShortTermRefPicSet);
    var inter = false;
    if (index != 0) {
        inter = reader.bit() == 1;
    }
    if (inter) {
        var delta_idx_minus1: u32 = 0;
        if (index == count) {
            delta_idx_minus1 = reader.ue();
        }
        const sign = reader.bit();
        const abs_minus1 = reader.ue();
        if (delta_idx_minus1 + 1 > index or abs_minus1 > 0x7FFF) {
            return false;
        }
        const reference_index = index - (delta_idx_minus1 + 1);
        const reference = &sets[reference_index];
        const delta_rps: i32 = (1 - 2 * @as(i32, @intCast(sign))) * (@as(i32, @intCast(abs_minus1)) + 1);
        const total = reference.num_negative + reference.num_positive;
        if (total > 15) {
            return false;
        }
        var used: [17]bool = undefined;
        var use_delta: [17]bool = undefined;
        var used_mask: u16 = 0;
        var use_delta_mask: u16 = 0;
        for (0..total + 1) |j| {
            used[j] = reader.bit() == 1;
            use_delta[j] = true;
            if (!used[j]) {
                use_delta[j] = reader.bit() == 1;
            }
            if (used[j]) {
                used_mask = used_mask | (@as(u16, 1) << @as(u4, @intCast(j)));
            }
            if (use_delta[j]) {
                use_delta_mask = use_delta_mask | (@as(u16, 1) << @as(u4, @intCast(j)));
            }
        }
        var i: usize = 0;
        var j: i32 = @as(i32, @intCast(reference.num_positive)) - 1;
        for (0..17) |_| {
            if (j < 0) {
                break;
            }
            const jj: usize = @intCast(j);
            const delta = reference.delta_s1[jj] + delta_rps;
            if (delta < 0 and use_delta[reference.num_negative + jj]) {
                if (i >= 16) {
                    return false;
                }
                out.delta_s0[i] = delta;
                out.used_s0[i] = used[reference.num_negative + jj];
                i = i + 1;
            }
            j = j - 1;
        }
        if (delta_rps < 0 and use_delta[total]) {
            if (i >= 16) {
                return false;
            }
            out.delta_s0[i] = delta_rps;
            out.used_s0[i] = used[total];
            i = i + 1;
        }
        for (0..reference.num_negative) |k| {
            const delta = reference.delta_s0[k] + delta_rps;
            if (delta < 0 and use_delta[k]) {
                if (i >= 16) {
                    return false;
                }
                out.delta_s0[i] = delta;
                out.used_s0[i] = used[k];
                i = i + 1;
            }
        }
        out.num_negative = @intCast(i);
        i = 0;
        j = @as(i32, @intCast(reference.num_negative)) - 1;
        for (0..17) |_| {
            if (j < 0) {
                break;
            }
            const jj: usize = @intCast(j);
            const delta = reference.delta_s0[jj] + delta_rps;
            if (delta > 0 and use_delta[jj]) {
                if (i >= 16) {
                    return false;
                }
                out.delta_s1[i] = delta;
                out.used_s1[i] = used[jj];
                i = i + 1;
            }
            j = j - 1;
        }
        if (delta_rps > 0 and use_delta[total]) {
            if (i >= 16) {
                return false;
            }
            out.delta_s1[i] = delta_rps;
            out.used_s1[i] = used[total];
            i = i + 1;
        }
        for (0..reference.num_positive) |k| {
            const delta = reference.delta_s1[k] + delta_rps;
            if (delta > 0 and use_delta[reference.num_negative + k]) {
                if (i >= 16) {
                    return false;
                }
                out.delta_s1[i] = delta;
                out.used_s1[i] = used[reference.num_negative + k];
                i = i + 1;
            }
        }
        out.num_positive = @intCast(i);
        std_out.flags = 1 | (if (sign == 1) @as(u32, 2) else 0);
        std_out.delta_idx_minus1 = delta_idx_minus1;
        std_out.use_delta_flag = use_delta_mask;
        std_out.abs_delta_rps_minus1 = @intCast(abs_minus1);
        std_out.used_by_curr_pic_flag = used_mask;
    } else {
        const negative = reader.ue();
        const positive = reader.ue();
        if (negative > 16 or positive > 16 or negative + positive > 16) {
            return false;
        }
        out.num_negative = negative;
        out.num_positive = positive;
        var previous: i32 = 0;
        for (0..negative) |k| {
            const delta = reader.ue();
            previous = previous - (@as(i32, @intCast(delta)) + 1);
            out.delta_s0[k] = previous;
            out.used_s0[k] = reader.bit() == 1;
        }
        previous = 0;
        for (0..positive) |k| {
            const delta = reader.ue();
            previous = previous + (@as(i32, @intCast(delta)) + 1);
            out.delta_s1[k] = previous;
            out.used_s1[k] = reader.bit() == 1;
        }
    }
    std_out.num_negative_pics = @intCast(out.num_negative);
    std_out.num_positive_pics = @intCast(out.num_positive);
    var last: i32 = 0;
    for (0..out.num_negative) |k| {
        std_out.delta_poc_s0_minus1[k] = @intCast(last - out.delta_s0[k] - 1);
        last = out.delta_s0[k];
        if (out.used_s0[k]) {
            std_out.used_by_curr_pic_s0_flag = std_out.used_by_curr_pic_s0_flag | (@as(u16, 1) << @as(u4, @intCast(k)));
        }
    }
    last = 0;
    for (0..out.num_positive) |k| {
        std_out.delta_poc_s1_minus1[k] = @intCast(out.delta_s1[k] - last - 1);
        last = out.delta_s1[k];
        if (out.used_s1[k]) {
            std_out.used_by_curr_pic_s1_flag = std_out.used_by_curr_pic_s1_flag | (@as(u16, 1) << @as(u4, @intCast(k)));
        }
    }
    return true;
}

pub fn parse_vps(parameters: *Parameters, nal: []const u8) bool {
    var scratch: [1024]u8 = undefined;
    const data = bits.unescape(nal, &scratch);
    if (data.len < 8) {
        return false;
    }
    var reader = Reader.init(data[2..]);
    const id = reader.bits(4);
    if (id >= vps_maximum) {
        return false;
    }
    _ = reader.bits(2);
    _ = reader.bits(6);
    const max_sub = reader.bits(3);
    const nesting = reader.bit();
    _ = reader.bits(16);
    const entry = &parameters.vps[id];
    entry.* = std.mem.zeroes(Vps);
    read_ptl(&reader, max_sub, &entry.ptl);
    const ordering = reader.bit();
    var first: u32 = max_sub;
    if (ordering == 1) {
        first = 0;
    }
    for (first..max_sub + 1) |index| {
        entry.dpb.max_dec_pic_buffering_minus1[index] = @intCast(reader.ue());
        entry.dpb.max_num_reorder_pics[index] = @intCast(reader.ue());
        entry.dpb.max_latency_increase_plus1[index] = reader.ue();
    }
    entry.present = true;
    entry.std = std.mem.zeroes(types.H265Vps);
    entry.std.flags = nesting | (ordering << 1);
    entry.std.vps_video_parameter_set_id = @intCast(id);
    entry.std.vps_max_sub_layers_minus1 = @intCast(max_sub);
    entry.std.dec_pic_buf_mgr = &entry.dpb;
    entry.std.profile_tier_level = &entry.ptl;
    return true;
}

pub fn parse_sps(parameters: *Parameters, nal: []const u8) bool {
    var scratch: [4096]u8 = undefined;
    const data = bits.unescape(nal, &scratch);
    if (data.len < 8) {
        return false;
    }
    var reader = Reader.init(data[2..]);
    const vps_id = reader.bits(4);
    const max_sub = reader.bits(3);
    const nesting = reader.bit();
    var ptl: types.H265ProfileTierLevel = undefined;
    read_ptl(&reader, max_sub, &ptl);
    const id = reader.ue();
    if (id >= sps_maximum) {
        return false;
    }
    const entry = &parameters.sps[id];
    entry.* = std.mem.zeroes(Sps);
    entry.ptl = ptl;
    var flags: u32 = 0;
    if (nesting == 1) {
        flags = flags | types.h265_sps_temporal_id_nesting;
    }
    const chroma = reader.ue();
    if (chroma == 3) {
        if (reader.bit() == 1) {
            flags = flags | types.h265_sps_separate_colour_plane;
        }
    }
    const width = reader.ue();
    const height = reader.ue();
    var conf = [4]u32{ 0, 0, 0, 0 };
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_conformance_window;
        for (0..4) |index| {
            conf[index] = reader.ue();
        }
    }
    const depth_luma = reader.ue();
    const depth_chroma = reader.ue();
    const log2_lsb = reader.ue() + 4;
    const ordering = reader.bit();
    if (ordering == 1) {
        flags = flags | types.h265_sps_sub_layer_ordering_info;
    }
    var first: u32 = max_sub;
    if (ordering == 1) {
        first = 0;
    }
    for (first..max_sub + 1) |index| {
        entry.dpb.max_dec_pic_buffering_minus1[index] = @intCast(reader.ue());
        entry.dpb.max_num_reorder_pics[index] = @intCast(reader.ue());
        entry.dpb.max_latency_increase_plus1[index] = reader.ue();
    }
    const cb_min = reader.ue();
    const cb_diff = reader.ue();
    const tb_min = reader.ue();
    const tb_diff = reader.ue();
    const depth_inter = reader.ue();
    const depth_intra = reader.ue();
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_scaling_list_enabled;
        if (reader.bit() == 1) {
            flags = flags | types.h265_sps_scaling_list_data_present;
            if (!read_scaling_lists(&reader, &entry.scaling)) {
                return false;
            }
        }
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_amp_enabled;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_sao_enabled;
    }
    var pcm = [6]u32{ 0, 0, 0, 0, 0, 0 };
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_pcm_enabled;
        pcm[0] = reader.bits(4);
        pcm[1] = reader.bits(4);
        pcm[2] = reader.ue();
        pcm[3] = reader.ue();
        if (reader.bit() == 1) {
            flags = flags | types.h265_sps_pcm_loop_filter_disabled;
        }
    }
    const set_count = reader.ue();
    if (set_count > 64) {
        return false;
    }
    for (0..set_count) |index| {
        if (!read_rps(&reader, @intCast(index), set_count, &entry.set_data, &entry.set_data[index], &entry.sets[index])) {
            return false;
        }
    }
    var lt_count: u32 = 0;
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_long_term_ref_pics_present;
        lt_count = reader.ue();
        if (lt_count > 32) {
            return false;
        }
        entry.long_term = std.mem.zeroes(types.H265LongTermRefPicsSps);
        for (0..lt_count) |index| {
            entry.long_term.lt_ref_pic_poc_lsb_sps[index] = reader.bits(log2_lsb);
            if (reader.bit() == 1) {
                entry.long_term.used_by_curr_pic_lt_sps_flag = entry.long_term.used_by_curr_pic_lt_sps_flag | (@as(u32, 1) << @as(u5, @intCast(index)));
            }
        }
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_temporal_mvp_enabled;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_strong_intra_smoothing;
    }
    var full_range = false;
    var matrix: u8 = 2;
    if (reader.bit() == 1) {
        flags = flags | types.h265_sps_vui_present;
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

    if (width > 16384 or height > 16384 or chroma != 1 or depth_luma != 0 or depth_chroma != 0 or log2_lsb > 16 or ptl.general_profile_idc > 3) {
        return false;
    }

    entry.present = true;
    entry.std = std.mem.zeroes(types.H265Sps);
    entry.std.flags = flags;
    entry.std.chroma_format_idc = @intCast(chroma);
    entry.std.pic_width_in_luma_samples = width;
    entry.std.pic_height_in_luma_samples = height;
    entry.std.sps_video_parameter_set_id = @intCast(vps_id);
    entry.std.sps_max_sub_layers_minus1 = @intCast(max_sub);
    entry.std.sps_seq_parameter_set_id = @intCast(id);
    entry.std.bit_depth_luma_minus8 = @intCast(depth_luma);
    entry.std.bit_depth_chroma_minus8 = @intCast(depth_chroma);
    entry.std.log2_max_pic_order_cnt_lsb_minus4 = @intCast(log2_lsb - 4);
    entry.std.log2_min_luma_coding_block_size_minus3 = @intCast(cb_min);
    entry.std.log2_diff_max_min_luma_coding_block_size = @intCast(cb_diff);
    entry.std.log2_min_luma_transform_block_size_minus2 = @intCast(tb_min);
    entry.std.log2_diff_max_min_luma_transform_block_size = @intCast(tb_diff);
    entry.std.max_transform_hierarchy_depth_inter = @intCast(depth_inter);
    entry.std.max_transform_hierarchy_depth_intra = @intCast(depth_intra);
    entry.std.num_short_term_ref_pic_sets = @intCast(set_count);
    entry.std.num_long_term_ref_pics_sps = @intCast(lt_count);
    entry.std.pcm_sample_bit_depth_luma_minus1 = @intCast(pcm[0]);
    entry.std.pcm_sample_bit_depth_chroma_minus1 = @intCast(pcm[1]);
    entry.std.log2_min_pcm_luma_coding_block_size_minus3 = @intCast(pcm[2]);
    entry.std.log2_diff_max_min_pcm_luma_coding_block_size = @intCast(pcm[3]);
    entry.std.conf_win_left_offset = conf[0];
    entry.std.conf_win_right_offset = conf[1];
    entry.std.conf_win_top_offset = conf[2];
    entry.std.conf_win_bottom_offset = conf[3];
    entry.std.profile_tier_level = &entry.ptl;
    entry.std.dec_pic_buf_mgr = &entry.dpb;
    if (flags & types.h265_sps_scaling_list_data_present != 0) {
        entry.std.scaling_lists = &entry.scaling;
    }
    entry.std.short_term_ref_pic_set = &entry.sets;
    if (lt_count > 0) {
        entry.std.long_term_ref_pics_sps = &entry.long_term;
    }
    entry.coded_width = width;
    entry.coded_height = height;
    entry.width = width - 2 * (conf[0] + conf[1]);
    entry.height = height - 2 * (conf[2] + conf[3]);
    entry.full_range = full_range;
    entry.matrix = matrix;
    entry.log2_max_lsb = log2_lsb;
    entry.slots = @as(u32, entry.dpb.max_dec_pic_buffering_minus1[max_sub]) + 1;
    entry.ctb_log2 = cb_min + 3 + cb_diff;
    const ctb: u32 = @as(u32, 1) << @as(u5, @intCast(entry.ctb_log2));
    entry.ctbs = ((width + ctb - 1) / ctb) * ((height + ctb - 1) / ctb);
    entry.sets_count = set_count;
    entry.long_term_count = lt_count;
    return true;
}

pub fn parse_pps(parameters: *Parameters, nal: []const u8) bool {
    var scratch: [2048]u8 = undefined;
    const data = bits.unescape(nal, &scratch);
    if (data.len < 4) {
        return false;
    }
    var reader = Reader.init(data[2..]);
    const id = reader.ue();
    const sps_id = reader.ue();
    if (id >= pps_maximum or sps_id >= sps_maximum or !parameters.sps[sps_id].present) {
        return false;
    }
    const entry = &parameters.pps[id];
    entry.* = std.mem.zeroes(Pps);
    var flags: u32 = 0;
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_dependent_slice_segments;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_output_flag_present;
    }
    const extra_bits = reader.bits(3);
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_sign_data_hiding;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_cabac_init_present;
    }
    const l0 = reader.ue();
    const l1 = reader.ue();
    const init_qp = reader.se();
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_constrained_intra_pred;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_transform_skip;
    }
    var cu_depth: u32 = 0;
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_cu_qp_delta;
        cu_depth = reader.ue();
    }
    const cb_offset = reader.se();
    const cr_offset = reader.se();
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_slice_chroma_qp_offsets;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_weighted_pred;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_weighted_bipred;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_transquant_bypass;
    }
    var columns: u32 = 0;
    var rows: u32 = 0;
    entry.std.column_width_minus1 = std.mem.zeroes([19]u16);
    entry.std.row_height_minus1 = std.mem.zeroes([21]u16);
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_tiles;
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_entropy_coding_sync;
    }
    if (flags & types.h265_pps_tiles != 0) {
        columns = reader.ue();
        rows = reader.ue();
        if (columns > 19 or rows > 21) {
            return false;
        }
        if (reader.bit() == 1) {
            flags = flags | types.h265_pps_uniform_spacing;
        } else {
            for (0..columns) |index| {
                entry.std.column_width_minus1[index] = @intCast(reader.ue());
            }
            for (0..rows) |index| {
                entry.std.row_height_minus1[index] = @intCast(reader.ue());
            }
        }
        if (reader.bit() == 1) {
            flags = flags | types.h265_pps_loop_filter_across_tiles;
        }
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_loop_filter_across_slices;
    }
    var beta: i32 = 0;
    var tc: i32 = 0;
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_deblocking_control;
        if (reader.bit() == 1) {
            flags = flags | types.h265_pps_deblocking_override;
        }
        if (reader.bit() == 1) {
            flags = flags | types.h265_pps_deblocking_disabled;
        }
        if (flags & types.h265_pps_deblocking_disabled == 0) {
            beta = reader.se();
            tc = reader.se();
        }
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_scaling_list_data_present;
        if (!read_scaling_lists(&reader, &entry.scaling)) {
            return false;
        }
    }
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_lists_modification;
    }
    const merge = reader.ue();
    if (reader.bit() == 1) {
        flags = flags | types.h265_pps_slice_header_extension;
    }
    if (reader.bit() == 1) {
        if (reader.bit() == 1) {
            return false;
        }
    }
    entry.present = true;
    entry.std.flags = flags;
    entry.std.pps_pic_parameter_set_id = @intCast(id);
    entry.std.pps_seq_parameter_set_id = @intCast(sps_id);
    entry.std.sps_video_parameter_set_id = parameters.sps[sps_id].std.sps_video_parameter_set_id;
    entry.std.num_extra_slice_header_bits = @intCast(extra_bits);
    entry.std.num_ref_idx_l0_default_active_minus1 = @intCast(l0);
    entry.std.num_ref_idx_l1_default_active_minus1 = @intCast(l1);
    entry.std.init_qp_minus26 = @intCast(init_qp);
    entry.std.diff_cu_qp_delta_depth = @intCast(cu_depth);
    entry.std.pps_cb_qp_offset = @intCast(cb_offset);
    entry.std.pps_cr_qp_offset = @intCast(cr_offset);
    entry.std.pps_beta_offset_div2 = @intCast(beta);
    entry.std.pps_tc_offset_div2 = @intCast(tc);
    entry.std.log2_parallel_merge_level_minus2 = @intCast(merge);
    entry.std.num_tile_columns_minus1 = @intCast(columns);
    entry.std.num_tile_rows_minus1 = @intCast(rows);
    if (flags & types.h265_pps_scaling_list_data_present != 0) {
        entry.std.scaling_lists = &entry.scaling;
    }
    return true;
}

pub fn parse_slice(parameters: *const Parameters, nal: []const u8, slice: *Slice) bool {
    if (nal.len < 4) {
        return false;
    }
    var scratch: [1024]u8 = undefined;
    const data = bits.unescape(nal[0..@min(nal.len, 1024)], &scratch);
    slice.* = std.mem.zeroes(Slice);
    slice.nal_type = (data[0] >> 1) & 63;
    const layer = ((@as(u32, data[0]) & 1) << 5) | (data[1] >> 3);
    if (layer != 0) {
        return false;
    }
    slice.temporal_id = (data[1] & 7) -% 1;
    var reader = Reader.init(data[2..]);
    reader.end = reader.data.len * 8;
    slice.first = reader.bit() == 1;
    if (slice.nal_type >= 16 and slice.nal_type <= 23) {
        slice.no_output_of_prior_pics = reader.bit() == 1;
    }
    slice.pps_id = reader.ue();
    if (slice.pps_id >= pps_maximum or !parameters.pps[slice.pps_id].present) {
        return false;
    }
    const pps = &parameters.pps[slice.pps_id];
    slice.sps_id = pps.std.pps_seq_parameter_set_id;
    const sps = &parameters.sps[slice.sps_id];
    if (!slice.first) {
        return false;
    }
    _ = reader.bits(pps.std.num_extra_slice_header_bits);
    slice.slice_type = reader.ue();
    slice.output = true;
    if (pps.std.flags & types.h265_pps_output_flag_present != 0) {
        slice.output = reader.bit() == 1;
    }
    if (sps.std.flags & types.h265_sps_separate_colour_plane != 0) {
        _ = reader.bits(2);
    }
    const idr = slice.nal_type == 19 or slice.nal_type == 20;
    if (!idr) {
        slice.poc_lsb = reader.bits(sps.log2_max_lsb);
        slice.st_sps_flag = reader.bit() == 1;
        if (!slice.st_sps_flag) {
            const start = reader.position;
            if (!read_rps(&reader, sps.sets_count, sps.sets_count, &sps.set_data, &slice.rps, &slice.rps_std)) {
                return false;
            }
            slice.st_bits = @intCast(reader.position - start);
            if (slice.rps_std.flags & 1 != 0) {
                const reference_index = sps.sets_count - (slice.rps_std.delta_idx_minus1 + 1);
                slice.ref_rps_deltas = sps.set_data[reference_index].num_negative + sps.set_data[reference_index].num_positive;
            }
        } else {
            if (sps.sets_count > 1) {
                slice.st_index = reader.bits(bits.ceil_log2(sps.sets_count));
            }
            if (slice.st_index >= sps.sets_count) {
                return false;
            }
            slice.rps = sps.set_data[slice.st_index];
        }
        if (sps.std.flags & types.h265_sps_long_term_ref_pics_present != 0) {
            var from_sps: u32 = 0;
            if (sps.long_term_count > 0) {
                from_sps = reader.ue();
            }
            const from_slice = reader.ue();
            if (from_sps + from_slice > 32) {
                return false;
            }
            slice.lt_count = from_sps + from_slice;
            for (0..slice.lt_count) |index| {
                if (index < from_sps) {
                    var lt_index: u32 = 0;
                    if (sps.long_term_count > 1) {
                        lt_index = reader.bits(bits.ceil_log2(sps.long_term_count));
                    }
                    slice.lt_lsb[index] = sps.long_term.lt_ref_pic_poc_lsb_sps[lt_index];
                    slice.lt_used[index] = (sps.long_term.used_by_curr_pic_lt_sps_flag >> @as(u5, @intCast(lt_index))) & 1 == 1;
                } else {
                    slice.lt_lsb[index] = reader.bits(sps.log2_max_lsb);
                    slice.lt_used[index] = reader.bit() == 1;
                }
                slice.lt_msb_present[index] = reader.bit() == 1;
                var cycle: u32 = 0;
                if (slice.lt_msb_present[index]) {
                    cycle = reader.ue();
                }
                if (index != 0 and index != from_sps) {
                    cycle = cycle + slice.lt_msb_cycle[index - 1];
                }
                slice.lt_msb_cycle[index] = cycle;
            }
        }
    }
    return true;
}

pub const Entry = struct {
    used: bool,
    long_term: bool,
    poc: i32,
};

pub const Picture = struct {
    info: types.H265PictureInfo,
    slot: usize,
    poc: i32,
    output: bool,
    reference: bool,
};

pub const Result = enum { fail, decode, skip };

pub const State = struct {
    slots: [slots_maximum]Entry,
    slot_count: usize,
    first_picture: bool,
    prev_lsb: i32,
    prev_msb: i32,
    no_rasl: bool,
    current_lsb: i32,
    current_msb: i32,
    update_previous: bool,
    pending_slot: usize,
    pending_poc: i32,
};

pub fn reset(state: *State, slot_count: usize) void {
    state.* = std.mem.zeroes(State);
    state.slot_count = @min(slot_count, slots_maximum);
    state.first_picture = true;
}

fn find_short(state: *const State, poc: i32) u8 {
    for (0..state.slot_count) |index| {
        if (state.slots[index].used and !state.slots[index].long_term and state.slots[index].poc == poc) {
            return @intCast(index);
        }
    }
    return no_reference;
}

fn find_long(state: *const State, poc: i32, mask: i32, exact: bool) u8 {
    for (0..state.slot_count) |index| {
        if (!state.slots[index].used) {
            continue;
        }
        const value = if (exact) state.slots[index].poc else (state.slots[index].poc & mask);
        if (value == poc) {
            return @intCast(index);
        }
    }
    return no_reference;
}

pub fn begin_picture(state: *State, parameters: *const Parameters, slice: *const Slice, picture: *Picture) Result {
    const sps = &parameters.sps[slice.sps_id];
    const nal = slice.nal_type;
    const irap = nal >= 16 and nal <= 23;
    const idr = nal == 19 or nal == 20;
    const bla = nal >= 16 and nal <= 18;
    const rasl = nal == 8 or nal == 9;
    const radl = nal == 6 or nal == 7;
    const non_reference = nal <= 14 and nal % 2 == 0;

    if (irap) {
        state.no_rasl = idr or bla or state.first_picture;
    }
    if (rasl and state.no_rasl) {
        return .skip;
    }
    state.first_picture = false;

    const max_lsb: i32 = @as(i32, 1) << @as(u5, @intCast(sps.log2_max_lsb));
    const lsb: i32 = @intCast(slice.poc_lsb);
    var msb: i32 = 0;
    if (!(irap and state.no_rasl)) {
        if (lsb < state.prev_lsb and state.prev_lsb - lsb >= @divTrunc(max_lsb, 2)) {
            msb = state.prev_msb + max_lsb;
        } else if (lsb > state.prev_lsb and lsb - state.prev_lsb > @divTrunc(max_lsb, 2)) {
            msb = state.prev_msb - max_lsb;
        } else {
            msb = state.prev_msb;
        }
    }
    const poc = msb + lsb;
    state.current_lsb = lsb;
    state.current_msb = msb;
    state.update_previous = slice.temporal_id == 0 and !rasl and !radl and !non_reference;

    var before: [8]u8 = undefined;
    var after: [8]u8 = undefined;
    var long: [8]u8 = undefined;
    @memset(&before, no_reference);
    @memset(&after, no_reference);
    @memset(&long, no_reference);
    var keep = std.mem.zeroes([slots_maximum]bool);
    var long_flag = std.mem.zeroes([slots_maximum]bool);

    if (irap and state.no_rasl) {
        for (0..state.slot_count) |index| {
            state.slots[index].used = false;
        }
    } else if (!idr) {
        var before_count: usize = 0;
        var after_count: usize = 0;
        var long_count: usize = 0;
        for (0..slice.lt_count) |index| {
            var target: i32 = @intCast(slice.lt_lsb[index]);
            if (slice.lt_msb_present[index]) {
                target = target + poc - @as(i32, @intCast(slice.lt_msb_cycle[index])) * max_lsb - (poc & (max_lsb - 1));
            }
            const found = find_long(state, target, max_lsb - 1, slice.lt_msb_present[index]);
            if (found != no_reference) {
                keep[found] = true;
                long_flag[found] = true;
                if (slice.lt_used[index] and long_count < 8) {
                    long[long_count] = found;
                    long_count = long_count + 1;
                }
            }
        }
        for (0..slice.rps.num_negative) |index| {
            const found = find_short(state, poc + slice.rps.delta_s0[index]);
            if (found != no_reference and !long_flag[found]) {
                keep[found] = true;
                if (slice.rps.used_s0[index] and before_count < 8) {
                    before[before_count] = found;
                    before_count = before_count + 1;
                }
            }
        }
        for (0..slice.rps.num_positive) |index| {
            const found = find_short(state, poc + slice.rps.delta_s1[index]);
            if (found != no_reference and !long_flag[found]) {
                keep[found] = true;
                if (slice.rps.used_s1[index] and after_count < 8) {
                    after[after_count] = found;
                    after_count = after_count + 1;
                }
            }
        }
        for (0..state.slot_count) |index| {
            if (!keep[index]) {
                state.slots[index].used = false;
            }
            if (long_flag[index]) {
                state.slots[index].long_term = true;
            }
        }
    } else {
        for (0..state.slot_count) |index| {
            state.slots[index].used = false;
        }
    }

    var slot: usize = state.slot_count;
    for (0..state.slot_count) |index| {
        if (!state.slots[index].used) {
            slot = index;
            break;
        }
    }
    if (slot == state.slot_count) {
        return .fail;
    }
    state.pending_slot = slot;
    state.pending_poc = poc;

    var flags: u32 = 0;
    if (irap) {
        flags = flags | types.h265_picture_irap;
    }
    if (idr) {
        flags = flags | types.h265_picture_idr;
    }
    if (!non_reference) {
        flags = flags | types.h265_picture_reference;
    }
    if (slice.st_sps_flag) {
        flags = flags | types.h265_picture_st_rps_sps;
    }
    const pps = &parameters.pps[slice.pps_id];
    picture.info = types.H265PictureInfo{
        .flags = flags,
        .sps_video_parameter_set_id = sps.std.sps_video_parameter_set_id,
        .pps_seq_parameter_set_id = pps.std.pps_seq_parameter_set_id,
        .pps_pic_parameter_set_id = pps.std.pps_pic_parameter_set_id,
        .num_delta_pocs_of_ref_rps_idx = @intCast(slice.ref_rps_deltas),
        .pic_order_cnt_val = poc,
        .num_bits_for_st_ref_pic_set_in_slice = @intCast(slice.st_bits),
        .reserved = 0,
        .ref_pic_set_st_curr_before = before,
        .ref_pic_set_st_curr_after = after,
        .ref_pic_set_lt_curr = long,
    };
    picture.slot = slot;
    picture.poc = poc;
    picture.output = slice.output and !(rasl and state.no_rasl);
    picture.reference = !non_reference;
    return .decode;
}

pub fn end_picture(state: *State) void {
    state.slots[state.pending_slot] = Entry{ .used = true, .long_term = false, .poc = state.pending_poc };
    if (state.update_previous) {
        state.prev_lsb = state.current_lsb;
        state.prev_msb = state.current_msb;
    }
}
