

#pragma once

#include <mutex>

#include "audio_core/host.h"
#include "audio_core/in/audio_in_system.h"

namespace Kernel {
class KEvent;
class KReadableEvent;
}

namespace AudioCore::AudioIn {
class Manager;

class In {
public:
    explicit In(Host& system, Manager& manager, Kernel::KEvent* event, size_t session_id);

    void Free();

    System& GetSystem();

    AudioIn::State GetState();

    Result StartSystem();

    void StartSession();

    Result StopSystem();

    Result AppendBuffer(const AudioInBuffer& buffer, u64 tag);

    void ReleaseAndRegisterBuffers();

    bool FlushAudioInBuffers();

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
