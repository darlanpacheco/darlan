
#ifndef ABSL_LOG_INTERNAL_LOG_SINK_SET_H_
#define ABSL_LOG_INTERNAL_LOG_SINK_SET_H_

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/log/log_entry.h"
#include "abseil-cpp_absl/log/log_sink.h"
#include "abseil-cpp_absl/types/span.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace log_internal {

bool ThreadIsLoggingToLogSink();

void LogToSinks(const absl::LogEntry& entry,
                absl::Span<absl::LogSink*> extra_sinks, bool extra_sinks_only);

void AddLogSink(absl::LogSink* sink);
void RemoveLogSink(absl::LogSink* sink);
void FlushLogSinks();

}
ABSL_NAMESPACE_END
}

#endif
