
#ifndef ABSL_LOG_INTERNAL_GLOBALS_H_
#define ABSL_LOG_INTERNAL_GLOBALS_H_

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/base/log_severity.h"
#include "abseil-cpp_absl/strings/string_view.h"
#include "abseil-cpp_absl/time/time.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace log_internal {

bool IsInitialized();

void SetInitialized();

void WriteToStderr(absl::string_view message, absl::LogSeverity severity);

void SetTimeZone(absl::TimeZone tz);

const absl::TimeZone* TimeZone();

bool ShouldSymbolizeLogStackTrace();

void EnableSymbolizeLogStackTrace(bool on_off);

int MaxFramesInLogStackTrace();

void SetMaxFramesInLogStackTrace(int max_num_frames);

bool ExitOnDFatal();

void SetExitOnDFatal(bool on_off);

bool SuppressSigabortTrace();

bool SetSuppressSigabortTrace(bool on_off);

}
ABSL_NAMESPACE_END
}

#endif
