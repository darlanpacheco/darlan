
#pragma once

#include <mutex>
#include <span>

#include "audio_core/renderer_upsampler/upsampler_info.h"
#include "common/common_types.h"

namespace AudioCore::Renderer {
class UpsamplerManager {
public:
    UpsamplerManager(u32 count, std::span<UpsamplerInfo> infos, std::span<s32> workbuffer);

    UpsamplerInfo* Allocate();

    void Free(UpsamplerInfo* info);

private:
    const u32 count;
    std::span<UpsamplerInfo> upsampler_infos;
    std::span<s32> workbuffer;
    std::mutex lock{};
};

}
