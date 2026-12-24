
#pragma once

#include <functional>
#include <optional>

#include "common/common_types.h"
#include "dynarmic/interface_A64/config.h"

namespace Dynarmic {

namespace IR {
class Block;
}

namespace A64 {

class LocationDescriptor;

void Translate(IR::Block& block, LocationDescriptor descriptor, A64::UserConfig const& conf);

bool TranslateSingleInstruction(IR::Block& block, LocationDescriptor descriptor, u32 instruction);

}
}
