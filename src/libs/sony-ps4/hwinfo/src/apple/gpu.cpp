
#include "hwinfo_include_hwinfo/platform.h"

#ifdef HWINFO_APPLE

#include <regex>
#include <string>
#include <vector>

#include "hwinfo_include_hwinfo/gpu.h"

namespace hwinfo {

std::vector<GPU> getAllGPUs() {
  std::vector<GPU> gpus{};
  return gpus;
}

}

#endif