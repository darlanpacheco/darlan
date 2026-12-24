

#ifndef GOOGLE_PROTOBUF_UTIL_TYPE_RESOLVER_H__
#define GOOGLE_PROTOBUF_UTIL_TYPE_RESOLVER_H__

#include <string>

#include "protobuf/src_google_protobuf/any.pb.h"
#include "protobuf/src_google_protobuf/type.pb.h"
#include "abseil-cpp_absl/status/status.h"
#include "protobuf/src_google_protobuf/port.h"


#include "protobuf/src_google_protobuf/port_def.inc"

namespace google {
namespace protobuf {
class DescriptorPool;
namespace util {

class PROTOBUF_EXPORT TypeResolver {
 public:
  TypeResolver() = default;
  TypeResolver(const TypeResolver&) = delete;
  TypeResolver& operator=(const TypeResolver&) = delete;
  virtual ~TypeResolver() = default;

  virtual absl::Status ResolveMessageType(
      const std::string& type_url, google::protobuf::Type* message_type) = 0;

  virtual absl::Status ResolveEnumType(const std::string& type_url,
                                       google::protobuf::Enum* enum_type) = 0;
};

}
}
}

#include "protobuf/src_google_protobuf/port_undef.inc"

#endif
