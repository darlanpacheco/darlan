#include "protobuf/src_google_protobuf/internal_feature_helper.h"

#include <string>

#include "abseil-cpp_absl/log/absl_check.h"
#include "abseil-cpp_absl/strings/escaping.h"
#include "abseil-cpp_absl/strings/string_view.h"
#include "protobuf/src_google_protobuf/descriptor.h"
#include "protobuf/src_google_protobuf/descriptor.pb.h"
#include "protobuf/src_google_protobuf/extension_set.h"
#include "protobuf/src_google_protobuf/feature_resolver.h"

namespace google {
namespace protobuf {
namespace internal {
FeatureSet InternalFeatureHelper::ParseAndGetEditionResolvedFeatureSet(
    absl::string_view data, Edition edition) {
  FeatureSetDefaults defaults;
  std::string unescaped_data;
  absl::Base64Unescape(data, &unescaped_data);
  ABSL_CHECK(defaults.ParseFromString(unescaped_data));
  auto edition_feature_set = GetEditionFeatureSetDefaults(edition, defaults);
  ABSL_CHECK_OK(edition_feature_set);
  return *edition_feature_set;
}
}
}
}
