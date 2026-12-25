

#pragma once

#include <array>
#include <atomic>
#include <functional>
#include <mutex>
#include <thread>

#include "common/polyfill_thread.h"

#include "audio_core/audio_event.h"

union Result;

namespace AudioCore {

class AudioManager {
    using BufferEventFunc = std::function<void()>;

public:
    explicit AudioManager();

    void Shutdown();

    Result SetOutManager(BufferEventFunc buffer_func);

    Result SetInManager(BufferEventFunc buffer_func);

    void SetEvent(Event::Type type, bool signalled);

private:
    bool needs_update{};
    Event events{};
    std::array<BufferEventFunc, 3> buffer_events{};
    std::mutex lock{};
    std::jthread thread;
};

}
