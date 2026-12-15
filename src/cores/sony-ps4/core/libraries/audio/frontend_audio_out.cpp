// Audio sink of the core: the ports of the guest write here, the frontend reads the mix with
// ps4_get_audio and plays it.

#include <algorithm>
#include <chrono>
#include <cstring>
#include <memory>
#include <mutex>
#include <span>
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
std::vector<float> g_effects; // system sounds (trophy, notification): stereo 48 kHz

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

void PlayFrontendEffect(const s16* pcm, size_t frames, u32 channels, u32 hz, float gain) {
    if (frames == 0 || channels == 0 || hz == 0) {
        return;
    }
    // linear resample to 48 kHz stereo
    const size_t out_frames = frames * 48000ULL / hz;
    std::vector<float> stereo(out_frames * 2);
    const auto sample = [&](size_t frame, u32 channel) {
        return pcm[frame * channels + std::min(channel, channels - 1)] * INV_S16;
    };
    for (size_t i = 0; i < out_frames; i++) {
        const double position = static_cast<double>(i) * hz / 48000.0;
        const size_t a = std::min(static_cast<size_t>(position), frames - 1);
        const size_t b = std::min(a + 1, frames - 1);
        const float t = static_cast<float>(position - static_cast<double>(a));
        for (u32 c = 0; c < 2; c++) {
            stereo[i * 2 + c] = (sample(a, c) * (1.0f - t) + sample(b, c) * t) * gain;
        }
    }
    std::scoped_lock lock{g_mutex};
    g_effects.insert(g_effects.end(), stereo.begin(), stereo.end());
}

size_t FrontendEffectQueuedFrames() {
    std::scoped_lock lock{g_mutex};
    return g_effects.size() / 2;
}

void ClearFrontendEffects() {
    std::scoped_lock lock{g_mutex};
    g_effects.clear();
}

bool PlayFrontendEffectWav(std::span<const u8> wav, float gain) {
    const auto read16 = [&](size_t at) { return static_cast<u32>(wav[at] | wav[at + 1] << 8); };
    const auto read32 = [&](size_t at) { return read16(at) | read16(at + 2) << 16; };
    if (wav.size() < 12 || std::memcmp(wav.data(), "RIFF", 4) != 0 ||
        std::memcmp(wav.data() + 8, "WAVE", 4) != 0) {
        return false;
    }
    u32 channels = 0;
    u32 hz = 0;
    u32 bits = 0;
    size_t at = 12;
    while (at + 8 <= wav.size()) {
        const u32 size = read32(at + 4);
        if (std::memcmp(wav.data() + at, "fmt ", 4) == 0 && at + 8 + 16 <= wav.size()) {
            channels = read16(at + 10);
            hz = read32(at + 12);
            bits = read16(at + 22);
        } else if (std::memcmp(wav.data() + at, "data", 4) == 0) {
            if (bits != 16 || channels == 0) {
                LOG_ERROR(Lib_AudioOut, "Only 16-bit PCM wave files are played");
                return false;
            }
            const size_t bytes = std::min<size_t>(size, wav.size() - at - 8);
            std::vector<s16> pcm(bytes / 2);
            std::memcpy(pcm.data(), wav.data() + at + 8, pcm.size() * 2);
            PlayFrontendEffect(pcm.data(), pcm.size() / channels, channels, hz, gain);
            return true;
        }
        at += 8 + size + (size & 1);
    }
    return false;
}

size_t ReadFrontendAudio(s16* out, size_t max_frames) {
    std::scoped_lock lock{g_mutex};
    size_t frames = std::min(g_effects.size() / 2, max_frames);
    for (const auto& port : g_ports) {
        frames = std::max(frames, std::min(port->samples.size() / 2, max_frames));
    }
    if (frames == 0) {
        return 0;
    }
    std::vector<float> mix(frames * 2, 0.0f);
    const size_t effect_samples = std::min(g_effects.size(), frames * 2);
    for (size_t i = 0; i < effect_samples; i++) {
        mix[i] += g_effects[i];
    }
    g_effects.erase(g_effects.begin(), g_effects.begin() + effect_samples);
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
