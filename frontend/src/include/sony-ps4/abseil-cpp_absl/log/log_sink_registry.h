
#ifndef ABSL_LOG_LOG_SINK_REGISTRY_H_
#define ABSL_LOG_LOG_SINK_REGISTRY_H_

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/base/nullability.h"
#include "abseil-cpp_absl/log/internal/log_sink_set.h"
#include "abseil-cpp_absl/log/log_sink.h"

namespace absl {
ABSL_NAMESPACE_BEGIN

inline void AddLogSink(absl::LogSink* absl_nonnull sink) {
  log_internal::AddLogSink(sink);
}
inline void RemoveLogSink(absl::LogSink* absl_nonnull sink) {
  log_internal::RemoveLogSink(sink);
}

inline void FlushLogSinks() { log_internal::FlushLogSinks(); }

ABSL_NAMESPACE_END
}

#endif
