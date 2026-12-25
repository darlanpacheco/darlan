

#pragma once

#include <utility>

#include "common/common_types.h"

namespace Dynarmic::Common {

template<typename T, typename... Ts>
constexpr T Sum(T first, Ts&&... rest) {
    if constexpr (sizeof...(rest) == 0) {
        return first;
    } else {
        return first + Sum(std::forward<Ts>(rest)...);
    }
}

u8 RecipEstimate(u64 a);

u8 RecipSqrtEstimate(u64 a);

}
