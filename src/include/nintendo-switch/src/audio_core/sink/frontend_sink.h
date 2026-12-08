#pragma once

#include <algorithm>
#include <memory>
#include <mutex>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#include "audio_core/host.h"
#include "audio_core/sink/sink.h"
#include "audio_core/sink/sink_stream.h"

namespace AudioCore::Sink {

class FrontendSinkStream;

inline std::mutex frontend_streams_mutex;
inline std::vector<FrontendSinkStream*> frontend_streams;

class FrontendSinkStream final : public SinkStream {
public:
    FrontendSinkStream(u32 system_channels_, StreamType type_, Host& system_)
        : SinkStream{system_, type_} {
        system_channels = system_channels_;
        device_channels = 2;
        std::scoped_lock lock{frontend_streams_mutex};
        frontend_streams.push_back(this);
    }

    ~FrontendSinkStream() override {
        std::scoped_lock lock{frontend_streams_mutex};
        std::erase(frontend_streams, this);
    }

    void Start(bool) override {
        paused = false;
    }

    void Stop() override {
        if (paused) {
            return;
        }
        SignalPause();
    }

    void Pull(std::span<s16> output, std::size_t frames) {
        ProcessAudioOutAndRender(output, frames);
    }

    bool Playing() const {
        return !paused && type != StreamType::In;
    }
};

inline void FrontendSinkPull(s16* output, std::size_t frames) {
    std::fill(output, output + frames * 2, s16{0});
    std::vector<s16> mix(frames * 2);
    std::scoped_lock lock{frontend_streams_mutex};
    for (FrontendSinkStream* stream : frontend_streams) {
        if (!stream->Playing()) {
            continue;
        }
        stream->Pull(std::span<s16>{mix.data(), mix.size()}, frames);
        for (std::size_t i = 0; i < frames * 2; i++) {
            const int sum = static_cast<int>(output[i]) + static_cast<int>(mix[i]);
            output[i] = static_cast<s16>(std::clamp(sum, -32768, 32767));
        }
    }
}

class FrontendSink final : public Sink {
public:
    explicit FrontendSink(std::string_view) {
        device_channels = 2;
    }
    ~FrontendSink() override = default;

    SinkStream* AcquireSinkStream(Host& system, u32 system_channels, const std::string&,
                                  StreamType type) override {
        SinkStreamPtr& stream =
            streams.emplace_back(std::make_unique<FrontendSinkStream>(system_channels, type, system));
        stream->SetDeviceVolume(device_volume);
        return stream.get();
    }

    void CloseStream(SinkStream* stream) override {
        std::erase_if(streams, [stream](const SinkStreamPtr& item) { return item.get() == stream; });
    }

    void CloseStreams() override {
        streams.clear();
    }

    f32 GetDeviceVolume() const override {
        return device_volume;
    }

    void SetDeviceVolume(f32 volume) override {
        device_volume = volume;
        for (auto& stream : streams) {
            stream->SetDeviceVolume(volume);
        }
    }

    void SetSystemVolume(f32 volume) override {
        for (auto& stream : streams) {
            stream->SetSystemVolume(volume);
        }
    }

private:
    std::vector<SinkStreamPtr> streams;
};

} // namespace AudioCore::Sink
