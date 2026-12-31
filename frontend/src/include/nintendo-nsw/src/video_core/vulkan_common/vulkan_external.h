#pragma once

#include <vector>

#include "common/common_types.h"
#include "video_core/vulkan_common/vulkan_wrapper.h"

namespace Vulkan {

struct External {
    VkInstance instance{};
    VkPhysicalDevice physical{};
    VkDevice device{};
    VkQueue queue{};
    u32 family{};
    PFN_vkGetInstanceProcAddr get_instance_proc_addr{};
    bool needs_only{};
};

External& GetExternal();

void PrepareNeeds(VkInstance instance, VkPhysicalDevice physical, PFN_vkGetInstanceProcAddr get_instance_proc_addr,
                  std::vector<const char*>& extensions, const void*& features);
void ReleaseNeeds();

vk::Instance WrapExternalInstance(vk::InstanceDispatch& dld);

}
