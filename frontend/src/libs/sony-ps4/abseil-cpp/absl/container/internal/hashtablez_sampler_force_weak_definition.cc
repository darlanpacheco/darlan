
#include "abseil-cpp_absl/container/internal/hashtablez_sampler.h"

#include "abseil-cpp_absl/base/attributes.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace container_internal {

extern "C" ABSL_ATTRIBUTE_WEAK bool ABSL_INTERNAL_C_SYMBOL(
    AbslContainerInternalSampleEverything)() {
  return false;
}

}
ABSL_NAMESPACE_END
}
