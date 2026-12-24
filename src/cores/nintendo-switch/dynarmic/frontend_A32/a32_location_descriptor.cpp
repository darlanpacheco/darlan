

#include "dynarmic/frontend_A32/a32_location_descriptor.h"

#include <format>

namespace Dynarmic::A32 {

std::string ToString(const LocationDescriptor& descriptor) {
    return std::format("{{{:08x},{},{},{:08x}{}}}",
                       descriptor.PC(),
                       descriptor.TFlag() ? "T" : "!T",
                       descriptor.EFlag() ? "E" : "!E",
                       descriptor.FPSCR().Value(),
                       descriptor.SingleStepping() ? ",step" : "");
}

}
