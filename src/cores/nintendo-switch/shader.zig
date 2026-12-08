const std = @import("std");
pub const STAGE_VERTEX: u32 = 1;
pub const STAGE_FRAGMENT: u32 = 5;
pub const MAX_TEXTURES: usize = 16;

pub const SLOT_2D: u32 = 2;

pub const Info = struct {
    words: usize = 0,
    input_mask: u64 = 0,
    output_mask: u64 = 0,
    cbuf_mask: u32 = 0,
    texture_count: u32 = 0,
    texture_offsets: [MAX_TEXTURES]u32 = @splat(0),
    storage_count: u32 = 0,
    storage_cbuf_index: [16]u32 = @splat(0),
    storage_cbuf_offset: [16]u32 = @splat(0),
    storage_written: u32 = 0,
    uses_render_area: bool = false,
    writes_color0: bool = false,
    texture_types: [MAX_TEXTURES]u32 = @splat(SLOT_2D),
    unsupported: u32 = 0,
    missing: [16]u64 = @splat(0),
    missing_count: u32 = 0,
};

const control_flow = @import("control_flow.zig");
const structured = @import("structured.zig");
const ir = @import("ir.zig");
const ir_emitter = @import("ir_emitter.zig");
const passes = @import("passes.zig");
const global_memory = @import("global_memory_pass.zig");
const position = @import("position_pass.zig");
const vendor_workaround = @import("vendor_workaround_pass.zig");
const spirv = @import("spirv.zig");
const translate_ir = @import("translate.zig");

fn empty_module(stage: u32, out: []u32) Info {
    ir.reset();
    const block = ir.new_block();
    passes.reachable[block] = true;
    const em: ir_emitter.Emitter = .{ .block = block };
    em.prologue();
    em.epilogue();
    structured.syntax[0] = .{ .kind = .block, .block = block };
    structured.syntax[1] = .{ .kind = .@"return" };
    structured.syntax_count = 2;
    var info = spirv.emit(stage, out);
    info.unsupported = 1;
    return info;
}

pub fn translate(words: []const u64, stage: u32, out: []u32) Info {
    const target: u32 = @truncate(words[9]);
    const flags: u32 = @truncate(words[9] >> 32);
    translate_ir.program = words[10..];
    translate_ir.stage = stage;
    translate_ir.frag_output_target = target;
    translate_ir.frag_sample_mask = (flags & 1) != 0;
    translate_ir.frag_depth = (flags & 2) != 0;
    translate_ir.missing_count = 0;
    translate_ir.unsupported = 0;
    ir.reset();
    structured.translate_block = translate_ir.translate_block;
    const flow_ok = control_flow.build(words[10..], 8);
    const structured_ok = flow_ok and structured.build();
    if (structured_ok and !ir.overflow and passes.run(structured.syntax[0].block) and !ir.overflow) {
        position.run(stage == STAGE_VERTEX);
        vendor_workaround.run();
        var info = spirv.emit(stage, out);
        info.uses_render_area = position.uses_render_area;
        info.writes_color0 = stage == STAGE_FRAGMENT and (target & 0xF) != 0;
        info.storage_count = @intCast(global_memory.descriptor_count);
        for (0..global_memory.descriptor_count) |i| {
            info.storage_cbuf_index[i] = global_memory.descriptors[i].cbuf_index;
            info.storage_cbuf_offset[i] = global_memory.descriptors[i].cbuf_offset;
            if (global_memory.descriptors[i].is_written) {
                info.storage_written = info.storage_written | (@as(u32, 1) << @intCast(i));
            }
        }
        info.unsupported = info.unsupported + translate_ir.unsupported + global_memory.untracked;
        info.missing_count = @min(translate_ir.missing_count, 16);
        for (0..info.missing_count) |i| {
            info.missing[i] = translate_ir.missing[i];
        }
        return info;
    }
    return empty_module(stage, out);
}
