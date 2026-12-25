
#ifndef ABSL_CONTAINER_HASH_CONTAINER_DEFAULTS_H_
#define ABSL_CONTAINER_HASH_CONTAINER_DEFAULTS_H_

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/container/internal/hash_function_defaults.h"

namespace absl {
ABSL_NAMESPACE_BEGIN

template <typename T>
using DefaultHashContainerHash = absl::container_internal::hash_default_hash<T>;

template <typename T>
using DefaultHashContainerEq = absl::container_internal::hash_default_eq<T>;

ABSL_NAMESPACE_END
}

#endif
