
#pragma once

#include <array>

#include "common/common_types.h"

namespace AudioCore::Renderer {

struct EffectResultState {
    std::array<u8, 0x80> state;
};

}
