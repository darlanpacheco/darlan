
#ifndef ABSL_RANDOM_INTERNAL_RANDEN_DETECT_H_
#define ABSL_RANDOM_INTERNAL_RANDEN_DETECT_H_

#include "abseil-cpp_absl/base/config.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace random_internal {

bool CPUSupportsRandenHwAes();

}
ABSL_NAMESPACE_END
}

#endif
