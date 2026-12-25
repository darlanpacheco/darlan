
#pragma once

#include "video_core/renderer_vulkan/vk_common.h"

namespace VideoCore {

bool IsVulkanFormatCompatible(vk::Format base, vk::Format view);

}
