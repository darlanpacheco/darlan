#ifndef ABSL_DEBUGGING_SYMBOLIZE_H_
#define ABSL_DEBUGGING_SYMBOLIZE_H_

#include "abseil-cpp_absl/debugging/internal/symbolize.h"

namespace absl {
ABSL_NAMESPACE_BEGIN

void InitializeSymbolizer(const char* argv0);
bool Symbolize(const void *pc, char *out, int out_size);

ABSL_NAMESPACE_END
}

#endif
