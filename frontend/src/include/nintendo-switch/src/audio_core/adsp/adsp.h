

#pragma once

#include <optional>

#include "audio_core/adsp_apps_audio_renderer/audio_renderer.h"
#include "audio_core/adsp_apps_opus/opus_decoder.h"
#include "audio_core/host.h"
#include "common/common_types.h"

namespace AudioCore {
namespace Sink {
class Sink;
}

namespace ADSP {

class ADSP {
public:
    explicit ADSP(Host& system, Sink::Sink& sink);
    ~ADSP() = default;

    AudioRenderer::AudioRenderer& AudioRenderer();
    OpusDecoder::OpusDecoder& OpusDecoder();

private:
    std::optional<AudioRenderer::AudioRenderer> audio_renderer{};
    std::optional<OpusDecoder::OpusDecoder> opus_decoder{};
};

}
}
