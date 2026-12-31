

#pragma once

#include <array>
#include <atomic>
#include <chrono>
#include <memory>
#include <mutex>
#include <span>
#include <vector>

#include "audio_core/common/common.h"
#include "audio_core/host.h"
#include "common/bounded_threadsafe_queue.h"
#include "common/common_types.h"
#include "common/polyfill_thread.h"
#include "common/ring_buffer.h"
#include "common/thread.h"

namespace AudioCore::Sink {

enum class StreamType {
    Render,
    Out,
    In,
};

struct SinkBuffer {
    u64 frames;
    u64 frames_played;
    u64 tag;
    bool consumed;
};

class SinkStream {
public:
    explicit SinkStream(Host& system_, StreamType type_) : system{system_}, type{type_} {}
    virtual ~SinkStream() {}

    virtual void Finalize() {}

    virtual void Start(bool resume = false) {}

    virtual void Stop() {}

    bool IsPaused() const {
        return paused;
    }

    u32 GetSystemChannels() const {
        return system_channels;
    }

    void SetSystemChannels(u32 channels) {
        system_channels = channels;
    }

    u32 GetDeviceChannels() const {
        return device_channels;
    }

    f32 GetSystemVolume() const {
        return system_volume;
    }

    f32 GetDeviceVolume() const {
        return device_volume;
    }

    void SetSystemVolume(f32 volume_) {
        system_volume = volume_;
    }

    void SetDeviceVolume(f32 volume_) {
        device_volume = volume_;
    }

    u32 GetQueueSize() const {
        return queued_buffers.load();
    }

    void SetRingSize(u32 ring_size) {
        max_queue_size = ring_size;
    }

    virtual void AppendBuffer(SinkBuffer& buffer, std::span<s16> samples);

    virtual std::vector<s16> ReleaseBuffer(u64 num_samples);

    void ClearQueue();

    void ProcessAudioIn(std::span<const s16> input_buffer, std::size_t num_frames);

    void ProcessAudioOutAndRender(std::span<s16> output_buffer, std::size_t num_frames);

    u64 GetExpectedPlayedSampleCount();

    void WaitFreeSpace(std::stop_token stop_token);

protected:
    void SignalPause();

protected:
    Host& system;
    StreamType type;
    u32 system_channels{2};
    u32 device_channels{2};
    std::atomic<bool> paused{true};
    std::string name{};

private:
    Common::RingBuffer<s16, 0x10000> samples_buffer;
    Common::SPSCQueue<SinkBuffer, 0x10000> queue;
    SinkBuffer playing_buffer{};
    std::array<s16, MaxChannels> last_frame{};
    std::atomic<u32> queued_buffers{};
    u32 max_queue_size{};
    std::mutex sample_count_lock;
    u64 min_played_sample_count{};
    u64 max_played_sample_count{};
    std::chrono::nanoseconds last_sample_count_update_time{};
    f32 system_volume{1.0f};
    f32 device_volume{1.0f};
    std::condition_variable_any release_cv;
    std::mutex release_mutex;
};

using SinkStreamPtr = std::unique_ptr<SinkStream>;

}
