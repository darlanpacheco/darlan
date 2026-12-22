

#pragma once

#include <array>
#include <mutex>

#include "audio_core/host.h"
#include "audio_core/renderer/audio_device.h"

namespace AudioCore::AudioOut {
class Out;

constexpr size_t MaxOutSessions = 12;
class Manager {
public:
    explicit Manager(Host& system);

    Result AcquireSessionId(size_t& session_id);

    void ReleaseSessionId(size_t session_id);

    Result LinkToManager();

    void Start();

    void BufferReleaseAndRegister();

    u32 GetAudioOutDeviceNames(std::vector<Renderer::AudioDevice::AudioDeviceName>& names) const;

    Host& system;
    std::array<size_t, MaxOutSessions> session_ids{};
    std::array<size_t, MaxOutSessions> applet_resource_user_ids{};
    std::array<std::shared_ptr<Out>, MaxOutSessions> sessions{};
    size_t num_free_sessions{};
    size_t next_session_id{};
    size_t free_session_id{};
    bool linked_to_manager{};
    bool sessions_started{};
    std::recursive_mutex mutex{};
};

}
