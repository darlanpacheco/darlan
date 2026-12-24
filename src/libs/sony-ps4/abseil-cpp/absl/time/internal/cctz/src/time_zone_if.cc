
#include "abseil-cpp_absl/time/internal_cctz_src/time_zone_if.h"

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/time/internal_cctz_src/time_zone_info.h"
#include "abseil-cpp_absl/time/internal_cctz_src/time_zone_libc.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace time_internal {
namespace cctz {

std::unique_ptr<TimeZoneIf> TimeZoneIf::UTC() { return TimeZoneInfo::UTC(); }

std::unique_ptr<TimeZoneIf> TimeZoneIf::Make(const std::string& name) {
  if (name.compare(0, 5, "libc:") == 0) {
    return TimeZoneLibC::Make(name.substr(5));
  }

  return TimeZoneInfo::Make(name);
}

TimeZoneIf::~TimeZoneIf() {}

}
}
ABSL_NAMESPACE_END
}
