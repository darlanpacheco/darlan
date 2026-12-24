
#include "abseil-cpp_absl/flags/commandlineflag.h"

#include <string>

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/flags/internal/commandlineflag.h"
#include "abseil-cpp_absl/strings/string_view.h"

namespace absl {
ABSL_NAMESPACE_BEGIN

absl::string_view CommandLineFlag::TypeName() const { return ""; }
bool CommandLineFlag::IsRetired() const { return false; }
bool CommandLineFlag::ParseFrom(absl::string_view value, std::string* error) {
  return ParseFrom(value, flags_internal::SET_FLAGS_VALUE,
                   flags_internal::kProgrammaticChange, *error);
}

ABSL_NAMESPACE_END
}
