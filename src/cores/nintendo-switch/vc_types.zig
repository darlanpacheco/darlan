pub const NUM_RT: usize = 8;
pub const MAX_MIP_LEVELS: usize = 16;

pub const NULL_ID: u32 = 0;
pub const INVALID_ID: u32 = 0xFFFFFFFF;
pub const CORRUPT_ID: u32 = 0xFFFFFFFE;

pub const ImageType = enum(u32) { e1d, e2d, e3d, linear, buffer };

pub const ImageViewType = enum(u32) { e1d, e2d, cube, e3d, e1d_array, e2d_array, cube_array, rect, buffer };

pub const NUM_IMAGE_VIEW_TYPES: usize = 9;

pub const RELAXED_SIZE: u32 = 1 << 0;
pub const RELAXED_FORMAT: u32 = 1 << 1;
pub const RELAXED_SAMPLES: u32 = 1 << 2;
pub const RELAXED_FORCE_BROKEN_VIEWS: u32 = 1 << 3;

pub const Offset2D = struct { x: i32 = 0, y: i32 = 0 };
pub const Offset3D = struct { x: i32 = 0, y: i32 = 0, z: i32 = 0 };
pub const Region2D = struct { start: Offset2D = .{}, end: Offset2D = .{} };
pub const Extent2D = struct { width: u32 = 0, height: u32 = 0 };
pub const Extent3D = struct { width: u32 = 0, height: u32 = 0, depth: u32 = 0 };

pub const SubresourceLayers = struct { base_level: i32 = 0, base_layer: i32 = 0, num_layers: i32 = 1 };
pub const SubresourceBase = struct { level: i32 = 0, layer: i32 = 0 };
pub const SubresourceExtent = struct { levels: i32 = 1, layers: i32 = 1 };
pub const SubresourceRange = struct { base: SubresourceBase = .{}, extent: SubresourceExtent = .{} };

pub const ImageCopy = struct {
    src_subresource: SubresourceLayers = .{},
    dst_subresource: SubresourceLayers = .{},
    src_offset: Offset3D = .{},
    dst_offset: Offset3D = .{},
    extent: Extent3D = .{},
};

pub const BufferImageCopy = struct {
    buffer_offset: usize = 0,
    buffer_size: usize = 0,
    buffer_row_length: u32 = 0,
    buffer_image_height: u32 = 0,
    image_subresource: SubresourceLayers = .{},
    image_offset: Offset3D = .{},
    image_extent: Extent3D = .{},
};

pub const BufferCopy = struct { src_offset: u64 = 0, dst_offset: u64 = 0, size: usize = 0 };

pub const SwizzleParameters = struct {
    num_tiles: Extent3D = .{},
    block: Extent3D = .{},
    buffer_offset: usize = 0,
    level: i32 = 0,
};
