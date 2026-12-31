

#pragma once

#include <functional>
#include <tuple>

#include "common/assert.h"

namespace Dynarmic::Decoder {

template<typename V, typename T>
class Matcher {
public:
    using opcode_type = T;
    using visitor_type = V;

    constexpr Matcher(T mask, T expected) noexcept
        : mask{mask}
        , expected{expected}
    {}

    constexpr Matcher(std::tuple<T, T> t) noexcept
        : Matcher(std::get<0>(t), std::get<1>(t))
    {}

    constexpr inline T GetMask() const noexcept {
        return mask;
    }

    constexpr inline T GetExpected() const noexcept {
        return expected;
    }

    constexpr inline bool Matches(T instruction) const noexcept {
        return (instruction & mask) == expected;
    }

    T mask;
    T expected;
};

}
