

#include "dynarmic/ir/location_descriptor.h"

#include <format>

namespace Dynarmic::IR {

std::string ToString(const LocationDescriptor& descriptor) {
    return std::format("{{{:016x}}}", descriptor.Value());
}

}
