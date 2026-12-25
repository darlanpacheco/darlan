
#include "protobuf/src_google_protobuf/reflection_mode.h"

#include "protobuf/src_google_protobuf/port_def.inc"

namespace google {
namespace protobuf {
namespace internal {

#if !defined(PROTOBUF_NO_THREADLOCAL)

#if defined(PROTOBUF_USE_DLLS) && defined(_WIN32)
ReflectionMode& ScopedReflectionMode::reflection_mode() {
  static PROTOBUF_THREAD_LOCAL ReflectionMode reflection_mode =
      ReflectionMode::kDefault;
  return reflection_mode;
}
#else
PROTOBUF_CONSTINIT PROTOBUF_THREAD_LOCAL ReflectionMode
    ScopedReflectionMode::reflection_mode_ = ReflectionMode::kDefault;
#endif

#endif

}
}
}

#include "protobuf/src_google_protobuf/port_undef.inc"
