
#pragma once

#include <array>
#include <memory>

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

u32 PullFrontendAudio(s16* out, u32 frames);

class FrontendStream {
public:
    FrontendStream(u32 channels, u32 sample_rate);
    ~FrontendStream();
    void Pause(bool paused);
    void Clear();
    void SetGain(float gain);
    int Queued();
    void Put(const void* data, int bytes);
    void Flush() {}

    struct Impl;

private:
    std::unique_ptr<Impl> impl;
};

}
