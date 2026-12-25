
#pragma once

#include <algorithm>

template <size_t N, typename C = char>
struct StringLiteral {
    static constexpr size_t len = N;

    constexpr StringLiteral(const C (&str)[N]) {
        std::copy_n(str, N, value);
    }

    C value[N]{};
};
