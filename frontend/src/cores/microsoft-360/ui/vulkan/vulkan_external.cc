#include "xenia/ui/vulkan/vulkan_external.h"

#include <array>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

#include "xenia/ui/vulkan/vulkan_device.h"
#include "xenia/ui/vulkan/vulkan_instance.h"
#include "xenia/ui/vulkan/vulkan_presenter.h"
#include "xenia/ui/vulkan/vulkan_util.h"

namespace xe {
namespace ui {
namespace vulkan {

namespace {

std::vector<std::pair<const void*, size_t>> structure_sizes;
std::vector<std::unique_ptr<uint64_t[]>> structure_copies;
std::vector<std::string> extension_names;
std::vector<const char*> extension_pointers;
VkPhysicalDeviceFeatures2 needs_features = {
    VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2};

struct Slot {
  VkImage image = VK_NULL_HANDLE;
  VkImageView view = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  VkCommandPool pool = VK_NULL_HANDLE;
  VkCommandBuffer commands = VK_NULL_HANDLE;
  VkFence fence = VK_NULL_HANDLE;
  uint32_t width = 0;
  uint32_t height = 0;
  uint64_t order = 0;
};

constexpr size_t kSlots = 5;
std::mutex slot_mutex;
std::array<Slot, kSlots> slots;
const VulkanDevice* slot_device = nullptr;
size_t slot_current = kSlots;
size_t slot_previous = kSlots;
uint64_t slot_order = 0;

void DestroySlot(Slot& slot) {
  if (!slot_device) {
    return;
  }
  const VulkanDevice::Functions& dfn = slot_device->functions();
  const VkDevice device = slot_device->device();
  if (slot.fence) {
    if (slot.order) {
      dfn.vkWaitForFences(device, 1, &slot.fence, VK_TRUE, UINT64_MAX);
    }
    dfn.vkDestroyFence(device, slot.fence, nullptr);
  }
  if (slot.pool) {
    dfn.vkDestroyCommandPool(device, slot.pool, nullptr);
  }
  if (slot.view) {
    dfn.vkDestroyImageView(device, slot.view, nullptr);
  }
  if (slot.image) {
    dfn.vkDestroyImage(device, slot.image, nullptr);
  }
  if (slot.memory) {
    dfn.vkFreeMemory(device, slot.memory, nullptr);
  }
  slot = Slot();
}

bool CreateSlot(Slot& slot, uint32_t width, uint32_t height) {
  const VulkanDevice::Functions& dfn = slot_device->functions();
  const VkDevice device = slot_device->device();

  VkImageCreateInfo image_info = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
  image_info.imageType = VK_IMAGE_TYPE_2D;
  image_info.format = VulkanPresenter::kGuestOutputFormat;
  image_info.extent = {width, height, 1};
  image_info.mipLevels = 1;
  image_info.arrayLayers = 1;
  image_info.samples = VK_SAMPLE_COUNT_1_BIT;
  image_info.tiling = VK_IMAGE_TILING_OPTIMAL;
  image_info.usage =
      VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
  image_info.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
  image_info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;
  if (!util::CreateDedicatedAllocationImage(
          slot_device, image_info, util::MemoryPurpose::kDeviceLocal,
          slot.image, slot.memory)) {
    return false;
  }

  VkImageViewCreateInfo view_info = {VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
  view_info.image = slot.image;
  view_info.viewType = VK_IMAGE_VIEW_TYPE_2D;
  view_info.format = VulkanPresenter::kGuestOutputFormat;
  view_info.subresourceRange = util::InitializeSubresourceRange();

  VkCommandPoolCreateInfo pool_info = {
      VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
  pool_info.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
  pool_info.queueFamilyIndex = slot_device->queue_family_graphics_compute();

  VkFenceCreateInfo fence_info = {VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};

  if (dfn.vkCreateImageView(device, &view_info, nullptr, &slot.view) !=
          VK_SUCCESS ||
      dfn.vkCreateCommandPool(device, &pool_info, nullptr, &slot.pool) !=
          VK_SUCCESS ||
      dfn.vkCreateFence(device, &fence_info, nullptr, &slot.fence) !=
          VK_SUCCESS) {
    return false;
  }

  VkCommandBufferAllocateInfo commands_info = {
      VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
  commands_info.commandPool = slot.pool;
  commands_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
  commands_info.commandBufferCount = 1;
  if (dfn.vkAllocateCommandBuffers(device, &commands_info, &slot.commands) !=
      VK_SUCCESS) {
    return false;
  }
  slot.width = width;
  slot.height = height;
  return true;
}

bool IsFinished(const Slot& slot) {
  return slot.order &&
         slot_device->functions().vkGetFenceStatus(slot_device->device(),
                                                   slot.fence) == VK_SUCCESS;
}

VkImageMemoryBarrier Barrier(VkImage image, VkAccessFlags source_access,
                             VkAccessFlags target_access,
                             VkImageLayout source_layout,
                             VkImageLayout target_layout) {
  VkImageMemoryBarrier barrier = {VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER};
  barrier.srcAccessMask = source_access;
  barrier.dstAccessMask = target_access;
  barrier.oldLayout = source_layout;
  barrier.newLayout = target_layout;
  barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  barrier.image = image;
  barrier.subresourceRange = util::InitializeSubresourceRange();
  return barrier;
}

}  // namespace

External& GetExternal() {
  static External external;
  return external;
}

void PrepareNeeds() {
  structure_sizes.clear();
  structure_copies.clear();
  extension_names.clear();
  extension_pointers.clear();
}

void AddNeedsStructure(const void* structure, size_t size) {
  structure_sizes.emplace_back(structure, size);
}

void KeepNeeds(const VkDeviceCreateInfo& create_info) {
  for (uint32_t i = 0; i < create_info.enabledExtensionCount; ++i) {
    const char* name = create_info.ppEnabledExtensionNames[i];
    if (std::strcmp(name, VK_KHR_SWAPCHAIN_EXTENSION_NAME)) {
      extension_names.emplace_back(name);
    }
  }
  for (const std::string& name : extension_names) {
    extension_pointers.push_back(name.c_str());
  }

  needs_features.features = *create_info.pEnabledFeatures;
  void** link = &needs_features.pNext;
  *link = nullptr;
  for (const VkBaseInStructure* structure =
           static_cast<const VkBaseInStructure*>(create_info.pNext);
       structure; structure = structure->pNext) {
    for (const auto& [address, size] : structure_sizes) {
      if (address != structure) {
        continue;
      }
      structure_copies.push_back(std::make_unique<uint64_t[]>(size / 8 + 1));
      auto* copy = reinterpret_cast<VkBaseOutStructure*>(
          structure_copies.back().get());
      std::memcpy(copy, structure, size);
      copy->pNext = nullptr;
      *link = copy;
      link = reinterpret_cast<void**>(&copy->pNext);
      break;
    }
  }
}

const char* const* GetNeedsExtensions(uint32_t& count) {
  count = uint32_t(extension_pointers.size());
  return extension_pointers.data();
}

const void* GetNeedsFeatures() { return &needs_features; }

std::unique_ptr<VulkanInstance> VulkanInstance::Wrap() {
  const External& external = GetExternal();
  std::unique_ptr<VulkanInstance> vulkan_instance(new VulkanInstance());
  Functions& ifn = vulkan_instance->functions_;
  ifn.vkGetInstanceProcAddr = external.get_instance_proc_addr;
  vulkan_instance->instance_ = external.instance;
  vulkan_instance->api_version_ = VK_MAKE_API_VERSION(0, 1, 3, 0);
  vulkan_instance->extensions_.ext_1_1_KHR_get_physical_device_properties2 =
      true;

  bool functions_loaded = true;
#define XE_UI_VULKAN_FUNCTION(name)                                     \
  functions_loaded &= (ifn.name = PFN_##name(ifn.vkGetInstanceProcAddr( \
                           external.instance, #name))) != nullptr;
#include "xenia/ui/vulkan_functions/instance_1_0.inc"
#define XE_UI_VULKAN_FUNCTION_PROMOTED(extension_name, core_name) \
  functions_loaded &=                                             \
      (ifn.core_name = PFN_##core_name(ifn.vkGetInstanceProcAddr( \
           external.instance, #core_name))) != nullptr;
#include "xenia/ui/vulkan_functions/instance_1_1_khr_get_physical_device_properties2.inc"
#undef XE_UI_VULKAN_FUNCTION_PROMOTED
#undef XE_UI_VULKAN_FUNCTION
  if (!functions_loaded) {
    vulkan_instance->instance_ = VK_NULL_HANDLE;
    return nullptr;
  }
  return vulkan_instance;
}

void PublishImage(const VulkanDevice* vulkan_device, VkImage source,
                  uint32_t width, uint32_t height) {
  std::lock_guard<std::mutex> lock(slot_mutex);
  slot_device = vulkan_device;

  size_t index = kSlots;
  for (size_t i = 0; i < kSlots; ++i) {
    if (i == slot_current || i == slot_previous) {
      continue;
    }
    if (!slots[i].order) {
      index = i;
      break;
    }
    if (IsFinished(slots[i]) &&
        (index == kSlots || slots[i].order < slots[index].order)) {
      index = i;
    }
  }
  if (index == kSlots) {
    return;
  }

  Slot& slot = slots[index];
  if (slot.width != width || slot.height != height) {
    DestroySlot(slot);
    if (!CreateSlot(slot, width, height)) {
      DestroySlot(slot);
      return;
    }
  }

  const VulkanDevice::Functions& dfn = vulkan_device->functions();
  VkCommandBufferBeginInfo begin_info = {
      VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
  begin_info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
  if (dfn.vkBeginCommandBuffer(slot.commands, &begin_info) != VK_SUCCESS) {
    return;
  }

  VkImageMemoryBarrier before[2] = {
      Barrier(source, VulkanPresenter::kGuestOutputInternalAccessMask,
              VK_ACCESS_TRANSFER_READ_BIT,
              VulkanPresenter::kGuestOutputInternalLayout,
              VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL),
      Barrier(slot.image, 0, VK_ACCESS_TRANSFER_WRITE_BIT,
              VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL)};
  dfn.vkCmdPipelineBarrier(slot.commands, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                           VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, nullptr, 0,
                           nullptr, 2, before);

  VkImageCopy region = {};
  region.srcSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
  region.dstSubresource = region.srcSubresource;
  region.extent = {width, height, 1};
  dfn.vkCmdCopyImage(slot.commands, source,
                     VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, slot.image,
                     VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);

  VkImageMemoryBarrier after[2] = {
      Barrier(source, VK_ACCESS_TRANSFER_READ_BIT,
              VulkanPresenter::kGuestOutputInternalAccessMask,
              VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
              VulkanPresenter::kGuestOutputInternalLayout),
      Barrier(slot.image, VK_ACCESS_TRANSFER_WRITE_BIT,
              VK_ACCESS_SHADER_READ_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
              VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)};
  dfn.vkCmdPipelineBarrier(slot.commands, VK_PIPELINE_STAGE_TRANSFER_BIT,
                           VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, nullptr, 0,
                           nullptr, 2, after);
  if (dfn.vkEndCommandBuffer(slot.commands) != VK_SUCCESS) {
    return;
  }

  dfn.vkResetFences(vulkan_device->device(), 1, &slot.fence);
  VkSubmitInfo submit_info = {VK_STRUCTURE_TYPE_SUBMIT_INFO};
  submit_info.commandBufferCount = 1;
  submit_info.pCommandBuffers = &slot.commands;
  auto queue_acquisition = vulkan_device->AcquireQueue(
      vulkan_device->queue_family_graphics_compute(), 0);
  if (dfn.vkQueueSubmit(queue_acquisition.queue(), 1, &submit_info,
                        slot.fence) != VK_SUCCESS) {
    slot.order = 0;
    return;
  }
  slot.order = ++slot_order;
}

bool GetPublishedImage(PublishedImage& published_out) {
  std::lock_guard<std::mutex> lock(slot_mutex);
  size_t newest = slot_current;
  for (size_t i = 0; i < kSlots; ++i) {
    if (IsFinished(slots[i]) &&
        (newest == kSlots || slots[i].order > slots[newest].order)) {
      newest = i;
    }
  }
  if (newest == kSlots) {
    return false;
  }
  if (newest != slot_current) {
    slot_previous = slot_current;
    slot_current = newest;
  }
  const Slot& slot = slots[slot_current];
  published_out = {slot.image, slot.view, VulkanPresenter::kGuestOutputFormat,
                   slot.width, slot.height};
  return true;
}

void ReleasePublishedImages() {
  std::lock_guard<std::mutex> lock(slot_mutex);
  for (Slot& slot : slots) {
    DestroySlot(slot);
  }
  slot_device = nullptr;
  slot_current = kSlots;
  slot_previous = kSlots;
}

}  // namespace vulkan
}  // namespace ui
}  // namespace xe

struct VulkanNeeds {
  const char* const* extensions;
  uint32_t extensions_count;
  const void* features;
};

struct VulkanContext {
  void* instance;
  void* physical_device;
  void* device;
  void* queue;
  uint32_t queue_family;
  uint32_t features;
  void* get_instance_proc_addr;
  void* queue_secondary;
};

struct VulkanFrame {
  void* image;
  void* view;
  uint32_t format;
  uint32_t width;
  uint32_t height;
};

extern "C" void xenia_get_vulkan_needs(void* instance, void* physical_device,
                                       void* get_instance_proc_addr,
                                       VulkanNeeds* needs) {
  using namespace xe::ui::vulkan;
  External& external = GetExternal();
  external.instance = static_cast<VkInstance>(instance);
  external.physical_device = static_cast<VkPhysicalDevice>(physical_device);
  external.get_instance_proc_addr =
      reinterpret_cast<PFN_vkGetInstanceProcAddr>(get_instance_proc_addr);
  external.needs_only = true;
  PrepareNeeds();
  if (auto vulkan_instance = VulkanInstance::Create(true, 0)) {
    VulkanDevice::CreateIfSupported(vulkan_instance.get(),
                                    external.physical_device, true, true);
  }
  external.needs_only = false;
  needs->extensions = GetNeedsExtensions(needs->extensions_count);
  needs->features = GetNeedsFeatures();
}

extern "C" void xenia_set_vulkan(const VulkanContext* context) {
  xe::ui::vulkan::External& external = xe::ui::vulkan::GetExternal();
  external.instance = static_cast<VkInstance>(context->instance);
  external.physical_device =
      static_cast<VkPhysicalDevice>(context->physical_device);
  external.get_instance_proc_addr = reinterpret_cast<PFN_vkGetInstanceProcAddr>(
      context->get_instance_proc_addr);
  external.device = static_cast<VkDevice>(context->device);
  external.queue = static_cast<VkQueue>(context->queue_secondary);
  external.queue_family = context->queue_family;
}

extern "C" void xenia_get_vulkan_frame(VulkanFrame* frame) {
  *frame = {};
  xe::ui::vulkan::PublishedImage published;
  if (!xe::ui::vulkan::GetPublishedImage(published)) {
    return;
  }
  frame->image = reinterpret_cast<void*>(published.image);
  frame->view = reinterpret_cast<void*>(published.view);
  frame->format = static_cast<uint32_t>(published.format);
  frame->width = published.width;
  frame->height = published.height;
}
