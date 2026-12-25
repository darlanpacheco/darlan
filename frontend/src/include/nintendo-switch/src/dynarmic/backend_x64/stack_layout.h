

#pragma once

#include <array>
#include <cstddef>

#include "common/common_types.h"

namespace Dynarmic::Backend::X64 {

constexpr std::size_t SpillCount = 64;


struct alignas(16) StackLayout {
    alignas(16) std::array<std::array<u64, 2>, SpillCount> spill;
    s64 cycles_remaining;
    s64 cycles_to_run;
    u32 save_host_MXCSR;
    bool check_bit;
    u64 abi_base_pointer;
};


static_assert(sizeof(StackLayout) % 16 == 0);

}
