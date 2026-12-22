
#pragma once

#include "common/types.h"

namespace Shader::Backend {

struct Bindings {
    u32 unified{};
    u32 buffer{};

    auto operator<=>(const Bindings&) const = default;
};

}
