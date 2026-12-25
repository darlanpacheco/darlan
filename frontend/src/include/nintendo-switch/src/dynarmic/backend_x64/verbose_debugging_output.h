

#pragma once

#include <array>

#include "common/common_types.h"

#include "dynarmic/backend_x64/stack_layout.h"

namespace Dynarmic::Backend::X64 {

enum class HostLoc : std::uint8_t;
using Vector = std::array<u64, 2>;


struct alignas(16) RegisterData {
    std::array<u64, 16> gprs;
    std::array<Vector, 16> xmms;
    decltype(StackLayout::spill)* spill;
    u32 mxcsr;
};


void PrintVerboseDebuggingOutputLine(RegisterData& reg_data, HostLoc hostloc, size_t inst_index, size_t bitsize);

}
