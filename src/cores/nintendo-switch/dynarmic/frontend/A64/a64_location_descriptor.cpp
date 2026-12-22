

#include "dynarmic/frontend/A64/a64_location_descriptor.h"

#include <format>

namespace Dynarmic::A64 {

std::string ToString(const LocationDescriptor& descriptor) {
    return std::format("{{{}, {}{}}}", descriptor.PC(), descriptor.FPCR().Value(), descriptor.SingleStepping() ? ", step" : "");
}

}
