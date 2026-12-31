

#pragma once

#include <memory>

#include "common/common_types.h"
#include "video_core/engines/fermi_2d.h"
#include "video_core/engines/kepler_memory.h"
#include "video_core/engines/kepler_compute.h"
#include "video_core/engines/maxwell_3d.h"
#include "video_core/engines/maxwell_dma.h"
#include "video_core/engines/nv01_timer.h"
#include "video_core/dma_pusher.h"
#include "video_core/host.h"

namespace VideoCore {
class RasterizerInterface;
}

namespace Tegra {

class GPU;
class MemoryManager;

namespace Control {

struct ChannelState {
    explicit ChannelState(s32 bind_id);

    void Init(VideoCore::Host& system, u64 program_id);

    void BindRasterizer(VideoCore::RasterizerInterface* rasterizer);

    struct Payload {
        explicit Payload(VideoCore::Host& system, MemoryManager& memory_manager, ChannelState& channel_state);

        Engines::Maxwell3D maxwell_3d;
        Engines::Fermi2D fermi_2d;
        Engines::KeplerCompute kepler_compute;
        Engines::MaxwellDMA maxwell_dma;
        Engines::KeplerMemory kepler_memory;
        Engines::Nv01Timer nv01_timer;
        DmaPusher dma_pusher;
    };
    std::optional<Payload> payload;
    MemoryManager* memory_manager = nullptr;

    s32 bind_id = -1;
    u64 program_id = 0;
    bool initialized = false;
};

}

}
