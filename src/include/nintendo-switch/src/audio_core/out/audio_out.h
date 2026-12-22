

#pragma once

#include <mutex>

#include "audio_core/host.h"
#include "audio_core/out/audio_out_system.h"

namespace Kernel {
class KEvent;
class KReadableEvent;
}

namespace AudioCore::AudioOut {
class Manager;

class Out {
public:
    explicit Out(Host& system, Manager& manager, Kernel::KEvent* event, size_t session_id);

    void Free();

    System& GetSystem();

    AudioOut::State GetState();

    Result StartSystem();

    void StartSession();

    Result StopSystem();

    Result AppendBuffer(const AudioOutBuffer& buffer, u64 tag);

    void ReleaseAndRegisterBuffers();

    bool FlushAudioOutBuffers();

    u32 GetReleasedBuffers(std::span<u64> tags);

    Kernel::KEvent& GetBufferEvent();

    f32 GetVolume() const;

    void SetVolume(f32 volume);

    bool ContainsAudioBuffer(u64 tag) const;

    u32 GetBufferCount() const;

    u64 GetPlayedSampleCount() const;

private:
    Manager& manager;
    std::recursive_mutex& parent_mutex;
    Kernel::KEvent* event;
    System system;
};

}
