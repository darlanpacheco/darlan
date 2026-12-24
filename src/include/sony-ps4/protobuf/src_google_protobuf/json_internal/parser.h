
#ifndef GOOGLE_PROTOBUF_JSON_INTERNAL_PARSER_H__
#define GOOGLE_PROTOBUF_JSON_INTERNAL_PARSER_H__

#include <string>

#include "protobuf/src_google_protobuf/json_internal/lexer.h"
#include "protobuf/src_google_protobuf/message.h"
#include "protobuf/src_google_protobuf/util/type_resolver.h"

namespace google {
namespace protobuf {
namespace json_internal {
absl::Status JsonStreamToMessage(io::ZeroCopyInputStream* input,
                                 Message* message,
                                 json_internal::ParseOptions options);

absl::Status JsonToBinaryStream(google::protobuf::util::TypeResolver* resolver,
                                const std::string& type_url,
                                io::ZeroCopyInputStream* json_input,
                                io::ZeroCopyOutputStream* binary_output,
                                json_internal::ParseOptions options);
}
}
}

#endif
