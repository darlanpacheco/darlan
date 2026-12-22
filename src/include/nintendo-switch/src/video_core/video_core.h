

#pragma once
#include "video_core/host.h"

#include <memory>
#include <optional>

namespace Core::Frontend {
class EmuWindow;
}

namespace Tegra {
class GPU;
}

namespace VideoCore {

class RendererBase;
void CreateGPU(std::optional<Tegra::GPU>& gpu, Core::Frontend::EmuWindow& emu_window, VideoCore::Host& system);

}
