
#pragma once

#include <vector>

#include "common/common_types.h"

namespace AudioCore::Renderer {
struct BitArray {
    void reset() {
        buffer.assign(buffer.size(), false);
    }

    std::vector<bool> buffer{};
    u32 size{};
};

}
