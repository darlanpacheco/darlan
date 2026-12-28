#ifndef XENIA_GPU_VULKAN_DRAW_RESOLUTION_SCALE_SPECIALIZATION_H_
#define XENIA_GPU_VULKAN_DRAW_RESOLUTION_SCALE_SPECIALIZATION_H_

#include <cstddef>

#include "xenia/gpu/draw_resolution_scale.h"
#include "xenia/ui/vulkan/vulkan_api.h"

namespace xe {
namespace gpu {
namespace vulkan {

inline const VkSpecializationInfo* GetDrawResolutionScaleSpecialization() {
  static constexpr VkSpecializationMapEntry kEntries[] = {
      {0, offsetof(DrawResolutionScale, host), sizeof(uint32_t)},
      {1, offsetof(DrawResolutionScale, guest), sizeof(uint32_t)},
  };
  static const VkSpecializationInfo info = {
      2, kEntries, sizeof(draw_resolution_scale), &draw_resolution_scale};
  return &info;
}

}
}
}

#endif
