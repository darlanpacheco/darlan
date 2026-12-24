
#ifndef ABSL_DEBUGGING_INTERNAL_DECODE_RUST_PUNYCODE_H_
#define ABSL_DEBUGGING_INTERNAL_DECODE_RUST_PUNYCODE_H_

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/base/nullability.h"

namespace absl {
ABSL_NAMESPACE_BEGIN
namespace debugging_internal {

struct DecodeRustPunycodeOptions {
  const char* absl_nonnull punycode_begin;
  const char* absl_nonnull punycode_end;
  char* absl_nonnull out_begin;
  char* absl_nonnull out_end;
};

char* absl_nullable DecodeRustPunycode(DecodeRustPunycodeOptions options);

}
ABSL_NAMESPACE_END
}

#endif
