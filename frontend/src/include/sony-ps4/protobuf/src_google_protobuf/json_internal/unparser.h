
#ifndef GOOGLE_PROTOBUF_JSON_INTERNAL_UNPARSER_H__
#define GOOGLE_PROTOBUF_JSON_INTERNAL_UNPARSER_H__

#include <string>

#include "abseil-cpp_absl/strings/string_view.h"
#include "protobuf/src_google_protobuf/json_internal/writer.h"
#include "protobuf/src_google_protobuf/message.h"
#include "protobuf/src_google_protobuf/util/type_resolver.h"

namespace google {
namespace protobuf {
namespace json_internal {
absl::Status MessageToJsonStream(const Message& message,
                                 io::ZeroCopyOutputStream* json_output,
                                 json_internal::WriterOptions options);

absl::Status BinaryToJsonStream(google::protobuf::util::TypeResolver* resolver,
                                const std::string& type_url,
                                io::ZeroCopyInputStream* binary_input,
                                io::ZeroCopyOutputStream* json_output,
                                json_internal::WriterOptions options);
}
}
}

#endif
