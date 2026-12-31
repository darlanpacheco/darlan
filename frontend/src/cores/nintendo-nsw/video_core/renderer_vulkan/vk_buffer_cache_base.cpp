
#include "video_core/buffer_cache/buffer_cache.h"
#include "video_core/renderer_vulkan/vk_buffer_cache.h"

namespace VideoCommon {
template class VideoCommon::BufferCache<Vulkan::BufferCacheParams>;
}
