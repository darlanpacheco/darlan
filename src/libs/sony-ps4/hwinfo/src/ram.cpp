
#include <hwinfo_include_hwinfo/ram.h>

namespace hwinfo {

const std::vector<Memory::Module>& Memory::modules() const { return _modules; }

int64_t Memory::total_Bytes() const {
  int64_t sum = 0;
  for (const auto& module : _modules) {
    sum += module.total_Bytes;
  }
  return sum;
}

}
