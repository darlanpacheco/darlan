
#pragma once

#include "audio_core/renderer_performance/performance_entry_addresses.h"
#include "audio_core/renderer_performance/performance_manager.h"
#include "common/common_types.h"

namespace AudioCore::Renderer {
class CommandGenerator;

class EntryAspect {
public:
    EntryAspect(CommandGenerator& command_generator, PerformanceEntryType type, s32 node_id);

    CommandGenerator& command_generator;
    PerformanceEntryAddresses performance_entry_address{};
    bool initialized{};
    s32 node_id;
};

}
