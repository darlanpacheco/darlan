const std = @import("std");
const types = @import("types.zig");
const bits = @import("bits.zig");
const Reader = bits.Reader;

pub const slots_maximum = 9;
pub const none: u8 = 0xFF;
pub const frames_maximum = 8;

pub const State = struct {
    ref_map: [8]u8,
    ref_width: [8]u32,
    ref_height: [8]u32,
    color: types.Vp9ColorConfig,
    loop_filter: types.Vp9LoopFilter,
    segmentation: types.Vp9Segmentation,
    last_width: u32,
    last_height: u32,
    last_show: bool,
    last_intra_only: bool,
    decoded_any: bool,
};

pub const Header = struct {
    show_existing: bool,
    existing_index: u32,
    profile: u32,
    key: bool,
    show_frame: bool,
    error_resilient: bool,
    intra_only: bool,
    reset_frame_context: u32,
    refresh_frame_flags: u32,
    ref_index: [3]u32,
    sign_bias_mask: u32,
    width: u32,
    height: u32,
    high_precision_mv: bool,
    interpolation_filter: u32,
    refresh_frame_context: bool,
    frame_parallel: bool,
    frame_context_idx: u32,
    base_q_idx: u32,
    delta_q_y_dc: i32,
    delta_q_uv_dc: i32,
    delta_q_uv_ac: i32,
    tile_cols_log2: u32,
    tile_rows_log2: u32,
    segmentation_enabled: bool,
    use_prev_frame_mvs: bool,
    uncompressed_size: u32,
    compressed_size: u32,
    info: types.Vp9PictureInfo,
};

pub fn reset(state: *State) void {
    state.* = std.mem.zeroes(State);
    for (0..8) |index| {
        state.ref_map[index] = none;
    }
    state.color.bit_depth = 8;
    state.color.subsampling_x = 1;
    state.color.subsampling_y = 1;
}

fn signed(reader: *Reader, count: u32) i32 {
    const value: i32 = @intCast(reader.bits(count));
    if (reader.bit() == 1) {
        return -value;
    }
    return value;
}

fn past_independence(state: *State) void {
    state.segmentation = std.mem.zeroes(types.Vp9Segmentation);
    state.loop_filter.loop_filter_ref_deltas = .{ 1, 0, -1, -1 };
    state.loop_filter.loop_filter_mode_deltas = .{ 0, 0 };
}

fn color_config(reader: *Reader, profile: u32, state: *State) bool {
    var depth: u32 = 8;
    if (profile >= 2) {
        depth = if (reader.bit() == 1) 12 else 10;
    }
    const space = reader.bits(3);
    state.color.bit_depth = @intCast(depth);
    state.color.color_space = @intCast(space);
    if (space != 7) {
        state.color.flags = reader.bit();
        if (profile == 1 or profile == 3) {
            state.color.subsampling_x = @intCast(reader.bit());
            state.color.subsampling_y = @intCast(reader.bit());
            _ = reader.bit();
        } else {
            state.color.subsampling_x = 1;
            state.color.subsampling_y = 1;
        }
    } else {
        state.color.flags = 1;
        if (profile == 1 or profile == 3) {
            state.color.subsampling_x = 0;
            state.color.subsampling_y = 0;
            _ = reader.bit();
        } else {
            return false;
        }
    }
    return true;
}

fn render_size(reader: *Reader) void {
    if (reader.bit() == 1) {
        _ = reader.bits(16);
        _ = reader.bits(16);
    }
}

pub fn parse(state: *State, data: []const u8, header: *Header) bool {
    if (data.len < 2) {
        return false;
    }
    header.* = std.mem.zeroes(Header);
    var reader = Reader.init(data);
    if (reader.bits(2) != 2) {
        return false;
    }
    const low = reader.bit();
    const high = reader.bit();
    header.profile = (high << 1) + low;
    if (header.profile == 3) {
        _ = reader.bit();
    }
    if (reader.bit() == 1) {
        header.show_existing = true;
        header.existing_index = reader.bits(3);
        return true;
    }
    header.key = reader.bit() == 0;
    header.show_frame = reader.bit() == 1;
    header.error_resilient = reader.bit() == 1;
    if (header.key) {
        if (reader.bits(24) != 0x498342) {
            return false;
        }
        if (!color_config(&reader, header.profile, state)) {
            return false;
        }
        header.width = reader.bits(16) + 1;
        header.height = reader.bits(16) + 1;
        render_size(&reader);
        header.refresh_frame_flags = 0xFF;
    } else {
        if (!header.show_frame) {
            header.intra_only = reader.bit() == 1;
        }
        if (!header.error_resilient) {
            header.reset_frame_context = reader.bits(2);
        }
        if (header.intra_only) {
            if (reader.bits(24) != 0x498342) {
                return false;
            }
            if (header.profile > 0) {
                if (!color_config(&reader, header.profile, state)) {
                    return false;
                }
            } else {
                state.color.bit_depth = 8;
                state.color.color_space = 1;
                state.color.subsampling_x = 1;
                state.color.subsampling_y = 1;
            }
            header.refresh_frame_flags = reader.bits(8);
            header.width = reader.bits(16) + 1;
            header.height = reader.bits(16) + 1;
            render_size(&reader);
        } else {
            header.refresh_frame_flags = reader.bits(8);
            for (0..3) |index| {
                header.ref_index[index] = reader.bits(3);
                if (reader.bit() == 1) {
                    header.sign_bias_mask = header.sign_bias_mask | (@as(u32, 1) << @as(u5, @intCast(index + 1)));
                }
            }
            var found = false;
            for (0..3) |index| {
                if (reader.bit() == 1) {
                    header.width = state.ref_width[header.ref_index[index]];
                    header.height = state.ref_height[header.ref_index[index]];
                    found = true;
                    break;
                }
            }
            if (!found) {
                header.width = reader.bits(16) + 1;
                header.height = reader.bits(16) + 1;
            }
            render_size(&reader);
            header.high_precision_mv = reader.bit() == 1;
            if (reader.bit() == 1) {
                header.interpolation_filter = 4;
            } else {
                const literal = reader.bits(2);
                const map = [4]u32{ 1, 0, 2, 3 };
                header.interpolation_filter = map[literal];
            }
        }
    }
    if (header.width == 0 or header.height == 0) {
        return false;
    }
    if (!header.error_resilient) {
        header.refresh_frame_context = reader.bit() == 1;
        header.frame_parallel = reader.bit() == 1;
    } else {
        header.frame_parallel = true;
    }
    header.frame_context_idx = reader.bits(2);
    const intra = header.key or header.intra_only;
    if (intra or header.error_resilient) {
        past_independence(state);
        header.frame_context_idx = 0;
    }

    state.loop_filter.loop_filter_level = @intCast(reader.bits(6));
    state.loop_filter.loop_filter_sharpness = @intCast(reader.bits(3));
    state.loop_filter.flags = 0;
    state.loop_filter.update_ref_delta = 0;
    state.loop_filter.update_mode_delta = 0;
    if (reader.bit() == 1) {
        state.loop_filter.flags = 1;
        if (reader.bit() == 1) {
            state.loop_filter.flags = 3;
            for (0..4) |index| {
                if (reader.bit() == 1) {
                    state.loop_filter.update_ref_delta = state.loop_filter.update_ref_delta | (@as(u8, 1) << @as(u3, @intCast(index)));
                    state.loop_filter.loop_filter_ref_deltas[index] = @intCast(signed(&reader, 6));
                }
            }
            for (0..2) |index| {
                if (reader.bit() == 1) {
                    state.loop_filter.update_mode_delta = state.loop_filter.update_mode_delta | (@as(u8, 1) << @as(u3, @intCast(index)));
                    state.loop_filter.loop_filter_mode_deltas[index] = @intCast(signed(&reader, 6));
                }
            }
        }
    }

    header.base_q_idx = reader.bits(8);
    if (reader.bit() == 1) {
        header.delta_q_y_dc = signed(&reader, 4);
    }
    if (reader.bit() == 1) {
        header.delta_q_uv_dc = signed(&reader, 4);
    }
    if (reader.bit() == 1) {
        header.delta_q_uv_ac = signed(&reader, 4);
    }

    const segmentation = &state.segmentation;
    segmentation.flags = 0;
    header.segmentation_enabled = reader.bit() == 1;
    if (header.segmentation_enabled) {
        if (reader.bit() == 1) {
            segmentation.flags = segmentation.flags | 1;
            for (0..7) |index| {
                segmentation.segmentation_tree_probs[index] = if (reader.bit() == 1) @intCast(reader.bits(8)) else 255;
            }
            const temporal = reader.bit();
            if (temporal == 1) {
                segmentation.flags = segmentation.flags | 2;
            }
            for (0..3) |index| {
                segmentation.segmentation_pred_prob[index] = 255;
                if (temporal == 1 and reader.bit() == 1) {
                    segmentation.segmentation_pred_prob[index] = @intCast(reader.bits(8));
                }
            }
        }
        if (reader.bit() == 1) {
            segmentation.flags = segmentation.flags | 4;
            if (reader.bit() == 1) {
                segmentation.flags = segmentation.flags | 8;
            }
            segmentation.feature_enabled = std.mem.zeroes([8]u8);
            segmentation.feature_data = std.mem.zeroes([8][4]i16);
            const feature_bits = [4]u32{ 8, 6, 2, 0 };
            for (0..8) |segment| {
                for (0..4) |feature| {
                    if (reader.bit() == 1) {
                        segmentation.feature_enabled[segment] = segmentation.feature_enabled[segment] | (@as(u8, 1) << @as(u3, @intCast(feature)));
                        var value: i32 = @intCast(reader.bits(feature_bits[feature]));
                        if (feature < 2 and reader.bit() == 1) {
                            value = -value;
                        }
                        segmentation.feature_data[segment][feature] = @intCast(value);
                    }
                }
            }
        }
    }

    const columns8 = (header.width + 7) >> 3;
    const superblocks = (columns8 + 7) >> 3;
    var minimum: u32 = 0;
    for (0..8) |_| {
        if ((@as(u32, 64) << @as(u5, @intCast(minimum))) >= superblocks) {
            break;
        }
        minimum = minimum + 1;
    }
    var maximum: u32 = 1;
    for (0..8) |_| {
        if ((superblocks >> @as(u5, @intCast(maximum))) < 4) {
            break;
        }
        maximum = maximum + 1;
    }
    maximum = maximum - 1;
    header.tile_cols_log2 = minimum;
    for (0..8) |_| {
        if (header.tile_cols_log2 >= maximum) {
            break;
        }
        if (reader.bit() == 1) {
            header.tile_cols_log2 = header.tile_cols_log2 + 1;
        } else {
            break;
        }
    }
    header.tile_rows_log2 = reader.bit();
    if (header.tile_rows_log2 == 1) {
        header.tile_rows_log2 = header.tile_rows_log2 + reader.bit();
    }

    header.compressed_size = reader.bits(16);
    if (header.compressed_size == 0) {
        return false;
    }
    header.uncompressed_size = @intCast((reader.position + 7) / 8);

    header.use_prev_frame_mvs = state.decoded_any and !header.error_resilient and header.width == state.last_width and header.height == state.last_height and !state.last_intra_only and state.last_show;

    var flags: u32 = 0;
    if (header.error_resilient) {
        flags = flags | types.vp9_picture_error_resilient;
    }
    if (header.intra_only) {
        flags = flags | types.vp9_picture_intra_only;
    }
    if (header.high_precision_mv) {
        flags = flags | types.vp9_picture_high_precision_mv;
    }
    if (header.refresh_frame_context) {
        flags = flags | types.vp9_picture_refresh_frame_context;
    }
    if (header.frame_parallel) {
        flags = flags | types.vp9_picture_frame_parallel;
    }
    if (header.segmentation_enabled) {
        flags = flags | types.vp9_picture_segmentation_enabled;
    }
    if (header.show_frame) {
        flags = flags | types.vp9_picture_show_frame;
    }
    if (header.use_prev_frame_mvs) {
        flags = flags | types.vp9_picture_use_prev_frame_mvs;
    }
    header.info = types.Vp9PictureInfo{
        .flags = flags,
        .profile = @intCast(header.profile),
        .frame_type = if (header.key) 0 else 1,
        .frame_context_idx = @intCast(header.frame_context_idx),
        .reset_frame_context = @intCast(header.reset_frame_context),
        .refresh_frame_flags = @intCast(header.refresh_frame_flags),
        .ref_frame_sign_bias_mask = @intCast(header.sign_bias_mask),
        .interpolation_filter = @intCast(header.interpolation_filter),
        .base_q_idx = @intCast(header.base_q_idx),
        .delta_q_y_dc = @intCast(header.delta_q_y_dc),
        .delta_q_uv_dc = @intCast(header.delta_q_uv_dc),
        .delta_q_uv_ac = @intCast(header.delta_q_uv_ac),
        .tile_cols_log2 = @intCast(header.tile_cols_log2),
        .tile_rows_log2 = @intCast(header.tile_rows_log2),
        .reserved1 = .{ 0, 0, 0 },
        .color_config = &state.color,
        .loop_filter = &state.loop_filter,
        .segmentation = &state.segmentation,
    };
    return true;
}

pub fn free_slot(state: *const State) u8 {
    for (0..slots_maximum) |slot| {
        var used = false;
        for (0..8) |index| {
            if (state.ref_map[index] == slot) {
                used = true;
            }
        }
        if (!used) {
            return @intCast(slot);
        }
    }
    return none;
}

pub fn end_frame(state: *State, header: *const Header, slot: u8) void {
    for (0..8) |index| {
        if ((header.refresh_frame_flags >> @as(u3, @intCast(index))) & 1 != 0) {
            state.ref_map[index] = slot;
            state.ref_width[index] = header.width;
            state.ref_height[index] = header.height;
        }
    }
    state.last_width = header.width;
    state.last_height = header.height;
    state.last_show = header.show_frame;
    state.last_intra_only = header.intra_only;
    state.decoded_any = true;
}

pub fn end_existing(state: *State) void {
    state.last_show = true;
}

pub const Part = struct {
    offset: usize,
    size: usize,
};

pub fn split(packet: []const u8, parts: *[frames_maximum]Part) usize {
    if (packet.len == 0) {
        return 0;
    }
    const marker = packet[packet.len - 1];
    if (marker & 0xE0 == 0xC0) {
        const count: usize = (marker & 7) + 1;
        const magnitude: usize = ((marker >> 3) & 3) + 1;
        const index_size = 2 + magnitude * count;
        if (packet.len >= index_size and packet[packet.len - index_size] == marker) {
            var offset: usize = 0;
            var produced: usize = 0;
            for (0..count) |frame| {
                var size: usize = 0;
                for (0..magnitude) |byte| {
                    size = size | (@as(usize, packet[packet.len - index_size + 1 + frame * magnitude + byte]) << @as(u6, @intCast(byte * 8)));
                }
                if (offset + size > packet.len - index_size) {
                    return produced;
                }
                if (size > 0) {
                    parts[produced] = Part{ .offset = offset, .size = size };
                    produced = produced + 1;
                }
                offset = offset + size;
            }
            return produced;
        }
    }
    parts[0] = Part{ .offset = 0, .size = packet.len };
    return 1;
}
