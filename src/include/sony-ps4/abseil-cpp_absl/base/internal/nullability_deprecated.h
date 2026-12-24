#ifndef ABSL_BASE_INTERNAL_NULLABILITY_DEPRECATED_H_
#define ABSL_BASE_INTERNAL_NULLABILITY_DEPRECATED_H_

#include "abseil-cpp_absl/base/attributes.h"
#include "abseil-cpp_absl/base/config.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace nullability_internal {

template <typename T>
using NullableImpl
#if ABSL_HAVE_CPP_ATTRIBUTE(clang::annotate)
    [[clang::annotate("Nullable")]]
#endif
#if ABSL_HAVE_FEATURE(nullability_on_classes) && !defined(__OBJC__)
    = T _Nullable;
#else
    = T;
#endif

template <typename T>
using NonnullImpl
#if ABSL_HAVE_CPP_ATTRIBUTE(clang::annotate)
    [[clang::annotate("Nonnull")]]
#endif
#if ABSL_HAVE_FEATURE(nullability_on_classes) && !defined(__OBJC__)
    = T _Nonnull;
#else
    = T;
#endif

template <typename T>
using NullabilityUnknownImpl
#if ABSL_HAVE_CPP_ATTRIBUTE(clang::annotate)
    [[clang::annotate("Nullability_Unspecified")]]
#endif
#if ABSL_HAVE_FEATURE(nullability_on_classes) && !defined(__OBJC__)
    = T _Null_unspecified;
#else
    = T;
#endif

}


template <typename T>
using Nonnull [[deprecated("Use `absl_nonnull`.")]] =
    nullability_internal::NonnullImpl<T>;

template <typename T>
using Nullable [[deprecated("Use `absl_nullable`.")]] =
    nullability_internal::NullableImpl<T>;

template <typename T>
using NullabilityUnknown [[deprecated("Use `absl_nullability_unknown`.")]] =
    nullability_internal::NullabilityUnknownImpl<T>;

ABSL_NAMESPACE_END
}

#endif
