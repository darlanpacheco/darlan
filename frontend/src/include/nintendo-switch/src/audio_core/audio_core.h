

#pragma once

#include <memory>

#include "audio_core/adsp/adsp.h"
#include "audio_core/audio_manager.h"
#include "audio_core/host.h"
#include "audio_core/sink/sink.h"

namespace AudioCore {

class AudioCore {
public:
    explicit AudioCore(Host& system);
    ~AudioCore();

    void Shutdown();

    AudioManager& GetAudioManager();

    Sink::Sink& GetOutputSink();

    Sink::Sink& GetInputSink();

    ADSP::ADSP& ADSP();

private:
    void CreateSinks();

    std::optional<AudioManager> audio_manager;
    std::unique_ptr<Sink::Sink> output_sink;
    std::unique_ptr<Sink::Sink> input_sink;
    std::optional<ADSP::ADSP> adsp;
};

}
