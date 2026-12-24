
#pragma once

#include "common/common_types.h"

#include "dynarmic/interface_A32/arch_version.h"
#include "dynarmic/interface_A32/config.h"

namespace Dynarmic::IR {
class Block;
}

namespace Dynarmic::A32 {

class LocationDescriptor;
struct TranslateCallbacks;

void Translate(IR::Block& block, LocationDescriptor descriptor, const A32::UserConfig& conf);

bool TranslateSingleInstruction(IR::Block& block, LocationDescriptor descriptor, u32 instruction);

}
