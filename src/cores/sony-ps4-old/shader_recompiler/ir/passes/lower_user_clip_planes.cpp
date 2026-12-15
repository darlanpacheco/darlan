
#include <array>

#include "common/logging/log.h"
#include "shader_recompiler/info.h"
#include "shader_recompiler/ir/basic_block.h"
#include "shader_recompiler/ir/ir_emitter.h"
#include "shader_recompiler/ir/program.h"

namespace Shader::Optimization {

static constexpr u32 NumUserClipPlanes = 6;

void LowerUserClipPlanes(IR::Program& program, const RuntimeInfo& runtime_info) {
    Info& info = program.info;
    if (info.hw_stage != HwStage::Vertex) {
        return;
    }

    const u32 binding = static_cast<u32>(info.buffers.size());
    info.buffers.push_back(BufferResource{
        .used_types = IR::Type::F32,
        .buffer_type = BufferType::ClipPlanes,
    });

    const u32 enabled_mask = runtime_info.hw.vs.user_clip_plane_mask;
    if (enabled_mask == 0) {
        return;
    }

    for (u32 i = 0; i < runtime_info.hw.vs.num_outputs; ++i) {
        for (const auto output : runtime_info.hw.vs.outputs[i]) {
            if (output >= Output::ClipDist0 && output <= Output::ClipDist7) {
                LOG_WARNING(Render_Vulkan,
                            "Skipping user clip plane lowering: shader {:#x} exports its own clip "
                            "distances",
                            info.pgm_hash);
                return;
            }
        }
    }

    std::array<IR::Value, 4> position{};
    IR::Block* target_block{};
    IR::Block::iterator target_it{};
    for (IR::Block* const block : program.blocks) {
        for (auto inst = block->begin(); inst != block->end(); ++inst) {
            if (inst->GetOpcode() != IR::Opcode::SetAttribute ||
                inst->Arg(0).Attribute() != IR::Attribute::Position0) {
                continue;
            }
            position[inst->Arg(2).U32()] = inst->Arg(1);
            target_block = block;
            target_it = std::next(inst);
        }
    }
    if (std::ranges::any_of(position, [](const IR::Value& v) { return v.IsEmpty(); })) {
        return;
    }

    IR::IREmitter ir{*target_block, target_it};
    const IR::U32 handle = ir.Imm32(binding);
    for (u32 plane = 0; plane < NumUserClipPlanes; ++plane) {
        if (((enabled_mask >> plane) & 1) == 0) {
            continue;
        }
        const IR::Value equation = ir.LoadBufferF32(4, handle, ir.Imm32(plane * 4), {});
        IR::F32 distance{ir.FPMul(IR::F32{position[0]}, IR::F32{ir.CompositeExtract(equation, 0)})};
        for (u32 comp = 1; comp < 4; ++comp) {
            distance = IR::F32{ir.FPFma(IR::F32{position[comp]},
                                        IR::F32{ir.CompositeExtract(equation, comp)}, distance)};
        }
        ir.SetAttribute(IR::Attribute::ClipDistance, distance, plane);
    }
}

}
