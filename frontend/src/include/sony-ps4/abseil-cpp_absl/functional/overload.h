
#ifndef ABSL_FUNCTIONAL_OVERLOAD_H_
#define ABSL_FUNCTIONAL_OVERLOAD_H_

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/meta/type_traits.h"

namespace absl {
ABSL_NAMESPACE_BEGIN

template <typename... T>
struct Overload final : T... {
  using T::operator()...;

  constexpr explicit Overload(T... ts) : T(std::move(ts))... {}
};

template <typename... T>
Overload(T...) -> Overload<T...>;

ABSL_NAMESPACE_END
}

#endif
