

#pragma once

#include <chrono>
#include <memory>
#include <optional>
#include <span>

#include "audio_core/common/common.h"
#include "audio_core/host.h"
#include "audio_core/sink/sink.h"
#include "common/scratch_buffer.h"
#include "audio_core/errors.h"

namespace Core {
namespace Timing {
struct EventType;
}
}

namespace Kernel {
class KProcess;
}

namespace AudioCore {

namespace Sink {
class SinkStream;
struct SinkBuffer;
}

struct AudioBuffer;

class DeviceSession {
public:
    explicit DeviceSession(Host& system);
    ~DeviceSession();

    Result Initialize(std::string_view name, SampleFormat sample_format, u16 channel_count,
                      size_t session_id, Kernel::KProcess* handle, u64 applet_resource_user_id,
                      Sink::StreamType type);

    void Finalize();

    void AppendBuffers(std::span<const AudioBuffer> buffers);

    void ReleaseBuffer(const AudioBuffer& buffer) const;

    bool IsBufferConsumed(const AudioBuffer& buffer) const;

    void Start();

    void Stop();

    void ClearBuffers();

    void SetVolume(f32 volume) const;

    u64 GetPlayedSampleCount() const;

    std::optional<std::chrono::nanoseconds> ThreadFunc();

    void SetRingSize(u32 ring_size);

private:
    Host& system;
    Sink::Sink* sink{};
    Sink::SinkStream* stream{};
    std::string name{};
    Sink::StreamType type{};
    SampleFormat sample_format{SampleFormat::PcmInt16};
    u16 channel_count{};
    size_t session_id{};
    Kernel::KProcess* handle{};
    u64 applet_resource_user_id{};
    std::atomic<u64> played_sample_count{};
    std::shared_ptr<Core::Timing::EventType> thread_event;
    bool initialized{};
    Common::ScratchBuffer<s16> tmp_samples{};
};

}
