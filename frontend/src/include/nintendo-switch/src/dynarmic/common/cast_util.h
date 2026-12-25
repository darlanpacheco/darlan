

#pragma once

#include "dynarmic/mcl/function_info.hpp"

namespace Dynarmic::Common {

template<class Function>
inline auto FptrCast(Function f) noexcept {
    return static_cast<mcl::equivalent_function_type<Function>*>(f);
}

}
