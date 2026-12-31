
#pragma once

#include <string>

#include "audio_core/renderer_command/icommand.h"
#include "audio_core/renderer_performance/performance_entry_addresses.h"
#include "audio_core/renderer_performance/performance_manager.h"
#include "common/common_types.h"

namespace AudioCore::ADSP::AudioRenderer {
class CommandListProcessor;
}

namespace AudioCore::Renderer {

struct PerformanceCommand : ICommand {
    void Dump(const AudioRenderer::CommandListProcessor& processor, std::string& string) override;

    void Process(const AudioRenderer::CommandListProcessor& processor) override;

    bool Verify(const AudioRenderer::CommandListProcessor& processor) override;

    PerformanceState state;
    PerformanceEntryAddresses entry_address;
};

}
