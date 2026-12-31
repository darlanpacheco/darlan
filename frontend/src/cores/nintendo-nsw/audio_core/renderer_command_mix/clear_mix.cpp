

#include <string>

#include "audio_core/adsp_apps_audio_renderer/command_list_processor.h"
#include "audio_core/renderer_command_mix/clear_mix.h"

namespace AudioCore::Renderer {

void ClearMixBufferCommand::Dump(
    [[maybe_unused]] const AudioRenderer::CommandListProcessor& processor, std::string& string) {
    string += std::format("ClearMixBufferCommand\n");
}

void ClearMixBufferCommand::Process(const AudioRenderer::CommandListProcessor& processor) {
    memset(processor.mix_buffers.data(), 0, processor.mix_buffers.size_bytes());
}

bool ClearMixBufferCommand::Verify(const AudioRenderer::CommandListProcessor& processor) {
    return true;
}

}
