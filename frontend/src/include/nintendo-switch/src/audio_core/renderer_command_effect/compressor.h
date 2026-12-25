
#pragma once

#include <array>
#include <string>

#include "audio_core/renderer_command/icommand.h"
#include "audio_core/renderer_effect/compressor.h"
#include "common/common_types.h"

namespace AudioCore::ADSP::AudioRenderer {
class CommandListProcessor;
}

namespace AudioCore::Renderer {

struct CompressorCommand : ICommand {
    void Dump(const AudioRenderer::CommandListProcessor& processor, std::string& string) override;

    void Process(const AudioRenderer::CommandListProcessor& processor) override;

    bool Verify(const AudioRenderer::CommandListProcessor& processor) override;

    std::array<s16, MaxChannels> inputs;
    std::array<s16, MaxChannels> outputs;
    CompressorInfo::ParameterVersion2 parameter;
    CpuAddr state;
    CpuAddr workbuffer;
    bool effect_enabled;
};

}
