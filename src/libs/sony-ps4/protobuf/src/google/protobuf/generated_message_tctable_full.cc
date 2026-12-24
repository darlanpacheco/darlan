
#include <cstdint>

#include "abseil-cpp_absl/base/optimization.h"
#include "protobuf/src_google_protobuf/extension_set.h"
#include "protobuf/src_google_protobuf/generated_message_tctable_impl.h"
#include "protobuf/src_google_protobuf/message.h"
#include "protobuf/src_google_protobuf/message_lite.h"
#include "protobuf/src_google_protobuf/parse_context.h"
#include "protobuf/src_google_protobuf/unknown_field_set.h"
#include "protobuf/src_google_protobuf/wire_format.h"
#include "protobuf/src_google_protobuf/wire_format_lite.h"

#include "protobuf/src_google_protobuf/port_def.inc"

namespace google {
namespace protobuf {
namespace internal {

const char* TcParser::GenericFallback(PROTOBUF_TC_PARAM_DECL) {
  PROTOBUF_MUSTTAIL return GenericFallbackImpl<Message, UnknownFieldSet>(
      PROTOBUF_TC_PARAM_PASS);
}

const char* TcParser::ReflectionFallback(PROTOBUF_TC_PARAM_DECL) {
  bool must_fallback_to_generic = (ptr == nullptr);
  if (ABSL_PREDICT_FALSE(must_fallback_to_generic)) {
    PROTOBUF_MUSTTAIL return GenericFallback(PROTOBUF_TC_PARAM_PASS);
  }

  SyncHasbits(msg, hasbits, table);
  uint32_t tag = data.tag();
  if (tag == 0 || (tag & 7) == WireFormatLite::WIRETYPE_END_GROUP) {
    ctx->SetLastTag(tag);
    return ptr;
  }

  auto* full_msg = DownCastMessage<Message>(msg);
  auto* descriptor = full_msg->GetDescriptor();
  auto* reflection = full_msg->GetReflection();
  int field_number = WireFormatLite::GetTagFieldNumber(tag);
  const FieldDescriptor* field = descriptor->FindFieldByNumber(field_number);

  if (field == nullptr && descriptor->IsExtensionNumber(field_number)) {
    if (ctx->data().pool == nullptr) {
      field = reflection->FindKnownExtensionByNumber(field_number);
    } else {
      field = ctx->data().pool->FindExtensionByNumber(descriptor, field_number);
    }
  }

  return WireFormat::_InternalParseAndMergeField(full_msg, ptr, ctx, tag,
                                                 reflection, field);
}

const char* TcParser::ReflectionParseLoop(PROTOBUF_TC_PARAM_DECL) {
  (void)data;
  (void)table;
  (void)hasbits;
  return WireFormat::_InternalParse(DownCastMessage<Message>(msg), ptr, ctx);
}

const char* TcParser::MessageSetWireFormatParseLoop(
    PROTOBUF_TC_PARAM_NO_DATA_DECL) {
  PROTOBUF_MUSTTAIL return MessageSetWireFormatParseLoopImpl<Message>(
      PROTOBUF_TC_PARAM_NO_DATA_PASS);
}

}
}
}

#include "protobuf/src_google_protobuf/port_undef.inc"
