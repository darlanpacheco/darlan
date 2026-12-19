#pragma once

#include <vector>

#include "common/common_types.h"
#include "video_core/vulkan_common/vulkan_wrapper.h"

namespace Vulkan {

// The Vulkan objects of the frontend: the core renders with them and never creates an instance, a device or a window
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

// Before the frontend creates its device: what Eden asks of it (device extensions without VK_KHR_swapchain, and the
// feature chain starting at VkPhysicalDeviceFeatures2). Both stay valid until ReleaseNeeds
void PrepareNeeds(VkInstance instance, VkPhysicalDevice physical, PFN_vkGetInstanceProcAddr get_instance_proc_addr,
                  std::vector<const char*>& extensions, const void*& features);
void ReleaseNeeds();

// The instance of the frontend as Eden's wrapper (it never destroys it)
vk::Instance WrapExternalInstance(vk::InstanceDispatch& dld);

} // namespace Vulkan
