

#ifndef GOOGLE_PROTOBUF_UTIL_TYPE_RESOLVER_UTIL_H__
#define GOOGLE_PROTOBUF_UTIL_TYPE_RESOLVER_UTIL_H__

#include "protobuf/src_google_protobuf/type.pb.h"
#include "abseil-cpp_absl/strings/string_view.h"
#include "protobuf/src_google_protobuf/descriptor.h"

#include "protobuf/src_google_protobuf/port_def.inc"

namespace google {
namespace protobuf {
class DescriptorPool;
namespace util {
class TypeResolver;

PROTOBUF_EXPORT TypeResolver* NewTypeResolverForDescriptorPool(
    absl::string_view url_prefix, const DescriptorPool* pool);

PROTOBUF_EXPORT google::protobuf::Type ConvertDescriptorToType(
    absl::string_view url_prefix, const Descriptor& descriptor);

PROTOBUF_EXPORT google::protobuf::Enum ConvertDescriptorToType(
    const EnumDescriptor& descriptor);

}
}
}

#include "protobuf/src_google_protobuf/port_undef.inc"

#endif
