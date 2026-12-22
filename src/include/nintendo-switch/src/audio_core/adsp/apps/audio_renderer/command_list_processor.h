

#pragma once

#include <span>

#include "audio_core/common/common.h"
#include "audio_core/host.h"
#include "audio_core/renderer/command/command_list_header.h"
#include "common/common_types.h"

namespace Core::Memory {
class GuestMemoryAccess;
}

namespace Kernel {
class KProcess;
}

namespace AudioCore {
namespace Sink {
class SinkStream;
}

namespace Renderer {
struct CommandListHeader;
}

namespace ADSP::AudioRenderer {

class CommandListProcessor {
public:
    void Initialize(Host& system, Kernel::KProcess& process, CpuAddr buffer, u64 size,
                    Sink::SinkStream* stream);

    void SetProcessTimeMax(u64 time);

    u32 GetRemainingCommandCount() const;

    Sink::SinkStream* GetOutputSinkStream() const;

    u64 Process(u32 session_id);

    Host* system{};
    Core::Memory::GuestMemoryAccess* memory{};
    Sink::SinkStream* stream{};
    Renderer::CommandListHeader* header{};
    u8* commands{};
    u64 commands_buffer_size{};
    u64 max_process_time{};
    u32 command_count{};
    u32 sample_count{};
    u32 target_sample_rate{};
    std::span<s32> mix_buffers{};
    u32 buffer_count{};
    u32 processed_command_count{};
    u64 start_time{};
    u64 current_processing_time{};
    u64 end_time{};
    std::string last_dump{};
};

}
}
