#ifndef ABSL_STATUS_STATUS_PAYLOAD_PRINTER_H_
#define ABSL_STATUS_STATUS_PAYLOAD_PRINTER_H_

#include <string>

#include "abseil-cpp_absl/base/nullability.h"
#include "abseil-cpp_absl/strings/cord.h"
#include "abseil-cpp_absl/strings/string_view.h"
#include "abseil-cpp_absl/types/optional.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace status_internal {

using StatusPayloadPrinter = absl::optional<std::string> (*absl_nullable)(
    absl::string_view, const absl::Cord&);

void SetStatusPayloadPrinter(StatusPayloadPrinter);

StatusPayloadPrinter GetStatusPayloadPrinter();

}
ABSL_NAMESPACE_END
}

#endif
