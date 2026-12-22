

#pragma once

#include <array>
#include <memory>
#include <mutex>

#include "audio_core/host.h"
#include "common/polyfill_thread.h"

#include "audio_core/common/common.h"
#include "audio_core/renderer/system_manager.h"
#include "audio_core/errors.h"

namespace AudioCore {
struct AudioRendererParameterInternal;

namespace Renderer {
class Manager {
public:
    explicit Manager(Host& system);
    ~Manager();

    void Stop();

    SystemManager& GetSystemManager();

    Result GetWorkBufferSize(const AudioRendererParameterInternal& params, u64& out_count) const;

    s32 GetSessionId();

    u32 GetSessionCount() const;

    bool AddSystem(System& system);

    bool RemoveSystem(System& system);

    void ReleaseSessionId(s32 session_id);

private:
    Host& system;
    std::array<s32, MaxRendererSessions> session_ids{};
    u32 session_count{};
    mutable std::mutex session_lock{};
    std::unique_ptr<SystemManager> system_manager{};
};

}
}
