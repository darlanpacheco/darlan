#pragma once

#include <condition_variable>
#include <mutex>
#include <boost/container/deque.hpp>

#include "common/common_types.h"
#include "video_core/vulkan_common/vulkan_memory_allocator.h"
#include "video_core/vulkan_common/vulkan_wrapper.h"

namespace Vulkan {

class Device;
class Scheduler;

struct Frame {
    u32 width;
    u32 height;
    u32 index;
    vk::Image image;
    vk::ImageView image_view;
    vk::ImageView storage_view;
    vk::Framebuffer framebuffer;
    vk::CommandBuffer cmdbuf;
    vk::Semaphore render_ready;
    vk::Fence present_done;
    bool storage_capable{};
};

/// What the frontend shows: the image Eden rendered, in SHADER_READ_ONLY_OPTIMAL
struct PublishedFrame {
    VkImage image;
    VkImageView view;
    VkFormat format;
    u32 width;
    u32 height;
};

/// The frames Eden renders to. A finished frame is handed to the frontend instead of a swapchain
class PresentManager {
public:
    PresentManager(const Device& device, MemoryAllocator& memory_allocator, Scheduler& scheduler);
    ~PresentManager();

    /// A free frame to render to
    Frame* GetRenderFrame();

    /// The frame is rendered (its render_ready semaphore is signaled by the submit): moves it to SHADER_READ_ONLY and
    /// keeps it for the frontend
    void Present(Frame* frame);

    void RecreateFrame(Frame* frame, u32 width, u32 height, VkFormat image_view_format,
                       VkRenderPass rd, bool storage);

    [[nodiscard]] bool NeedsStorage(const Frame* frame, bool required) const;

    void WaitPresent();

    /// The newest finished frame, called by the frontend's thread. The frame stays valid until the second next call
    [[nodiscard]] bool GetPublished(PublishedFrame& published);

    [[nodiscard]] std::size_t SwapchainImageCount() const { return frame_count; }
    [[nodiscard]] VkFormat SwapchainImageFormat() const { return VK_FORMAT_B8G8R8A8_UNORM; }

private:
    void Release(Frame* frame);

    const Device& device;
    MemoryAllocator& memory_allocator;
    Scheduler& scheduler;
    vk::CommandPool cmdpool;
    std::vector<Frame> frames;
    std::size_t frame_count{};
    boost::container::deque<Frame*> free_queue;
    std::condition_variable free_cv;
    std::mutex mutex;
    Frame* ready{};
    Frame* shown{};
    Frame* shown_before{};
};

} // namespace Vulkan
