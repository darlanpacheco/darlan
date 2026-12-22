
#pragma once

#include "audio_core/renderer/performance/performance_entry_addresses.h"
#include "audio_core/renderer/performance/performance_manager.h"
#include "common/common_types.h"

namespace AudioCore::Renderer {
class CommandGenerator;

class DetailAspect {
public:
    DetailAspect(CommandGenerator& command_generator, PerformanceEntryType entry_type, s32 node_id,
                 PerformanceDetailType detail_type);

    CommandGenerator& command_generator;
    PerformanceEntryAddresses performance_entry_address{};
    bool initialized{};
    s32 node_id;
};

}
