
#include <unordered_map>
#include <queue>
#include "shader_recompiler/ir/program.h"

namespace Shader::Optimization {

static IR::Inst* SearchChain(IR::Inst* inst, u32 lane) {
    while (inst->GetOpcode() == IR::Opcode::WriteLane) {
        if (inst->Arg(2).U32() == lane) {
            return inst;
        }
        inst = inst->Arg(0).Inst();
    }
    return inst;
}

static bool IsPossibleToEliminate(IR::Inst* inst, u32 lane) {
    boost::container::small_vector<IR::Inst*, 16> visited;
    std::queue<IR::Inst*> queue;
    queue.push(inst);

    while (!queue.empty()) {
        IR::Inst* inst{queue.front()};
        queue.pop();

        if (inst = SearchChain(inst, lane); inst->GetOpcode() == IR::Opcode::WriteLane) {
            continue;
        }
        if (inst->GetOpcode() != IR::Opcode::ReadLane && inst->GetOpcode() != IR::Opcode::Phi &&
            inst->GetOpcode() != IR::Opcode::UndefU32) {
            return false;
        }
        for (size_t arg = inst->NumArgs(); arg--;) {
            auto arg_value{inst->Arg(arg)};
            if (arg_value.IsImmediate()) {
                continue;
            }
            IR::Inst* arg_inst{arg_value.Inst()};
            if (std::ranges::find(visited, arg_inst) == visited.end()) {
                visited.push_back(arg_inst);
                queue.push(arg_inst);
            }
        }
    }
    return true;
}

using PhiMap = std::unordered_map<IR::Inst*, IR::Value>;

static IR::Value GetRealValue(PhiMap& phi_map, IR::Inst* inst, u32 lane) {
    if (inst = SearchChain(inst, lane); inst->GetOpcode() == IR::Opcode::WriteLane) {
        return inst->Arg(1);
    }

    if (inst->GetOpcode() == IR::Opcode::Phi) {
        const auto [it, is_new_phi] = phi_map.try_emplace(inst);
        if (!is_new_phi) {
            return it->second;
        }

        const auto insert_point = IR::Block::InstructionList::s_iterator_to(*inst);
        IR::Block* block = inst->GetParent();
        IR::Inst* const new_phi{&*block->PrependNewInst(insert_point, IR::Opcode::Phi)};
        new_phi->SetFlags(IR::Type::U32);
        it->second = IR::Value{new_phi};

        boost::container::small_vector<IR::Value, 5> phi_args;
        for (size_t arg_index = 0; arg_index < inst->NumArgs(); arg_index++) {
            IR::Value arg = inst->Arg(arg_index);
            if (!arg.IsImmediate()) {
                arg = GetRealValue(phi_map, arg.Inst(), lane);
            }
            phi_args.push_back(arg);
        }
        for (size_t arg_index = 0; arg_index < inst->NumArgs(); arg_index++) {
            new_phi->AddPhiOperand(inst->PhiBlock(arg_index), phi_args[arg_index]);
        }
        return IR::Value{new_phi};
    }
    if (inst->GetOpcode() == IR::Opcode::UndefU32) {
        return IR::Value{inst};
    }
    UNREACHABLE();
}

void ReadLaneEliminationPass(IR::Program& program) {
    PhiMap phi_map;
    std::vector<IR::Inst*> worklist;
    for (IR::Block* const block : program.blocks) {
        for (IR::Inst& inst : block->Instructions()) {
            if (inst.GetOpcode() != IR::Opcode::ReadLane) {
                continue;
            }
            if (!inst.Arg(1).IsImmediate()) {
                continue;
            }

            const u32 lane = inst.Arg(1).U32();
            IR::Inst* prod = inst.Arg(0).Inst();
            IR::Value replacement{};

            if (prod = SearchChain(prod, lane); prod->GetOpcode() == IR::Opcode::WriteLane) {
                replacement = prod->Arg(1);
            } else if (prod->GetOpcode() == IR::Opcode::Phi && IsPossibleToEliminate(prod, lane)) {
                replacement = GetRealValue(phi_map, prod, lane);
                for (const auto& [_, phi_value] : phi_map) {
                    worklist.push_back(phi_value.Inst());
                }
                phi_map.clear();
            }
            if (replacement.IsEmpty()) {
                continue;
            }

            for (auto& [user, operand] : inst.Uses()) {
                if (user->GetOpcode() == IR::Opcode::Phi) {
                    worklist.push_back(user);
                }
            }
            inst.ReplaceUsesWith(replacement);
        }
    }
    while (!worklist.empty()) {
        IR::Inst* phi = worklist.back();
        worklist.pop_back();

        if (phi->GetOpcode() == IR::Opcode::Void) {
            continue;
        }

        IR::Value same;
        bool non_trivial = false;
        for (size_t i = 0; i < phi->NumArgs(); ++i) {
            const IR::Value op{phi->Arg(i)};
            if (op == same || op == IR::Value{phi}) {
                continue;
            }
            if (!same.IsEmpty()) {
                non_trivial = true;
                break;
            }
            same = op;
        }
        if (non_trivial) {
            continue;
        }

        IR::Block* block = phi->GetParent();
        ASSERT(!same.IsEmpty());

        for (const auto& [user, operand] : phi->Uses()) {
            if (user->GetOpcode() == IR::Opcode::Phi && user != phi) {
                worklist.push_back(user);
            }
        }
        phi->ReplaceUsesWithAndRemove(same);
        auto it = IR::Block::InstructionList::s_iterator_to(*phi);
        block->Instructions().erase(it);
    }
}

}
