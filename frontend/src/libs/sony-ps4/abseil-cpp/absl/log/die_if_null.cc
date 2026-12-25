
#include "abseil-cpp_absl/log/die_if_null.h"

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/log/log.h"
#include "abseil-cpp_absl/strings/str_cat.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace log_internal {

void DieBecauseNull(const char* file, int line, const char* exprtext) {
  LOG(FATAL).AtLocation(file, line)
      << absl::StrCat("Check failed: '", exprtext, "' Must be non-null");
}

}
ABSL_NAMESPACE_END
}
