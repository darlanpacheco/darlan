

#include "protobuf/src_google_protobuf/repeated_field.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <string>

#include "abseil-cpp_absl/base/optimization.h"
#include "abseil-cpp_absl/log/absl_check.h"
#include "abseil-cpp_absl/log/absl_log.h"
#include "abseil-cpp_absl/strings/cord.h"
#include "protobuf/src_google_protobuf/repeated_ptr_field.h"

#include "protobuf/src_google_protobuf/port_def.inc"


namespace google {
namespace protobuf {

namespace internal {

void LogIndexOutOfBounds(int index, int size) {
  ABSL_DLOG(FATAL) << "Index " << index << " out of bounds " << size;
}

[[noreturn]] void LogIndexOutOfBoundsAndAbort(int64_t index, int64_t size,
                                              BoundsCheckMessageType type) {
  switch (type) {
    case BoundsCheckMessageType::kIndex:
      ABSL_LOG(FATAL) << "Index (" << index
                      << ") out of bounds of container with size (" << size
                      << ")";
      break;
    case BoundsCheckMessageType::kGe:
      ABSL_LOG(FATAL) << "Value (" << index
                      << ") must be greater than or equal to limit (" << size
                      << ")";
      break;
    case BoundsCheckMessageType::kLe:
      ABSL_LOG(FATAL) << "Value (" << index
                      << ") must be less than or equal to limit (" << size
                      << ")";
      break;
  }
  ABSL_UNREACHABLE();
}

[[noreturn]] void LogSelfMergeAndAbort() noexcept {
  ABSL_LOG(FATAL)
      << "MergeFrom called with self-reference; "
         "merging a RepeatedField with itself is undefined behavior.";
}
}

template <>
PROTOBUF_EXPORT_TEMPLATE_DEFINE size_t
RepeatedField<absl::Cord>::SpaceUsedExcludingSelfLong() const {
  size_t result = size() * sizeof(absl::Cord);
  for (int i = 0; i < size(); i++) {
    result += Get(i).size();
  }
  return result;
}


}
}

#include "protobuf/src_google_protobuf/port_undef.inc"
