
#include "protobuf/src_google_protobuf/raw_ptr.h"

#include <algorithm>

#include "abseil-cpp_absl/base/attributes.h"
#include "abseil-cpp_absl/base/optimization.h"

#include "protobuf/src_google_protobuf/port_def.inc"

namespace google {
namespace protobuf {
namespace internal {

ABSL_CONST_INIT PROTOBUF_EXPORT ABSL_CACHELINE_ALIGNED const char
    kZeroBuffer[std::max(ABSL_CACHELINE_SIZE, 64)] = {};

}
}
}

#include "protobuf/src_google_protobuf/port_undef.inc"
