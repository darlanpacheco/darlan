
#pragma once

#include <array>

#include "common/common_types.h"
#include "core/hle/kernel/k_typed_address.h"

namespace Kernel {

constexpr std::size_t PageBits{12};
constexpr std::size_t PageSize{1 << PageBits};

using Page = std::array<u8, PageSize>;

}
