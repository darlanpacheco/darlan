
#pragma once

#include <array>
#include <memory>
#include <span>

#include "common/types.h"

namespace Libraries::AudioOut {

struct PortOut;

class PortBackend {
public:
    virtual ~PortBackend() = default;

    virtual void Output(void* ptr) = 0;

    virtual void SetVolume(const std::array<int, 8>& ch_volumes) = 0;

    virtual u32 GetOutputChannels() const = 0;

    virtual bool SharesMainDevice() const = 0;
};

class AudioOutBackend {
public:
    AudioOutBackend() = default;
    virtual ~AudioOutBackend() = default;

    virtual std::unique_ptr<PortBackend> Open(PortOut& port) = 0;
};

class FrontendAudioOut final : public AudioOutBackend {
public:
    std::unique_ptr<PortBackend> Open(PortOut& port) override;
};

size_t ReadFrontendAudio(s16* out, size_t max_frames);

void PlayFrontendEffect(const s16* pcm, size_t frames, u32 channels, u32 hz, float gain);
bool PlayFrontendEffectWav(std::span<const u8> wav, float gain);
size_t FrontendEffectQueuedFrames();
void ClearFrontendEffects();


}
