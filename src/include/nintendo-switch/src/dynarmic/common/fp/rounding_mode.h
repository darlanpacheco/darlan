

#pragma once

namespace Dynarmic::FP {

enum class RoundingMode {
    ToNearest_TieEven,
    TowardsPlusInfinity,
    TowardsMinusInfinity,
    TowardsZero,
    ToNearest_TieAwayFromZero,
    ToOdd,
};

}
