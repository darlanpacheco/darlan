
#pragma once

#include "dynarmic/common_fp/info.h"

namespace Dynarmic::FP {

template<typename FPT>
constexpr FPT FPNeg(FPT op) {
    return op ^ FPInfo<FPT>::sign_mask;
}

}
