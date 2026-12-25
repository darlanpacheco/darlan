
#ifndef ABSL_FLAGS_USAGE_H_
#define ABSL_FLAGS_USAGE_H_

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/strings/string_view.h"


namespace absl {
ABSL_NAMESPACE_BEGIN

void SetProgramUsageMessage(absl::string_view new_usage_message);

absl::string_view ProgramUsageMessage();

ABSL_NAMESPACE_END
}

#endif
