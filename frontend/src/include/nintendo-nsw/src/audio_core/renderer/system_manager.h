

#pragma once

#include <list>
#include <memory>
#include <mutex>
#include <optional>
#include <thread>

#include "audio_core/host.h"
#include "audio_core/renderer/system.h"

namespace Core {
namespace Timing {
struct EventType;
}
}

namespace AudioCore::ADSP {
class ADSP;
namespace AudioRenderer {
class AudioRenderer;
}
}

namespace AudioCore::Renderer {

class SystemManager {
public:
    explicit SystemManager(Host& core);
    ~SystemManager();

    void InitializeUnsafe();

    void Stop();

    bool Add(System& system);

    bool Remove(System& system);

private:
    Host& core;
    std::list<System*> systems{};
    std::jthread thread;
    std::mutex mutex1{};
    std::mutex mutex2{};
    std::atomic<bool> active{};
    ::AudioCore::ADSP::AudioRenderer::AudioRenderer& audio_renderer;
};

}
