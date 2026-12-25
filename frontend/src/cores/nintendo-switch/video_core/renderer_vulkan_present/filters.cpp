


#include <vulkan/vulkan_core.h>
#include "common/assert.h"
#include "common/common_types.h"

#include "video_core_host_shaders/vulkan_present_frag_spv.h"
#include "video_core/renderer_vulkan_present/filters.h"
#include "video_core/renderer_vulkan_present/util.h"
#include "video_core/renderer_vulkan/vk_shader_util.h"
#include "video_core/vulkan_common/vulkan_device.h"

namespace Vulkan {

std::unique_ptr<WindowAdaptPass> MakeNearestNeighbor(const Device& device, MemoryAllocator& memory_allocator, VkFormat frame_format) {
    return std::make_unique<WindowAdaptPass>(device, memory_allocator, frame_format, CreateNearestNeighborSampler(device),
        BuildShader(device, VULKAN_PRESENT_FRAG_SPV));
}

}
