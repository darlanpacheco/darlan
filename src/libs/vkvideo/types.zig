pub const ScalingLists = extern struct {
    present_mask: u16,
    default_mask: u16,
    list4: [6][16]u8,
    list8: [6][64]u8,
};

pub const Sps = extern struct {
    flags: u32,
    profile_idc: i32,
    level_idc: i32,
    chroma_format_idc: i32,
    seq_parameter_set_id: u8,
    bit_depth_luma_minus8: u8,
    bit_depth_chroma_minus8: u8,
    log2_max_frame_num_minus4: u8,
    pic_order_cnt_type: i32,
    offset_for_non_ref_pic: i32,
    offset_for_top_to_bottom_field: i32,
    log2_max_pic_order_cnt_lsb_minus4: u8,
    num_ref_frames_in_pic_order_cnt_cycle: u8,
    max_num_ref_frames: u8,
    reserved1: u8,
    pic_width_in_mbs_minus1: u32,
    pic_height_in_map_units_minus1: u32,
    frame_crop_left_offset: u32,
    frame_crop_right_offset: u32,
    frame_crop_top_offset: u32,
    frame_crop_bottom_offset: u32,
    reserved2: u32,
    offset_for_ref_frame: ?[*]const i32,
    scaling_lists: ?*const ScalingLists,
    vui: ?*const anyopaque,
};

pub const Pps = extern struct {
    flags: u32,
    seq_parameter_set_id: u8,
    pic_parameter_set_id: u8,
    num_ref_idx_l0_default_active_minus1: u8,
    num_ref_idx_l1_default_active_minus1: u8,
    weighted_bipred_idc: i32,
    pic_init_qp_minus26: i8,
    pic_init_qs_minus26: i8,
    chroma_qp_index_offset: i8,
    second_chroma_qp_index_offset: i8,
    scaling_lists: ?*const ScalingLists,
};

pub const PictureInfo = extern struct {
    flags: u32,
    seq_parameter_set_id: u8,
    pic_parameter_set_id: u8,
    reserved1: u8,
    reserved2: u8,
    frame_num: u16,
    idr_pic_id: u16,
    pic_order_cnt: [2]i32,
};

pub const ReferenceInfo = extern struct {
    flags: u32,
    frame_num: u16,
    reserved: u16,
    pic_order_cnt: [2]i32,
};

pub const sps_direct_8x8_inference: u32 = 1 << 6;
pub const sps_mb_adaptive_frame_field: u32 = 1 << 7;
pub const sps_frame_mbs_only: u32 = 1 << 8;
pub const sps_delta_pic_order_always_zero: u32 = 1 << 9;
pub const sps_separate_colour_plane: u32 = 1 << 10;
pub const sps_gaps_in_frame_num: u32 = 1 << 11;
pub const sps_qpprime_bypass: u32 = 1 << 12;
pub const sps_frame_cropping: u32 = 1 << 13;
pub const sps_scaling_matrix_present: u32 = 1 << 14;
pub const sps_vui_present: u32 = 1 << 15;

pub const pps_transform_8x8: u32 = 1 << 0;
pub const pps_redundant_pic_cnt: u32 = 1 << 1;
pub const pps_constrained_intra: u32 = 1 << 2;
pub const pps_deblocking_control: u32 = 1 << 3;
pub const pps_weighted_pred: u32 = 1 << 4;
pub const pps_bottom_field_pic_order: u32 = 1 << 5;
pub const pps_entropy_coding: u32 = 1 << 6;
pub const pps_scaling_matrix_present: u32 = 1 << 7;

pub const picture_field: u32 = 1 << 0;
pub const picture_intra: u32 = 1 << 1;
pub const picture_idr: u32 = 1 << 2;
pub const picture_bottom_field: u32 = 1 << 3;
pub const picture_reference: u32 = 1 << 4;

pub const reference_top_field: u32 = 1 << 0;
pub const reference_bottom_field: u32 = 1 << 1;
pub const reference_long_term: u32 = 1 << 2;

pub const H265DecPicBufMgr = extern struct {
    max_latency_increase_plus1: [7]u32,
    max_dec_pic_buffering_minus1: [7]u8,
    max_num_reorder_pics: [7]u8,
};

pub const H265ProfileTierLevel = extern struct {
    flags: u32,
    general_profile_idc: i32,
    general_level_idc: i32,
};

pub const H265Vps = extern struct {
    flags: u32,
    vps_video_parameter_set_id: u8,
    vps_max_sub_layers_minus1: u8,
    reserved1: u8,
    reserved2: u8,
    vps_num_units_in_tick: u32,
    vps_time_scale: u32,
    vps_num_ticks_poc_diff_one_minus1: u32,
    reserved3: u32,
    dec_pic_buf_mgr: ?*const H265DecPicBufMgr,
    hrd: ?*const anyopaque,
    profile_tier_level: ?*const H265ProfileTierLevel,
};

pub const H265ScalingLists = extern struct {
    list4: [6][16]u8,
    list8: [6][64]u8,
    list16: [6][64]u8,
    list32: [2][64]u8,
    dc16: [6]u8,
    dc32: [2]u8,
};

pub const H265ShortTermRefPicSet = extern struct {
    flags: u32,
    delta_idx_minus1: u32,
    use_delta_flag: u16,
    abs_delta_rps_minus1: u16,
    used_by_curr_pic_flag: u16,
    used_by_curr_pic_s0_flag: u16,
    used_by_curr_pic_s1_flag: u16,
    reserved1: u16,
    reserved2: u8,
    reserved3: u8,
    num_negative_pics: u8,
    num_positive_pics: u8,
    delta_poc_s0_minus1: [16]u16,
    delta_poc_s1_minus1: [16]u16,
};

pub const H265LongTermRefPicsSps = extern struct {
    used_by_curr_pic_lt_sps_flag: u32,
    lt_ref_pic_poc_lsb_sps: [32]u32,
};

pub const H265Sps = extern struct {
    flags: u32,
    chroma_format_idc: i32,
    pic_width_in_luma_samples: u32,
    pic_height_in_luma_samples: u32,
    sps_video_parameter_set_id: u8,
    sps_max_sub_layers_minus1: u8,
    sps_seq_parameter_set_id: u8,
    bit_depth_luma_minus8: u8,
    bit_depth_chroma_minus8: u8,
    log2_max_pic_order_cnt_lsb_minus4: u8,
    log2_min_luma_coding_block_size_minus3: u8,
    log2_diff_max_min_luma_coding_block_size: u8,
    log2_min_luma_transform_block_size_minus2: u8,
    log2_diff_max_min_luma_transform_block_size: u8,
    max_transform_hierarchy_depth_inter: u8,
    max_transform_hierarchy_depth_intra: u8,
    num_short_term_ref_pic_sets: u8,
    num_long_term_ref_pics_sps: u8,
    pcm_sample_bit_depth_luma_minus1: u8,
    pcm_sample_bit_depth_chroma_minus1: u8,
    log2_min_pcm_luma_coding_block_size_minus3: u8,
    log2_diff_max_min_pcm_luma_coding_block_size: u8,
    reserved1: u8,
    reserved2: u8,
    palette_max_size: u8,
    delta_palette_max_predictor_size: u8,
    motion_vector_resolution_control_idc: u8,
    sps_num_palette_predictor_initializers_minus1: u8,
    conf_win_left_offset: u32,
    conf_win_right_offset: u32,
    conf_win_top_offset: u32,
    conf_win_bottom_offset: u32,
    profile_tier_level: ?*const H265ProfileTierLevel,
    dec_pic_buf_mgr: ?*const H265DecPicBufMgr,
    scaling_lists: ?*const H265ScalingLists,
    short_term_ref_pic_set: ?[*]const H265ShortTermRefPicSet,
    long_term_ref_pics_sps: ?*const H265LongTermRefPicsSps,
    vui: ?*const anyopaque,
    predictor_palette_entries: ?*const anyopaque,
};

pub const H265Pps = extern struct {
    flags: u32,
    pps_pic_parameter_set_id: u8,
    pps_seq_parameter_set_id: u8,
    sps_video_parameter_set_id: u8,
    num_extra_slice_header_bits: u8,
    num_ref_idx_l0_default_active_minus1: u8,
    num_ref_idx_l1_default_active_minus1: u8,
    init_qp_minus26: i8,
    diff_cu_qp_delta_depth: u8,
    pps_cb_qp_offset: i8,
    pps_cr_qp_offset: i8,
    pps_beta_offset_div2: i8,
    pps_tc_offset_div2: i8,
    log2_parallel_merge_level_minus2: u8,
    log2_max_transform_skip_block_size_minus2: u8,
    diff_cu_chroma_qp_offset_depth: u8,
    chroma_qp_offset_list_len_minus1: u8,
    cb_qp_offset_list: [6]i8,
    cr_qp_offset_list: [6]i8,
    log2_sao_offset_scale_luma: u8,
    log2_sao_offset_scale_chroma: u8,
    pps_act_y_qp_offset_plus5: i8,
    pps_act_cb_qp_offset_plus5: i8,
    pps_act_cr_qp_offset_plus3: i8,
    pps_num_palette_predictor_initializers: u8,
    luma_bit_depth_entry_minus8: u8,
    chroma_bit_depth_entry_minus8: u8,
    num_tile_columns_minus1: u8,
    num_tile_rows_minus1: u8,
    reserved1: u8,
    reserved2: u8,
    column_width_minus1: [19]u16,
    row_height_minus1: [21]u16,
    reserved3: u32,
    scaling_lists: ?*const H265ScalingLists,
    predictor_palette_entries: ?*const anyopaque,
};

pub const H265PictureInfo = extern struct {
    flags: u32,
    sps_video_parameter_set_id: u8,
    pps_seq_parameter_set_id: u8,
    pps_pic_parameter_set_id: u8,
    num_delta_pocs_of_ref_rps_idx: u8,
    pic_order_cnt_val: i32,
    num_bits_for_st_ref_pic_set_in_slice: u16,
    reserved: u16,
    ref_pic_set_st_curr_before: [8]u8,
    ref_pic_set_st_curr_after: [8]u8,
    ref_pic_set_lt_curr: [8]u8,
};

pub const H265ReferenceInfo = extern struct {
    flags: u32,
    pic_order_cnt_val: i32,
};

pub const h265_sps_temporal_id_nesting: u32 = 1 << 0;
pub const h265_sps_separate_colour_plane: u32 = 1 << 1;
pub const h265_sps_conformance_window: u32 = 1 << 2;
pub const h265_sps_sub_layer_ordering_info: u32 = 1 << 3;
pub const h265_sps_scaling_list_enabled: u32 = 1 << 4;
pub const h265_sps_scaling_list_data_present: u32 = 1 << 5;
pub const h265_sps_amp_enabled: u32 = 1 << 6;
pub const h265_sps_sao_enabled: u32 = 1 << 7;
pub const h265_sps_pcm_enabled: u32 = 1 << 8;
pub const h265_sps_pcm_loop_filter_disabled: u32 = 1 << 9;
pub const h265_sps_long_term_ref_pics_present: u32 = 1 << 10;
pub const h265_sps_temporal_mvp_enabled: u32 = 1 << 11;
pub const h265_sps_strong_intra_smoothing: u32 = 1 << 12;
pub const h265_sps_vui_present: u32 = 1 << 13;

pub const h265_pps_dependent_slice_segments: u32 = 1 << 0;
pub const h265_pps_output_flag_present: u32 = 1 << 1;
pub const h265_pps_sign_data_hiding: u32 = 1 << 2;
pub const h265_pps_cabac_init_present: u32 = 1 << 3;
pub const h265_pps_constrained_intra_pred: u32 = 1 << 4;
pub const h265_pps_transform_skip: u32 = 1 << 5;
pub const h265_pps_cu_qp_delta: u32 = 1 << 6;
pub const h265_pps_slice_chroma_qp_offsets: u32 = 1 << 7;
pub const h265_pps_weighted_pred: u32 = 1 << 8;
pub const h265_pps_weighted_bipred: u32 = 1 << 9;
pub const h265_pps_transquant_bypass: u32 = 1 << 10;
pub const h265_pps_tiles: u32 = 1 << 11;
pub const h265_pps_entropy_coding_sync: u32 = 1 << 12;
pub const h265_pps_uniform_spacing: u32 = 1 << 13;
pub const h265_pps_loop_filter_across_tiles: u32 = 1 << 14;
pub const h265_pps_loop_filter_across_slices: u32 = 1 << 15;
pub const h265_pps_deblocking_control: u32 = 1 << 16;
pub const h265_pps_deblocking_override: u32 = 1 << 17;
pub const h265_pps_deblocking_disabled: u32 = 1 << 18;
pub const h265_pps_scaling_list_data_present: u32 = 1 << 19;
pub const h265_pps_lists_modification: u32 = 1 << 20;
pub const h265_pps_slice_header_extension: u32 = 1 << 21;
pub const h265_pps_extension_present: u32 = 1 << 22;

pub const h265_picture_irap: u32 = 1 << 0;
pub const h265_picture_idr: u32 = 1 << 1;
pub const h265_picture_reference: u32 = 1 << 2;
pub const h265_picture_st_rps_sps: u32 = 1 << 3;

pub const h265_reference_long_term: u32 = 1 << 0;

pub const Vp9ColorConfig = extern struct {
    flags: u32,
    bit_depth: u8,
    subsampling_x: u8,
    subsampling_y: u8,
    reserved1: u8,
    color_space: i32,
};

pub const Vp9LoopFilter = extern struct {
    flags: u32,
    loop_filter_level: u8,
    loop_filter_sharpness: u8,
    update_ref_delta: u8,
    loop_filter_ref_deltas: [4]i8,
    update_mode_delta: u8,
    loop_filter_mode_deltas: [2]i8,
};

pub const Vp9Segmentation = extern struct {
    flags: u32,
    segmentation_tree_probs: [7]u8,
    segmentation_pred_prob: [3]u8,
    feature_enabled: [8]u8,
    feature_data: [8][4]i16,
};

pub const Vp9PictureInfo = extern struct {
    flags: u32,
    profile: i32,
    frame_type: i32,
    frame_context_idx: u8,
    reset_frame_context: u8,
    refresh_frame_flags: u8,
    ref_frame_sign_bias_mask: u8,
    interpolation_filter: i32,
    base_q_idx: u8,
    delta_q_y_dc: i8,
    delta_q_uv_dc: i8,
    delta_q_uv_ac: i8,
    tile_cols_log2: u8,
    tile_rows_log2: u8,
    reserved1: [3]u16,
    color_config: ?*const Vp9ColorConfig,
    loop_filter: ?*const Vp9LoopFilter,
    segmentation: ?*const Vp9Segmentation,
};

pub const vp9_picture_error_resilient: u32 = 1 << 0;
pub const vp9_picture_intra_only: u32 = 1 << 1;
pub const vp9_picture_high_precision_mv: u32 = 1 << 2;
pub const vp9_picture_refresh_frame_context: u32 = 1 << 3;
pub const vp9_picture_frame_parallel: u32 = 1 << 4;
pub const vp9_picture_segmentation_enabled: u32 = 1 << 5;
pub const vp9_picture_show_frame: u32 = 1 << 6;
pub const vp9_picture_use_prev_frame_mvs: u32 = 1 << 7;
