
#include "abseil-cpp_absl/log/initialize.h"

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/log/internal/globals.h"
#include "abseil-cpp_absl/time/time.h"

namespace absl {
ABSL_NAMESPACE_BEGIN

namespace {
void InitializeLogImpl(absl::TimeZone time_zone) {
  absl::log_internal::SetTimeZone(time_zone);

  log_internal::SetInitialized();
}
}

void InitializeLog() { InitializeLogImpl(absl::LocalTimeZone()); }

ABSL_NAMESPACE_END
}
