pub const TRIANGLE_FLIP: u8 = 1 << 0;
pub const TRIANGLE_DO_OFFSET: u8 = 1 << 1;
pub const TRIANGLE_SKIP_XFRAC: u8 = 1 << 2;
pub const TRIANGLE_INTERLACE_FIELD: u8 = 1 << 3;
pub const TRIANGLE_INTERLACE_KEEP_ODD: u8 = 1 << 4;
pub const TRIANGLE_DISABLE_UPSCALING: u8 = 1 << 5;
pub const TRIANGLE_NATIVE_LOD: u8 = 1 << 6;
pub const TRIANGLE_FILL_COPY_RASTER: u8 = 1 << 7;

pub const R_INTERLACE_FIELD: u32 = 1 << 0;
pub const R_INTERLACE_KEEP_ODD: u32 = 1 << 1;
pub const R_AA: u32 = 1 << 2;
pub const R_PERSPECTIVE_CORRECT: u32 = 1 << 3;
pub const R_TLUT: u32 = 1 << 4;
pub const R_TLUT_TYPE: u32 = 1 << 5;
pub const R_CVG_TIMES_ALPHA: u32 = 1 << 6;
pub const R_ALPHA_CVG_SELECT: u32 = 1 << 7;
pub const R_MULTI_CYCLE: u32 = 1 << 8;
pub const R_TEX_LOD_ENABLE: u32 = 1 << 9;
pub const R_SHARPEN_LOD_ENABLE: u32 = 1 << 10;
pub const R_DETAIL_LOD_ENABLE: u32 = 1 << 11;
pub const R_FILL: u32 = 1 << 12;
pub const R_COPY: u32 = 1 << 13;
pub const R_SAMPLE_MODE: u32 = 1 << 14;
pub const R_ALPHA_TEST: u32 = 1 << 15;
pub const R_ALPHA_TEST_DITHER: u32 = 1 << 16;
pub const R_SAMPLE_MID_TEXEL: u32 = 1 << 17;
pub const R_USES_TEXEL0: u32 = 1 << 18;
pub const R_USES_TEXEL1: u32 = 1 << 19;
pub const R_USES_LOD: u32 = 1 << 20;
pub const R_USES_PIPELINED_TEXEL1: u32 = 1 << 21;
pub const R_CONVERT_ONE: u32 = 1 << 22;
pub const R_BILERP_0: u32 = 1 << 23;
pub const R_BILERP_1: u32 = 1 << 24;
pub const R_NEED_NOISE_DUAL: u32 = 1 << 25;
pub const R_NEED_NOISE: u32 = 1 << 28;
pub const R_USE_STATIC_TEXTURE_SIZE_FORMAT: u32 = 1 << 29;

pub const D_DEPTH_TEST: u32 = 1 << 0;
pub const D_DEPTH_UPDATE: u32 = 1 << 1;
pub const D_FORCE_BLEND: u32 = 1 << 3;
pub const D_IMAGE_READ_ENABLE: u32 = 1 << 4;
pub const D_COLOR_ON_COVERAGE: u32 = 1 << 5;
pub const D_MULTI_CYCLE: u32 = 1 << 6;
pub const D_AA: u32 = 1 << 7;
pub const D_DITHER_ENABLE: u32 = 1 << 8;

pub const TILE_CLAMP_S: u8 = 1 << 0;
pub const TILE_MIRROR_S: u8 = 1 << 1;
pub const TILE_CLAMP_T: u8 = 1 << 2;
pub const TILE_MIRROR_T: u8 = 1 << 3;

pub const FB_I4: u32 = 0;
pub const FB_I8: u32 = 1;
pub const FB_RGBA5551: u32 = 2;
pub const FB_IA88: u32 = 3;
pub const FB_RGBA8888: u32 = 4;

pub const UPLOAD_TILE: u32 = 0;
pub const UPLOAD_TLUT: u32 = 1;
pub const UPLOAD_BLOCK: u32 = 2;

pub const FMT_RGBA: u8 = 0;
pub const FMT_YUV: u8 = 1;
pub const FMT_CI: u8 = 2;
pub const FMT_IA: u8 = 3;
pub const FMT_I: u8 = 4;

pub const SIZE_4: u8 = 0;
pub const SIZE_8: u8 = 1;
pub const SIZE_16: u8 = 2;
pub const SIZE_32: u8 = 3;

pub const MAX_PRIMITIVES: u32 = 256;
pub const MAX_STATIC_STATES: u32 = 64;
pub const MAX_DEPTH_BLEND_STATES: u32 = 64;
pub const MAX_TILE_INFO_STATES: u32 = 256;
pub const MAX_TMEM_INSTANCES: u32 = 256;
pub const MAX_SPAN_SETUPS: u32 = 32 * 1024;
pub const MAX_WIDTH: u32 = 1024;
pub const MAX_HEIGHT: u32 = 1024;
pub const MAX_TILE_INSTANCES: u32 = 0x8000;
pub const WORKGROUP_SIZE: u32 = 64;

pub const TriangleSetup = extern struct {
    xh: i32 = 0,
    xm: i32 = 0,
    xl: i32 = 0,
    yh: i16 = 0,
    ym: i16 = 0,
    dxhdy: i32 = 0,
    dxmdy: i32 = 0,
    dxldy: i32 = 0,
    yl: i16 = 0,
    flags: u8 = 0,
    tile: u8 = 0,
};

pub const AttributeSetup = extern struct {
    r: i32 = 0,
    g: i32 = 0,
    b: i32 = 0,
    a: i32 = 0,
    drdx: i32 = 0,
    dgdx: i32 = 0,
    dbdx: i32 = 0,
    dadx: i32 = 0,
    drde: i32 = 0,
    dgde: i32 = 0,
    dbde: i32 = 0,
    dade: i32 = 0,
    drdy: i32 = 0,
    dgdy: i32 = 0,
    dbdy: i32 = 0,
    dady: i32 = 0,
    s: i32 = 0,
    t: i32 = 0,
    z: i32 = 0,
    w: i32 = 0,
    dsdx: i32 = 0,
    dtdx: i32 = 0,
    dzdx: i32 = 0,
    dwdx: i32 = 0,
    dsde: i32 = 0,
    dtde: i32 = 0,
    dzde: i32 = 0,
    dwde: i32 = 0,
    dsdy: i32 = 0,
    dtdy: i32 = 0,
    dzdy: i32 = 0,
    dwdy: i32 = 0,
};

pub const ConstantCombinerInputs = extern struct {
    muladd: [4]u8 = @splat(0),
    mulsub: [4]u8 = @splat(0),
    mul: [4]u8 = @splat(0),
    add: [4]u8 = @splat(0),
};

pub const DerivedSetup = extern struct {
    constants: [2]ConstantCombinerInputs = @splat(.{}),
    fog_color: [4]u8 = @splat(0),
    blend_color: [4]u8 = @splat(0),
    fill_color: u32 = 0,
    dz: u16 = 0,
    dz_compressed: u8 = 0,
    min_lod: u8 = 0,
    convert_factors: [4]i16 = @splat(0),
};

pub const ScissorState = extern struct {
    xlo: u32 = 0,
    ylo: u32 = 0,
    xhi: u32 = 0,
    yhi: u32 = 0,
};

pub const CombinerInputs = extern struct {
    rgb_muladd: u8 = 0,
    rgb_mulsub: u8 = 0,
    rgb_mul: u8 = 0,
    rgb_add: u8 = 0,
    alpha_muladd: u8 = 0,
    alpha_mulsub: u8 = 0,
    alpha_mul: u8 = 0,
    alpha_add: u8 = 0,
};

pub const StaticRasterizationState = extern struct {
    combiner: [2]CombinerInputs = @splat(.{}),
    flags: u32 = 0,
    dither: u32 = 0,
    texture_size: u32 = 0,
    texture_fmt: u32 = 0,
};

pub const BlendModes = extern struct {
    blend_1a: u8 = 0,
    blend_1b: u8 = 0,
    blend_2a: u8 = 0,
    blend_2b: u8 = 0,
};

pub const DepthBlendState = extern struct {
    blend_cycles: [2]BlendModes = @splat(.{}),
    flags: u32 = 0,
    coverage_mode: u8 = 0,
    z_mode: u8 = 0,
    padding: [2]u8 = @splat(0),
};

pub const InstanceIndices = extern struct {
    static_index: u8 = 0,
    depth_blend_index: u8 = 0,
    tile_instance_index: u8 = 0,
    padding: [5]u8 = @splat(0),
    tile_indices: [8]u8 = @splat(0),
};

pub const TileSize = extern struct {
    slo: u32 = 0,
    shi: u32 = 0,
    tlo: u32 = 0,
    thi: u32 = 0,
};

pub const TileMeta = extern struct {
    offset: u32 = 0,
    stride: u32 = 0,
    fmt: u8 = FMT_RGBA,
    size: u8 = SIZE_16,
    palette: u8 = 0,
    mask_s: u8 = 0,
    shift_s: u8 = 0,
    mask_t: u8 = 0,
    shift_t: u8 = 0,
    flags: u8 = 0,
};

pub const TileInfo = extern struct {
    size: TileSize = .{},
    meta: TileMeta = .{},
};

pub const UploadInfo = extern struct {
    width: i32 = 0,
    height: i32 = 0,
    min_t_mod: f32 = 0,
    max_t_mod: f32 = 0,
    vram_addr: i32 = 0,
    vram_width: i32 = 0,
    vram_size: i32 = 0,
    vram_effective_width: i32 = 0,
    tmem_offset: i32 = 0,
    tmem_stride_words: i32 = 0,
    tmem_size: i32 = 0,
    tmem_fmt: i32 = 0,
    mode: i32 = 0,
    inv_tmem_stride_words: f32 = 0,
    dxt: i32 = 0,
    padding: i32 = 0,
};

pub const SpanInfoOffsets = extern struct {
    offset: i32 = 0,
    ylo: i32 = 0,
    yhi: i32 = 0,
    padding: i32 = 0,
};

pub const SpanInterpolationJob = extern struct {
    primitive_index: u16 = 0,
    base_y: u16 = 0,
    max_y: u16 = 0,
    padding: u16 = 0,
};

pub const GlobalFBInfo = extern struct {
    dx_shift: u32 = 0,
    dx_mask: u32 = 0,
    fb_size: u32 = 0,
    base_primitive_index: u32 = 0,
};

pub const GlobalState = extern struct {
    addr_index: u32 = 0,
    depth_addr_index: u32 = 0,
    fb_width: u32 = 0,
    fb_height: u32 = 0,
    group_mask: u32 = 0,
};

pub const BinningPush = extern struct {
    width: u32 = 0,
    height: u32 = 0,
    num_primitives: u32 = 0,
};

pub const LoadTileInfo = struct {
    tex_addr: u32 = 0,
    tex_width: u32 = 0,
    slo: u32 = 0,
    tlo: u32 = 0,
    shi: u32 = 0,
    thi: u32 = 0,
    fmt: u8 = 0,
    size: u8 = 0,
    mode: u32 = 0,
};

pub const Constants = struct {
    blend_color: u32 = 0,
    fog_color: u32 = 0,
    env_color: u32 = 0,
    primitive_color: u32 = 0,
    fill_color: u32 = 0,
    min_level: u8 = 0,
    prim_lod_frac: u8 = 0,
    prim_depth: i32 = 0,
    prim_dz: u16 = 0,
    convert: [6]u16 = @splat(0),
    key_center: [3]u8 = @splat(0),
    key_scale: [3]u8 = @splat(0),
    use_prim_depth: bool = false,
};
