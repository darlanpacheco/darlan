#include <memory>

#include "video_core/vulkan_common/vulkan_device.h"
#include "video_core/vulkan_common/vulkan_external.h"

namespace Vulkan {
namespace {

vk::InstanceDispatch needs_dld;
std::unique_ptr<Device> needs_device;

} // namespace

External& GetExternal() {
    static External external;
    return external;
}

vk::Instance WrapExternalInstance(vk::InstanceDispatch& dld) {
    External& external = GetExternal();
    dld.vkGetInstanceProcAddr = external.get_instance_proc_addr;
    if (!vk::Load(dld) || !vk::Load(external.instance, dld)) {
        throw vk::Exception(VK_ERROR_INITIALIZATION_FAILED);
    }
    dld.vkDestroyInstance = [](VkInstance, const VkAllocationCallbacks*) {};
    return vk::Instance(external.instance, dld);
}

void PrepareNeeds(VkInstance instance, VkPhysicalDevice physical, PFN_vkGetInstanceProcAddr get_instance_proc_addr,
                  std::vector<const char*>& extensions, const void*& features) {
    External& external = GetExternal();
    external.instance = instance;
    external.physical = physical;
    external.get_instance_proc_addr = get_instance_proc_addr;
    external.needs_only = true;
    const vk::Instance wrapped = WrapExternalInstance(needs_dld);
    needs_device = std::make_unique<Device>(instance, vk::PhysicalDevice(physical, needs_dld), VkSurfaceKHR{}, needs_dld);
    external.needs_only = false;
    extensions = needs_device->NeededExtensions();
    features = needs_device->NeededFeatures();
}

void ReleaseNeeds() {
    needs_device.reset();
}

} // namespace Vulkan
