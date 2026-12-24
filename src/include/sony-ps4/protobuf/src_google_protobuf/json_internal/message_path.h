
#ifndef GOOGLE_PROTOBUF_JSON_INTERNAL_MESSAGE_PATH_H__
#define GOOGLE_PROTOBUF_JSON_INTERNAL_MESSAGE_PATH_H__

#include <string>
#include <vector>

#include "abseil-cpp_absl/cleanup/cleanup.h"
#include "abseil-cpp_absl/strings/string_view.h"
#include "protobuf/src_google_protobuf/descriptor.h"

namespace google {
namespace protobuf {
namespace json_internal {
class MessagePath {
 public:
  explicit MessagePath(absl::string_view message_root)
      : components_(
            {Component{FieldDescriptor::TYPE_MESSAGE, message_root, "", -1}}) {}

  auto Push(absl::string_view field_name, FieldDescriptor::Type type,
            absl::string_view type_name = "") {
    components_.push_back(Component{type, type_name, field_name, -1});
    return absl::MakeCleanup([this] { components_.pop_back(); });
  }

  void NextRepeated() { ++components_.back().repeated_index; }

  void Describe(std::string& out) const;

 private:
  struct Component {
    FieldDescriptor::Type type;
    absl::string_view type_name, field_name;
    int32_t repeated_index;
  };
  std::vector<Component> components_;
};
}
}
}

#endif
