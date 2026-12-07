// Port of ir_opt/position_pass.cpp: with the guest viewport transform disabled the vertex shader outputs pixel
// coordinates, which are converted to clip space with the render area (push constant).
const ir = @import("ir.zig");
const passes = @import("passes.zig");

const ATTRIBUTE_POSITION_X: u32 = 28;
const ATTRIBUTE_POSITION_Y: u32 = 29;

// Set by the caller before translating a VertexB shader: Maxwell3D viewport_scale_offset_enabled.
pub var viewport_transform_enabled: bool = true;
pub var uses_render_area: bool = false;

pub fn run(is_vertex_b: bool) void {
    uses_render_area = false;
    if (!is_vertex_b or viewport_transform_enabled) {
        return;
    }
    uses_render_area = true;
    var i = passes.order_count;
    while (i > 0) {
        i -= 1;
        const block = passes.order[i];
        var index = ir.blocks[block].first;
        for (0..ir.MAX_INSTRUCTIONS) |_| {
            if (index == ir.NONE) {
                break;
            }
            const inst = &ir.insts[index];
            if (inst.opcode == .set_attribute and inst.args[0].kind == .attribute) {
                const attr = inst.args[0].u32_bits();
                if (attr == ATTRIBUTE_POSITION_X or attr == ATTRIBUTE_POSITION_Y) {
                    const area = ir.make(block, index, .render_area, 0, &.{});
                    const component: u32 = attr - ATTRIBUTE_POSITION_X;
                    const extent = ir.make(block, index, .composite_extract_f32x4, 0, &.{ area, ir.imm_u32(component) });
                    const reciprocal = ir.make(block, index, .fp_recip32, 0, &.{extent});
                    const scaled = ir.make(block, index, .fp_mul32, 0, &.{ reciprocal, ir.imm_f32(2.0) });
                    const value = ir.make(block, index, .fp_fma32, 0, &.{ inst.args[1], scaled, ir.imm_f32(-1.0) });
                    ir.set_arg(index, 1, value);
                }
            }
            index = ir.insts[index].next;
        }
    }
}
