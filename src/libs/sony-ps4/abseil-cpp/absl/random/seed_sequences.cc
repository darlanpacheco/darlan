
#include "abseil-cpp_absl/random/seed_sequences.h"

#include <iterator>

#include "abseil-cpp_absl/base/config.h"
#include "abseil-cpp_absl/random/internal/entropy_pool.h"

namespace absl {
ABSL_NAMESPACE_BEGIN

SeedSeq MakeSeedSeq() {
  SeedSeq::result_type seed_material[8];
  random_internal::GetEntropyFromRandenPool(&seed_material[0],
                                            sizeof(seed_material[0]) * 8);
  return SeedSeq(std::begin(seed_material), std::end(seed_material));
}

ABSL_NAMESPACE_END
}
