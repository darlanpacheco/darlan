

#include "audio_core/adsp/adsp.h"
#include "audio_core/host.h"

namespace AudioCore::ADSP {

ADSP::ADSP(Host& system, Sink::Sink& sink) {
    audio_renderer.emplace(system, sink);
    opus_decoder.emplace(system);
    opus_decoder->Send(Direction::DSP, OpusDecoder::Message::Start);
    if (opus_decoder->Receive(Direction::Host) != OpusDecoder::Message::StartOK) {
        LOG_ERROR(Service_Audio, "OpusDecoder failed to initialize.");
        return;
    }
}

AudioRenderer::AudioRenderer& ADSP::AudioRenderer() {
    return *audio_renderer;
}

OpusDecoder::OpusDecoder& ADSP::OpusDecoder() {
    return *opus_decoder;
}

}
