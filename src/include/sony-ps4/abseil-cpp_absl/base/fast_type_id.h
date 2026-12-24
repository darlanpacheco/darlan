
#ifndef ABSL_BASE_FAST_TYPE_ID_H_
#define ABSL_BASE_FAST_TYPE_ID_H_

#include "abseil-cpp_absl/base/config.h"

namespace absl {
ABSL_NAMESPACE_BEGIN

namespace base_internal {
template <typename Type>
struct FastTypeTag {
  static constexpr char kDummyVar = 0;
};
}

using FastTypeIdType = const void*;

template <typename Type>
constexpr FastTypeIdType FastTypeId() {
  return &base_internal::FastTypeTag<Type>::kDummyVar;
}

ABSL_NAMESPACE_END
}

#endif
