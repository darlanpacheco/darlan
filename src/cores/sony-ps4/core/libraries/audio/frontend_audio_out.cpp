// Audio sink of the core: the ports of the guest write here, the frontend reads the mix with
// ps4_get_audio and plays it.

#include <algorithm>
#include <chrono>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include "common/logging/log.h"
#include "core/libraries/audio/audioout.h"
#include "core/libraries/audio/audioout_backend.h"

namespace Libraries::AudioOut {

namespace {

constexpr float INV_S16 = 1.0f / 32768.0f;
constexpr float DOWNMIX_CENTER = 0.7071f;
constexpr float DOWNMIX_SURROUND = 0.7071f;
constexpr size_t MAX_QUEUED_FRAMES = 4800; // 100 ms; older audio is dropped

struct PortQueue {
    std::vector<float> samples; // stereo interleaved
    float gain{1.0f};
};

std::mutex g_mutex;
std::vector<std::shared_ptr<PortQueue>> g_ports;

class FrontendPortBackend final : public PortBackend {
public:
    explicit FrontendPortBackend(const PortOut& port)
        : buffer_frames(port.buffer_frames), sample_rate(port.sample_rate),
          num_channels(port.format_info.num_channels), is_float(port.format_info.is_float),
          queue(std::make_shared<PortQueue>()),
          main_output(port.type != OrbisAudioOutPort::PadSpk) {
        period = std::chrono::microseconds((1000000ULL * buffer_frames + sample_rate / 2) /
                                           sample_rate);
        if (main_output) {
            std::scoped_lock lock{g_mutex};
            g_ports.push_back(queue);
        }
    }

    ~FrontendPortBackend() override {
        std::scoped_lock lock{g_mutex};
        std::erase(g_ports, queue);
    }

    void Output(void* ptr) override {
        if (ptr == nullptr) {
            return;
        }
        if (main_output) {
            std::vector<float> stereo(buffer_frames * 2);
            Mix(ptr, stereo.data());
            std::scoped_lock lock{g_mutex};
            auto& samples = queue->samples;
            samples.insert(samples.end(), stereo.begin(), stereo.end());
            if (samples.size() > MAX_QUEUED_FRAMES * 2) {
                samples.erase(samples.begin(), samples.end() - MAX_QUEUED_FRAMES * 2);
            }
        }
        Wait();
    }

    void SetVolume(const std::array<int, 8>& ch_volumes) override {
        int maximum = 0;
        for (u32 i = 0; i < std::min(num_channels, 8u); i++) {
            maximum = std::max(maximum, ch_volumes[i]);
        }
        std::scoped_lock lock{g_mutex};
        queue->gain = static_cast<float>(maximum) * INV_S16;
    }

    u32 GetOutputChannels() const override {
        return 2;
    }

    bool SharesMainDevice() const override {
        return false;
    }

private:
    float Sample(const void* src, size_t index) const {
        return is_float ? static_cast<const float*>(src)[index]
                        : static_cast<const s16*>(src)[index] * INV_S16;
    }

    void Mix(const void* src, float* dst) const {
        for (u32 i = 0; i < buffer_frames; i++) {
            float left;
            float right;
            if (num_channels == 1) {
                left = right = Sample(src, i);
            } else if (num_channels == 2) {
                left = Sample(src, i * 2);
                right = Sample(src, i * 2 + 1);
            } else {
                // 7.1 to stereo as the PS4 does it: FL FR FC LF SL SR BL BR
                const size_t o = static_cast<size_t>(i) * 8;
                const float center = DOWNMIX_CENTER * Sample(src, o + 2);
                left = Sample(src, o) + center +
                       DOWNMIX_SURROUND * (Sample(src, o + 4) + Sample(src, o + 6));
                right = Sample(src, o + 1) + center +
                        DOWNMIX_SURROUND * (Sample(src, o + 5) + Sample(src, o + 7));
            }
            dst[i * 2] = left;
            dst[i * 2 + 1] = right;
        }
    }

    // The guest expects Output to take as long as the buffer plays
    void Wait() {
        const auto now = std::chrono::steady_clock::now();
        if (next == std::chrono::steady_clock::time_point{} || now - next > period * 4) {
            next = now;
        }
        next += period;
        if (next > now) {
            std::this_thread::sleep_until(next);
        }
    }

    const u32 buffer_frames;
    const u32 sample_rate;
    const u32 num_channels;
    const bool is_float;
    std::shared_ptr<PortQueue> queue;
    const bool main_output;
    std::chrono::microseconds period{};
    std::chrono::steady_clock::time_point next{};
};

} // namespace

std::unique_ptr<PortBackend> FrontendAudioOut::Open(PortOut& port) {
    return std::make_unique<FrontendPortBackend>(port);
}

size_t ReadFrontendAudio(s16* out, size_t max_frames) {
    std::scoped_lock lock{g_mutex};
    size_t frames = 0;
    for (const auto& port : g_ports) {
        frames = std::max(frames, std::min(port->samples.size() / 2, max_frames));
    }
    if (frames == 0) {
        return 0;
    }
    std::vector<float> mix(frames * 2, 0.0f);
    for (const auto& port : g_ports) {
        const size_t available = std::min(port->samples.size(), frames * 2);
        for (size_t i = 0; i < available; i++) {
            mix[i] += port->samples[i] * port->gain;
        }
        port->samples.erase(port->samples.begin(), port->samples.begin() + available);
    }
    for (size_t i = 0; i < frames * 2; i++) {
        out[i] = static_cast<s16>(std::clamp(mix[i], -1.0f, 1.0f) * 32767.0f);
    }
    return frames;
}

} // namespace Libraries::AudioOut
