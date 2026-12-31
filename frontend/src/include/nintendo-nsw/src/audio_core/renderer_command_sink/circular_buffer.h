
#pragma once

#include <string>

#include "audio_core/renderer_command/icommand.h"
#include "common/common_types.h"

namespace AudioCore::ADSP::AudioRenderer {
class CommandListProcessor;
}

namespace AudioCore::Renderer {

struct CircularBufferSinkCommand : ICommand {
    void Dump(const AudioRenderer::CommandListProcessor& processor, std::string& string) override;

    void Process(const AudioRenderer::CommandListProcessor& processor) override;

    bool Verify(const AudioRenderer::CommandListProcessor& processor) override;

    u32 input_count;
    std::array<s16, MaxChannels> inputs;
    CpuAddr address;
    u32 size;
    u32 pos;
};

}
