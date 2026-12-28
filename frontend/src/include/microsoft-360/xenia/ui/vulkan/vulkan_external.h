#ifndef XENIA_UI_VULKAN_VULKAN_EXTERNAL_H_
#define XENIA_UI_VULKAN_VULKAN_EXTERNAL_H_

#include <cstddef>
#include <cstdint>

#include "xenia/ui/vulkan/vulkan_api.h"

namespace xe {
namespace ui {
namespace vulkan {

class VulkanDevice;

struct External {
  VkInstance instance = VK_NULL_HANDLE;
  PFN_vkGetInstanceProcAddr get_instance_proc_addr = nullptr;
  VkPhysicalDevice physical_device = VK_NULL_HANDLE;
  VkDevice device = VK_NULL_HANDLE;
  VkQueue queue = VK_NULL_HANDLE;
  uint32_t queue_family = 0;
  bool needs_only = false;
};

struct PublishedImage {
  VkImage image = VK_NULL_HANDLE;
  VkImageView view = VK_NULL_HANDLE;
  VkFormat format = VK_FORMAT_UNDEFINED;
  uint32_t width = 0;
  uint32_t height = 0;
};

External& GetExternal();

void PrepareNeeds();
void AddNeedsStructure(const void* structure, size_t size);
void KeepNeeds(const VkDeviceCreateInfo& create_info);
const char* const* GetNeedsExtensions(uint32_t& count);
const void* GetNeedsFeatures();

void PublishImage(const VulkanDevice* vulkan_device, VkImage source,
                  uint32_t width, uint32_t height);
bool GetPublishedImage(PublishedImage& published_out);
void ReleasePublishedImages();

}  // namespace vulkan
}  // namespace ui
}  // namespace xe

#endif
