
#ifndef GOOGLE_PROTOBUF_NAMING_STYLE_H__
#define GOOGLE_PROTOBUF_NAMING_STYLE_H__

#include <string>

#include "abseil-cpp_absl/status/status.h"
#include "abseil-cpp_absl/strings/string_view.h"

#include "protobuf/src_google_protobuf/port_def.inc"

namespace google {
namespace protobuf {
namespace internal {

PROTOBUF_EXPORT bool ContainsBadUnderscores(absl::string_view name);

PROTOBUF_EXPORT absl::Status IsValidTitleCaseName(absl::string_view name);
PROTOBUF_EXPORT absl::Status IsValidLowerSnakeCaseName(absl::string_view name);
PROTOBUF_EXPORT absl::Status IsValidUpperSnakeCaseName(absl::string_view name);

}
}
}

#include "protobuf/src_google_protobuf/port_undef.inc"

#endif
