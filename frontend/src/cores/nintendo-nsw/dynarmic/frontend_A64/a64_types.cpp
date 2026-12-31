

#include "dynarmic/frontend_A64/a64_types.h"

#include <array>
#include <ostream>

#include <format>

namespace Dynarmic::A64 {

const char* CondToString(Cond cond) {
    static constexpr std::array cond_strs = {
        "eq", "ne", "hs", "lo", "mi", "pl", "vs", "vc",
        "hi", "ls", "ge", "lt", "gt", "le", "al", "nv"};
    return cond_strs.at(static_cast<size_t>(cond));
}

std::string RegToString(Reg reg) {
    if (reg == Reg::R31) {
        return "sp|zr";
    }
    return std::format("r{}", static_cast<size_t>(reg));
}

std::string VecToString(Vec vec) {
    return std::format("v{}", static_cast<size_t>(vec));
}

}
