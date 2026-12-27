const std = @import("std");
const vulkan = @import("vulkan");
const vk = @import("vk.zig");
const luts = @import("rdp_luts.zig");
const shaders = @import("shaders");
const renderer = @import("renderer.zig");
const output = @import("output.zig");
const vi = @import("vi.zig");
const rdram = @import("rdram.zig");

const SCANOUT_WIDTH: i32 = 640;
const MAX_LINES: usize = 288;
const MAX_IMAGE: u32 = 1024;
const MAX_ROWS: u32 = 640;
const RDRAM_SIZE: u32 = rdram.DRAM_SIZE;

const CONTROL_TYPE_MASK: u32 = 3;
const CONTROL_TYPE_RGBA5551: u32 = 2;
const CONTROL_TYPE_RGBA8888: u32 = 3;
const CONTROL_GAMMA_DITHER: u32 = 1 << 2;
const CONTROL_GAMMA: u32 = 1 << 3;
const CONTROL_DIVOT: u32 = 1 << 4;
const CONTROL_SERRATE: u32 = 1 << 6;
const CONTROL_AA_MODE_MASK: u32 = 3 << 8;
const CONTROL_DITHER_FILTER: u32 = 1 << 16;
const CONTROL_META_AA: u32 = 1 << 17;
const CONTROL_META_SCALE: u32 = 1 << 18;

const Registers = struct {
    vi_width: i32 = 0,
    vi_offset: i32 = 0,
    v_current_line: i32 = 0,
    is_pal: bool = false,
    status: u32 = 0,
    init_y_add: i32 = 0,
    h_start_clamp: i32 = 0,
    h_res_clamp: i32 = 0,
    h_start: i32 = 0,
    h_res: i32 = 0,
    v_start: i32 = 0,
    v_res: i32 = 0,
    max_x: i32 = 0,
    max_y: i32 = 0,
};

const ExtractPush = extern struct {
    fb_offset: u32,
    fb_width: u32,
    x_offset: i32,
    y_offset: i32,
    x_res: i32,
    y_res: i32,
};

const FetchPush = extern struct {
    x_offset: i32,
    y_offset: i32,
};

const ScalePush = extern struct {
    h_offset: i32,
    v_offset: i32,
    v_start: i32,
    y_add: u32,
    frame_count: u32,
    serrate_shift: u32,
    serrate_mask: u32,
    serrate_select: u32,
    info_scale: u32,
};

const SAMPLED: vulkan.VkDescriptorType = vulkan.VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE;
const STORAGE_IMAGE: vulkan.VkDescriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
const STORAGE: vulkan.VkDescriptorType = vulkan.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
const TEXEL: vulkan.VkDescriptorType = vulkan.VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER;
const GENERAL: vulkan.VkImageLayout = vulkan.VK_IMAGE_LAYOUT_GENERAL;
const UINT_FORMAT: vulkan.VkFormat = vulkan.VK_FORMAT_R8G8B8A8_UINT;
const GRAPHICS = vulkan.VK_SHADER_STAGE_FRAGMENT_BIT;

var vram_image: vk.Image = undefined;
var aa_image: vk.Image = undefined;
var divot_image: vk.Image = undefined;
var lines_buffer: vk.Buffer = undefined;
var gamma_buffer: vk.Buffer = undefined;

var extract_set: vulkan.VkDescriptorSet = null;
var fetch_set: vulkan.VkDescriptorSet = null;
var divot_set: vulkan.VkDescriptorSet = null;
var scale_set_aa: vulkan.VkDescriptorSet = null;
var scale_set_divot: vulkan.VkDescriptorSet = null;
var gamma_set: vulkan.VkDescriptorSet = null;

var extract_layout: vulkan.VkPipelineLayout = null;
var fetch_layout: vulkan.VkPipelineLayout = null;
var divot_layout: vulkan.VkPipelineLayout = null;
var scale_layout: vulkan.VkPipelineLayout = null;

var extract_pipelines: [8]vulkan.VkPipeline = @splat(null);
var fetch_pipelines: [4]vulkan.VkPipeline = @splat(null);
var divot_pipeline: vulkan.VkPipeline = null;
var scale_pipelines: [16]vulkan.VkPipeline = @splat(null);
var scale_format: vulkan.VkFormat = 0;

var frame_count: u32 = 0;
var previous_blank = false;
var started = false;

fn max_image() u32 {
    return MAX_IMAGE * renderer.factor;
}

fn max_rows() u32 {
    return MAX_ROWS * renderer.factor;
}

pub fn start() void {
    vram_image = vk.create_image(max_image(), max_rows(), UINT_FORMAT, vulkan.VK_IMAGE_USAGE_STORAGE_BIT | vulkan.VK_IMAGE_USAGE_SAMPLED_BIT, vulkan.VK_IMAGE_VIEW_TYPE_2D);
    aa_image = vk.create_image(max_image(), max_rows(), UINT_FORMAT, vulkan.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vulkan.VK_IMAGE_USAGE_SAMPLED_BIT, vulkan.VK_IMAGE_VIEW_TYPE_2D_ARRAY);
    divot_image = vk.create_image(max_image(), max_rows(), UINT_FORMAT, vulkan.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vulkan.VK_IMAGE_USAGE_SAMPLED_BIT, vulkan.VK_IMAGE_VIEW_TYPE_2D_ARRAY);

    const host_usage: u32 = vulkan.VK_BUFFER_USAGE_UNIFORM_TEXEL_BUFFER_BIT;
    lines_buffer = vk.create_buffer(MAX_LINES * 32, host_usage, true);
    gamma_buffer = vk.create_buffer(luts.gamma_table.len, host_usage, true);
    @memcpy(gamma_buffer.mapped[0..luts.gamma_table.len], &luts.gamma_table);

    vk.begin();
    const all_stages = vulkan.VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    vk.image_barrier(vram_image.handle, vulkan.VK_IMAGE_LAYOUT_UNDEFINED, GENERAL, 0, vulkan.VK_ACCESS_MEMORY_READ_BIT | vulkan.VK_ACCESS_MEMORY_WRITE_BIT, vulkan.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, all_stages);
    vk.image_barrier(aa_image.handle, vulkan.VK_IMAGE_LAYOUT_UNDEFINED, GENERAL, 0, vulkan.VK_ACCESS_MEMORY_READ_BIT | vulkan.VK_ACCESS_MEMORY_WRITE_BIT, vulkan.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, all_stages);
    vk.image_barrier(divot_image.handle, vulkan.VK_IMAGE_LAYOUT_UNDEFINED, GENERAL, 0, vulkan.VK_ACCESS_MEMORY_READ_BIT | vulkan.VK_ACCESS_MEMORY_WRITE_BIT, vulkan.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, all_stages);
    vk.submit();

    const compute = vulkan.VK_SHADER_STAGE_COMPUTE_BIT;
    const extract_set_layout = vk.create_set_layout(&.{ STORAGE_IMAGE, STORAGE, STORAGE }, compute);
    const fetch_set_layout = vk.create_set_layout(&.{SAMPLED}, GRAPHICS);
    const scale_set_layout = vk.create_set_layout(&.{ SAMPLED, TEXEL }, GRAPHICS);
    const gamma_set_layout = vk.create_set_layout(&.{TEXEL}, GRAPHICS);

    extract_set = vk.allocate_set(extract_set_layout);
    fetch_set = vk.allocate_set(fetch_set_layout);
    divot_set = vk.allocate_set(fetch_set_layout);
    scale_set_aa = vk.allocate_set(scale_set_layout);
    scale_set_divot = vk.allocate_set(scale_set_layout);
    gamma_set = vk.allocate_set(gamma_set_layout);

    vk.write_image(extract_set, 0, STORAGE_IMAGE, vram_image.view, GENERAL);
    vk.write_buffer(extract_set, 1, STORAGE, if (renderer.factor > 1) renderer.scaled_rdram else renderer.rdram_buffer);
    vk.write_buffer(extract_set, 2, STORAGE, if (renderer.factor > 1) renderer.scaled_hidden else renderer.hidden_buffer);
    vk.write_image(fetch_set, 0, SAMPLED, vram_image.view, GENERAL);
    vk.write_image(divot_set, 0, SAMPLED, aa_image.view, GENERAL);
    vk.write_image(scale_set_aa, 0, SAMPLED, aa_image.view, GENERAL);
    vk.write_image(scale_set_divot, 0, SAMPLED, divot_image.view, GENERAL);

    const lines_view = vk.create_buffer_view(lines_buffer, vulkan.VK_FORMAT_R32G32B32A32_SINT);
    vk.write_texel(scale_set_aa, 1, lines_view);
    vk.write_texel(scale_set_divot, 1, lines_view);
    vk.write_texel(gamma_set, 0, vk.create_buffer_view(gamma_buffer, vulkan.VK_FORMAT_R8_UINT));

    extract_layout = vk.create_pipeline_layout(&.{extract_set_layout}, @sizeOf(ExtractPush), compute);
    fetch_layout = vk.create_pipeline_layout(&.{fetch_set_layout}, @sizeOf(FetchPush), GRAPHICS);
    divot_layout = vk.create_pipeline_layout(&.{fetch_set_layout}, 0, 0);
    scale_layout = vk.create_pipeline_layout(&.{ scale_set_layout, gamma_set_layout }, @sizeOf(ScalePush), GRAPHICS);

    started = true;
}

fn decode_registers(lines: *[MAX_LINES][8]i32) Registers {
    var reg = Registers{};
    const r = &vi.regs;

    reg.status = r[vi.STATUS_REG];
    reg.vi_width = @intCast(r[vi.WIDTH_REG] & 0xfff);
    reg.vi_offset = @intCast(r[vi.ORIGIN_REG] & 0xffffff);
    reg.v_current_line = @intCast(r[vi.CURRENT_REG] & 1);
    reg.v_start = @intCast((r[vi.V_START_REG] >> 16) & 0x3ff);

    var y_start: i32 = @intCast((r[vi.Y_SCALE_REG] >> 16) & 0xfff);
    const y_add: i32 = @intCast(r[vi.Y_SCALE_REG] & 0xfff);
    reg.init_y_add = y_add;

    var v_end: i32 = @intCast(r[vi.V_START_REG] & 0x3ff);
    const v_sync: i32 = @intCast(r[vi.V_SYNC_REG] & 0x3ff);
    reg.is_pal = v_sync > 550;

    var v_end_max: i32 = 515;
    var v_start_offset: i32 = 34;
    var h_offset: i32 = 108;
    if (reg.is_pal) {
        v_end_max = 621;
        v_start_offset = 44;
        h_offset = 128;
    }

    v_end = @min(v_end, v_end_max);
    reg.v_start = @min(reg.v_start, v_end_max);
    var v_res = (v_end - reg.v_start) >> 1;
    reg.v_start = @divTrunc(reg.v_start - v_start_offset, 2);

    if (reg.v_start < 0) {
        y_start = y_start - y_add * reg.v_start;
        reg.v_start = 0;
    }

    v_res = @min(v_res, @as(i32, MAX_LINES) - reg.v_start);
    reg.v_res = v_res;

    var h_start: i32 = @intCast((r[vi.H_START_REG] >> 16) & 0x3ff);
    var h_end: i32 = @intCast(r[vi.H_START_REG] & 0x3ff);
    var x_start: i32 = @intCast((r[vi.X_SCALE_REG] >> 16) & 0xfff);
    const x_add: i32 = @intCast(r[vi.X_SCALE_REG] & 0xfff);

    var left_clamp = false;
    var right_clamp = false;
    h_start = h_start - h_offset;
    h_end = h_end - h_offset;

    if (h_start < 0) {
        x_start = x_start - x_add * h_start;
        h_start = 0;
        left_clamp = true;
    }

    if (h_end > SCANOUT_WIDTH) {
        h_end = SCANOUT_WIDTH;
        right_clamp = true;
    }

    var h_start_clamp = h_start + 8;
    if (left_clamp) {
        h_start_clamp = h_start;
    }

    var h_end_clamp = h_end - 7;
    if (right_clamp) {
        h_end_clamp = h_end;
    }

    const h_res = h_end - h_start;
    reg.max_x = (x_start + h_res * x_add) >> 10;
    reg.max_y = (y_start + reg.v_res * y_add) >> 10;
    reg.h_start = h_start;
    reg.h_res = h_res;
    reg.h_start_clamp = h_start_clamp;
    reg.h_res_clamp = h_end_clamp - h_start_clamp;

    for (0..MAX_LINES) |line| {
        const index: i32 = @intCast(line);
        if (reg.v_res <= 0 or index < reg.v_start or index >= reg.v_start + reg.v_res) {
            lines[line] = @splat(0);
        } else {
            lines[line] = .{ h_start, h_start_clamp, h_end_clamp, x_start, x_add, y_start, y_add, 0 };
        }
    }

    return reg;
}

fn extract_pipeline(status: u32) vulkan.VkPipeline {
    const key = status & (CONTROL_TYPE_MASK | CONTROL_META_AA);
    var index: usize = key & 3;
    if ((key & CONTROL_META_AA) != 0) {
        index = index + 4;
    }

    if (extract_pipelines[index] == null) {
        extract_pipelines[index] = vk.create_compute(&shaders.extract_vram_comp, extract_layout, &.{
            .{ .id = 0, .value = RDRAM_SIZE },
            .{ .id = 1, .value = key },
            .{ .id = 2, .value = renderer.factor },
        });
    }

    return extract_pipelines[index];
}

fn fetch_pipeline(status: u32) vulkan.VkPipeline {
    const key = status & (CONTROL_META_AA | CONTROL_DITHER_FILTER);
    var index: usize = 0;
    if ((key & CONTROL_META_AA) != 0) {
        index = index + 1;
    }
    if ((key & CONTROL_DITHER_FILTER) != 0) {
        index = index + 2;
    }

    if (fetch_pipelines[index] == null) {
        fetch_pipelines[index] = vk.create_graphics(&shaders.fullscreen_vert, &shaders.vi_fetch_frag, fetch_layout, &.{
            .{ .id = 0, .value = RDRAM_SIZE },
            .{ .id = 1, .value = key },
        }, UINT_FORMAT);
    }

    return fetch_pipelines[index];
}

fn scale_pipeline(status: u32) vulkan.VkPipeline {
    const key = status & (CONTROL_GAMMA | CONTROL_GAMMA_DITHER | CONTROL_META_SCALE | CONTROL_META_AA);
    var index: usize = 0;
    if ((key & CONTROL_GAMMA) != 0) {
        index = index | 1;
    }
    if ((key & CONTROL_GAMMA_DITHER) != 0) {
        index = index | 2;
    }
    if ((key & CONTROL_META_SCALE) != 0) {
        index = index | 4;
    }
    if ((key & CONTROL_META_AA) != 0) {
        index = index | 8;
    }

    if (scale_format != output.FORMAT) {
        scale_pipelines = @splat(null);
        scale_format = output.FORMAT;
    }

    if (scale_pipelines[index] == null) {
        scale_pipelines[index] = vk.create_graphics(&shaders.fullscreen_vert, &shaders.vi_scale_frag, scale_layout, &.{
            .{ .id = 1, .value = key },
            .{ .id = 2, .value = 0 },
        }, output.FORMAT);
    }

    return scale_pipelines[index];
}

fn begin_rendering(view: vulkan.VkImageView, layout: vulkan.VkImageLayout, width: u32, height: u32, clear: bool) void {
    var attachment = std.mem.zeroes(vulkan.VkRenderingAttachmentInfo);
    attachment.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO;
    attachment.imageView = view;
    attachment.imageLayout = layout;
    attachment.storeOp = vulkan.VK_ATTACHMENT_STORE_OP_STORE;
    attachment.loadOp = vulkan.VK_ATTACHMENT_LOAD_OP_DONT_CARE;
    if (clear) {
        attachment.loadOp = vulkan.VK_ATTACHMENT_LOAD_OP_CLEAR;
        attachment.clearValue.color.float32 = .{ 0.0, 0.0, 0.0, 1.0 };
    }

    var info = std.mem.zeroes(vulkan.VkRenderingInfo);
    info.sType = vulkan.VK_STRUCTURE_TYPE_RENDERING_INFO;
    info.renderArea.extent = .{ .width = width, .height = height };
    info.layerCount = 1;
    info.colorAttachmentCount = 1;
    info.pColorAttachments = &attachment;
    vk.f.cmd_begin_rendering.?(vk.cmd, &info);

    var viewport = std.mem.zeroes(vulkan.VkViewport);
    viewport.width = @floatFromInt(width);
    viewport.height = @floatFromInt(height);
    viewport.maxDepth = 1.0;
    vk.f.cmd_set_viewport.?(vk.cmd, 0, 1, &viewport);
    set_scissor(0, 0, width, height);
}

fn set_scissor(x: i32, y: i32, width: u32, height: u32) void {
    var rect = std.mem.zeroes(vulkan.VkRect2D);
    rect.offset = .{ .x = x, .y = y };
    rect.extent = .{ .width = width, .height = height };
    vk.f.cmd_set_scissor.?(vk.cmd, 0, 1, &rect);
}

fn bind_graphics(pipeline: vulkan.VkPipeline, layout: vulkan.VkPipelineLayout, sets: []const vulkan.VkDescriptorSet) void {
    vk.f.cmd_bind_pipeline.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    vk.f.cmd_bind_descriptor_sets.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_GRAPHICS, layout, 0, @intCast(sets.len), sets.ptr, 0, null);
}

fn clear_output(width: u32, height: u32) void {
    output.ensure(width, height);

    vk.begin();
    vk.image_barrier(output.image, vulkan.VK_IMAGE_LAYOUT_UNDEFINED, vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, 0, vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vulkan.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
    begin_rendering(output.view, vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, width, height, true);
    vk.f.cmd_end_rendering.?(vk.cmd);
    vk.image_barrier(output.image, vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vulkan.VK_ACCESS_SHADER_READ_BIT, vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vulkan.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);
    vk.submit();
}

pub fn run() void {
    var lines: [MAX_LINES][8]i32 = undefined;
    var reg = decode_registers(&lines);

    var out_height: u32 = 240;
    if (reg.is_pal) {
        out_height = 288;
    }
    const out_width: u32 = @intCast(SCANOUT_WIDTH);

    frame_count = frame_count + 1;

    if (reg.vi_offset == 0) {
        clear_output(out_width * renderer.factor, out_height * renderer.factor);
        return;
    }

    reg.status = reg.status & ~CONTROL_SERRATE;

    reg.status = reg.status & ~(CONTROL_AA_MODE_MASK | CONTROL_META_AA | CONTROL_META_SCALE | CONTROL_DIVOT | CONTROL_DITHER_FILTER | CONTROL_GAMMA_DITHER);

    const blank = (reg.status & CONTROL_TYPE_RGBA5551) == 0;
    reg.status = reg.status | CONTROL_TYPE_RGBA5551;
    previous_blank = blank;

    if (blank or reg.h_res <= 0 or reg.h_start >= SCANOUT_WIDTH or reg.v_res <= 0) {
        clear_output(out_width * renderer.factor, out_height * renderer.factor);
        return;
    }

    const divot = (reg.status & CONTROL_DIVOT) != 0;
    var divot_extra: i32 = 0;
    if (divot) {
        divot_extra = 2;
    }

    const pixel_log2: u32 = if ((reg.status & CONTROL_TYPE_MASK) == CONTROL_TYPE_RGBA8888) 2 else 1;
    const native_pixels = (reg.max_y + 5) * reg.vi_width + reg.max_x + 16;
    const native_first = reg.vi_offset - ((2 * reg.vi_width + 8) << @intCast(pixel_log2));

    const scale: i32 = @intCast(renderer.factor);
    reg.h_start *= scale;
    reg.v_start *= scale;
    reg.h_res *= scale;
    reg.v_res *= scale;
    reg.max_x = reg.max_x * scale + (scale - 1);
    reg.max_y = reg.max_y * scale + (scale - 1);
    for (&lines) |*line| {
        for ([_]usize{ 0, 1, 2, 3, 5 }) |field| {
            line[field] *= scale;
        }
    }
    const image_limit: i32 = @intCast(max_image());
    const row_limit: i32 = @intCast(max_rows());
    const screen_width = SCANOUT_WIDTH * scale;
    const screen_height = @as(i32, @intCast(out_height)) * scale;

    const extract_width: u32 = @intCast(@min(reg.max_x + 2 + 4 + divot_extra, image_limit));
    const extract_height: u32 = @intCast(@min(reg.max_y + 1 + 4, row_limit));
    const aa_width: u32 = @intCast(@min(reg.max_x + 3 + divot_extra, image_limit));
    const aa_height: u32 = @intCast(@min(reg.max_y + 2, row_limit));
    const divot_width: u32 = @intCast(@min(reg.max_x + 2, image_limit));
    const divot_height: u32 = @intCast(@min(reg.max_y + 2, row_limit));

    const area_width: u32 = @intCast(@min(reg.h_res, screen_width - reg.h_start));
    const area_height: u32 = @intCast(@min(reg.v_res, screen_height - reg.v_start));
    output.ensure(area_width, area_height);

    const lines_bytes = std.mem.sliceAsBytes(lines[0..]);
    @memcpy(lines_buffer.mapped[0..lines_bytes.len], lines_bytes);

    vk.begin();
    renderer.record_upload();
    if (renderer.factor > 1) {
        renderer.resolve_scanout(@intCast(@max(native_first, 0)), @intCast(native_pixels), pixel_log2);
    }

    var extract = ExtractPush{
        .fb_offset = @intCast(reg.vi_offset >> 1),
        .fb_width = @intCast(reg.vi_width),
        .x_offset = if (divot) -3 else -2,
        .y_offset = -2,
        .x_res = @intCast(extract_width),
        .y_res = @intCast(extract_height),
    };
    if ((reg.status & CONTROL_TYPE_MASK) == CONTROL_TYPE_RGBA8888) {
        extract.fb_offset = @intCast(reg.vi_offset >> 2);
    }

    vk.f.cmd_bind_pipeline.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_COMPUTE, extract_pipeline(reg.status));
    vk.f.cmd_bind_descriptor_sets.?(vk.cmd, vulkan.VK_PIPELINE_BIND_POINT_COMPUTE, extract_layout, 0, 1, &extract_set, 0, null);
    vk.f.cmd_push_constants.?(vk.cmd, extract_layout, vulkan.VK_SHADER_STAGE_COMPUTE_BIT, 0, @sizeOf(ExtractPush), &extract);
    vk.f.cmd_dispatch.?(vk.cmd, (extract_width + 15) / 16, (extract_height + 7) / 8, 1);
    vk.compute_barrier();

    const fetch_push = FetchPush{ .x_offset = 2, .y_offset = 2 };
    begin_rendering(aa_image.view, GENERAL, aa_width, aa_height, false);
    bind_graphics(fetch_pipeline(reg.status), fetch_layout, &.{fetch_set});
    vk.f.cmd_push_constants.?(vk.cmd, fetch_layout, GRAPHICS, 0, @sizeOf(FetchPush), &fetch_push);
    vk.f.cmd_draw.?(vk.cmd, 3, 1, 0, 0);
    vk.f.cmd_end_rendering.?(vk.cmd);
    vk.compute_barrier();

    var scale_input = scale_set_aa;
    if (divot) {
        if (divot_pipeline == null) {
            divot_pipeline = vk.create_graphics(&shaders.fullscreen_vert, &shaders.vi_divot_frag, divot_layout, &.{}, UINT_FORMAT);
        }

        begin_rendering(divot_image.view, GENERAL, divot_width, divot_height, false);
        bind_graphics(divot_pipeline, divot_layout, &.{divot_set});
        vk.f.cmd_draw.?(vk.cmd, 3, 1, 0, 0);
        vk.f.cmd_end_rendering.?(vk.cmd);
        vk.compute_barrier();
        scale_input = scale_set_divot;
    }

    vk.image_barrier(output.image, vulkan.VK_IMAGE_LAYOUT_UNDEFINED, vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, 0, vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vulkan.VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
    begin_rendering(output.view, vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, area_width, area_height, true);

    const scale_push = ScalePush{
        .h_offset = reg.h_start,
        .v_offset = reg.v_start,
        .v_start = reg.v_start,
        .y_add = @intCast(reg.init_y_add),
        .frame_count = frame_count,
        .serrate_shift = 0,
        .serrate_mask = 0,
        .serrate_select = 0,
        .info_scale = renderer.factor,
    };

    bind_graphics(scale_pipeline(reg.status), scale_layout, &.{ scale_input, gamma_set });
    vk.f.cmd_push_constants.?(vk.cmd, scale_layout, GRAPHICS, 0, @sizeOf(ScalePush), &scale_push);
    set_scissor(0, 0, area_width, area_height);
    vk.f.cmd_draw.?(vk.cmd, 3, 1, 0, 0);
    vk.f.cmd_end_rendering.?(vk.cmd);

    vk.image_barrier(output.image, vulkan.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, vulkan.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, vulkan.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, vulkan.VK_ACCESS_SHADER_READ_BIT, vulkan.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, vulkan.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT);
    vk.submit();
    renderer.rdram_on_gpu = false;
}

const Snapshot = @import("state");

pub fn serialize(stream: *Snapshot.Stream) void {
    stream.fields(.{ &frame_count, &previous_blank });
}
