#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include "common/logging/log.h"
#include "core/libraries/audio/audioout.h"
#include "core/libraries/audio/audioout_backend.h"
#include "core/libraries/kernel/time.h"

#if defined(__x86_64__) || defined(_M_X64)
#include <immintrin.h>
#define HAS_SSE2
#endif

namespace Libraries::AudioOut {

constexpr float VOLUME_0DB = 32768.0f;
constexpr float INV_VOLUME_0DB = 1.0f / VOLUME_0DB;
constexpr u64 MIN_SLEEP_THRESHOLD_US = 10;
constexpr u64 TIMING_RESYNC_THRESHOLD_US = 100000;
constexpr size_t RING_FRAMES = 48000;

enum ChannelPos : u8 {
    FL = 0,
    FR = 1,
    FC = 2,
    LF = 3,
    SL = 4,
    SR = 5,
    BL = 6,
    BR = 7,
    STD_SL = 6,
    STD_SR = 7,
    STD_BL = 4,
    STD_BR = 5
};

namespace {

struct PortRing {
    std::mutex mutex;
    std::vector<s16> data = std::vector<s16>(RING_FRAMES * 2);
    size_t head{0};
    size_t count{0};

    void Push(const s16* samples, size_t frames) {
        std::scoped_lock lock{mutex};
        for (size_t i = 0; i < frames; i++) {
            if (count == RING_FRAMES) {
                head = (head + 1) % RING_FRAMES;
                count--;
            }
            const size_t at = (head + count) % RING_FRAMES;
            data[at * 2] = samples[i * 2];
            data[at * 2 + 1] = samples[i * 2 + 1];
            count++;
        }
    }

    void Mix(std::vector<s32>& mix, size_t frames) {
        std::scoped_lock lock{mutex};
        const size_t take = std::min(frames, count);
        for (size_t i = 0; i < take; i++) {
            const size_t at = (head + i) % RING_FRAMES;
            mix[i * 2] += data[at * 2];
            mix[i * 2 + 1] += data[at * 2 + 1];
        }
        head = (head + take) % RING_FRAMES;
        count -= take;
    }
};

std::mutex ports_mutex;
std::vector<PortRing*> ports;

}

struct FrontendStream::Impl {
    std::mutex mutex;
    std::vector<s16> queue;
    size_t read{0};
    u32 channels;
    u32 sample_rate;
    float gain{1.0f};
    bool paused{false};
    double position{0.0};
};

namespace {
std::vector<FrontendStream::Impl*> streams;
}

FrontendStream::FrontendStream(u32 channels, u32 sample_rate) : impl{std::make_unique<Impl>()} {
    impl->channels = std::max(channels, 1u);
    impl->sample_rate = std::max(sample_rate, 1u);
    std::scoped_lock lock{ports_mutex};
    streams.push_back(impl.get());
}

FrontendStream::~FrontendStream() {
    std::scoped_lock lock{ports_mutex};
    std::erase(streams, impl.get());
}

void FrontendStream::Pause(bool paused) {
    std::scoped_lock lock{impl->mutex};
    impl->paused = paused;
}

void FrontendStream::Clear() {
    std::scoped_lock lock{impl->mutex};
    impl->queue.clear();
    impl->read = 0;
    impl->position = 0.0;
}

void FrontendStream::SetGain(float gain) {
    std::scoped_lock lock{impl->mutex};
    impl->gain = gain;
}

int FrontendStream::Queued() {
    std::scoped_lock lock{impl->mutex};
    return static_cast<int>((impl->queue.size() - impl->read) * sizeof(s16));
}

void FrontendStream::Put(const void* data, int bytes) {
    std::scoped_lock lock{impl->mutex};
    if (impl->read > 0 && impl->read == impl->queue.size()) {
        impl->queue.clear();
        impl->read = 0;
    }
    const s16* samples = static_cast<const s16*>(data);
    impl->queue.insert(impl->queue.end(), samples, samples + bytes / sizeof(s16));
}

static void MixStream(FrontendStream::Impl& stream, std::vector<s32>& mix, size_t frames) {
    std::scoped_lock lock{stream.mutex};
    if (stream.paused) {
        return;
    }
    const double step = static_cast<double>(stream.sample_rate) / 48000.0;
    const size_t available = (stream.queue.size() - stream.read) / stream.channels;
    for (size_t i = 0; i < frames; i++) {
        const size_t frame = static_cast<size_t>(stream.position);
        if (frame >= available) {
            break;
        }
        const s16* at = &stream.queue[stream.read + frame * stream.channels];
        const s32 left = static_cast<s32>(at[0] * stream.gain);
        const s32 right = static_cast<s32>(at[stream.channels > 1 ? 1 : 0] * stream.gain);
        mix[i * 2] += left;
        mix[i * 2 + 1] += right;
        stream.position += step;
    }
    const size_t consumed = std::min(static_cast<size_t>(stream.position), available);
    stream.read += consumed * stream.channels;
    stream.position -= static_cast<double>(consumed);
    if (stream.read == stream.queue.size()) {
        stream.queue.clear();
        stream.read = 0;
    }
}

u32 PullFrontendAudio(s16* out, u32 frames) {
    std::vector<s32> mix(static_cast<size_t>(frames) * 2, 0);
    {
        std::scoped_lock lock{ports_mutex};
        for (PortRing* ring : ports) {
            ring->Mix(mix, frames);
        }
        for (FrontendStream::Impl* stream : streams) {
            MixStream(*stream, mix, frames);
        }
    }
    for (size_t i = 0; i < mix.size(); i++) {
        out[i] = static_cast<s16>(std::clamp(mix[i], -32768, 32767));
    }
    return frames;
}

class FrontendPortBackend : public PortBackend {
public:
    explicit FrontendPortBackend(const PortOut& port)
        : buffer_frames(port.buffer_frames), sample_rate(port.sample_rate),
          num_channels(port.format_info.num_channels), is_float(port.format_info.is_float),
          is_std(port.format_info.is_std) {
        period_us = (1000000ULL * buffer_frames + sample_rate / 2) / sample_rate;
        ps4_downmix = num_channels >= 6;
        mixed_channels = ps4_downmix ? 2 : num_channels;
        internal.resize(static_cast<size_t>(buffer_frames) * std::max(mixed_channels, 8u));
        stereo.resize(static_cast<size_t>(buffer_frames) * 2);
        if (!SelectConverter()) {
            LOG_ERROR(Lib_AudioOut, "Unsupported audio format");
        }
        std::scoped_lock lock{ports_mutex};
        ports.push_back(&ring);
    }

    ~FrontendPortBackend() override {
        std::scoped_lock lock{ports_mutex};
        std::erase(ports, &ring);
    }

    void Output(void* ptr) override {
        if (ptr == nullptr || !convert) [[unlikely]] {
            return;
        }

        const u64 current_time = Core::GetGuestProcessTime();
        convert(ptr, internal.data(), buffer_frames, nullptr);
        HandleTiming(current_time);

        const float gain = game_gain.load(std::memory_order_acquire);
        for (u32 i = 0; i < buffer_frames; i++) {
            float left;
            float right;
            if (mixed_channels == 1) {
                left = right = internal[i];
            } else {
                left = internal[i * 2];
                right = internal[i * 2 + 1];
            }
            stereo[i * 2] = static_cast<s16>(std::clamp(left * gain * 32767.0f, -32768.0f, 32767.0f));
            stereo[i * 2 + 1] =
                static_cast<s16>(std::clamp(right * gain * 32767.0f, -32768.0f, 32767.0f));
        }
        ring.Push(stereo.data(), buffer_frames);
    }

    void SetVolume(const std::array<int, 8>& ch_volumes) override {
        float max_channel_gain = 0.0f;
        const u32 channels_to_check = std::min(num_channels, 8u);
        for (u32 i = 0; i < channels_to_check; i++) {
            max_channel_gain =
                std::max(max_channel_gain, static_cast<float>(ch_volumes[i]) * INV_VOLUME_0DB);
        }
        game_gain.store(max_channel_gain, std::memory_order_release);
    }

    u32 GetOutputChannels() const override {
        return 0;
    }

    bool SharesMainDevice() const override {
        return false;
    }

private:
    void HandleTiming(u64 current_time) {
        if (next_output_time == 0) [[unlikely]] {
            next_output_time = current_time + period_us;
            return;
        }

        const s64 time_diff = static_cast<s64>(current_time - next_output_time);

        if (time_diff > static_cast<s64>(TIMING_RESYNC_THRESHOLD_US)) [[unlikely]] {
            next_output_time = current_time + period_us;
        } else if (time_diff < 0) {
            const u64 time_to_wait = static_cast<u64>(-time_diff);
            next_output_time += period_us;

            if (time_to_wait > MIN_SLEEP_THRESHOLD_US) {
                std::this_thread::sleep_for(
                    std::chrono::microseconds(time_to_wait - MIN_SLEEP_THRESHOLD_US));
            }
        } else {
            next_output_time += period_us;
        }
    }

    static constexpr float DOWNMIX_FRONT = 1.0f;
    static constexpr float DOWNMIX_CENTER = 0.7071f;
    static constexpr float DOWNMIX_SURROUND = 0.7071f;

    static void DownmixS16_8CHToStereoPS4(const void* src, void* dst, u32 frames, const float*) {
        constexpr float INV = 1.0f / 32768.0f;
        const s16* s = static_cast<const s16*>(src);
        float* d = static_cast<float*>(dst);
        for (u32 i = 0; i < frames; i++) {
            const u32 o = i << 3;
            const float center = DOWNMIX_CENTER * s[o + FC];
            d[i * 2 + 0] =
                (DOWNMIX_FRONT * s[o + FL] + center + DOWNMIX_SURROUND * (s[o + 4] + s[o + 6])) *
                INV;
            d[i * 2 + 1] =
                (DOWNMIX_FRONT * s[o + FR] + center + DOWNMIX_SURROUND * (s[o + 5] + s[o + 7])) *
                INV;
        }
    }
    static void DownmixF32_8CHToStereoPS4(const void* src, void* dst, u32 frames, const float*) {
        const float* s = static_cast<const float*>(src);
        float* d = static_cast<float*>(dst);
        for (u32 i = 0; i < frames; i++) {
            const u32 o = i << 3;
            const float center = DOWNMIX_CENTER * s[o + FC];
            d[i * 2 + 0] =
                DOWNMIX_FRONT * s[o + FL] + center + DOWNMIX_SURROUND * (s[o + 4] + s[o + 6]);
            d[i * 2 + 1] =
                DOWNMIX_FRONT * s[o + FR] + center + DOWNMIX_SURROUND * (s[o + 5] + s[o + 7]);
        }
    }

    static void DownmixS16_8CHTo51PS4(const void* src, void* dst, u32 frames, const float*) {
        constexpr float INV = 1.0f / 32768.0f;
        const s16* s = static_cast<const s16*>(src);
        float* d = static_cast<float*>(dst);
        for (u32 i = 0; i < frames; i++) {
            const u32 o = i << 3;
            const u32 p = i * 6;
            d[p + FL] = s[o + FL] * INV;
            d[p + FR] = s[o + FR] * INV;
            d[p + FC] = s[o + FC] * INV;
            d[p + LF] = s[o + LF] * INV;
            d[p + 4] = (static_cast<float>(s[o + 4]) + s[o + 6]) * INV;
            d[p + 5] = (static_cast<float>(s[o + 5]) + s[o + 7]) * INV;
        }
    }
    static void DownmixF32_8CHTo51PS4(const void* src, void* dst, u32 frames, const float*) {
        const float* s = static_cast<const float*>(src);
        float* d = static_cast<float*>(dst);
        for (u32 i = 0; i < frames; i++) {
            const u32 o = i << 3;
            const u32 p = i * 6;
            d[p + FL] = s[o + FL];
            d[p + FR] = s[o + FR];
            d[p + FC] = s[o + FC];
            d[p + LF] = s[o + LF];
            d[p + 4] = s[o + 4] + s[o + 6];
            d[p + 5] = s[o + 5] + s[o + 7];
        }
    }

    bool SelectConverter() {
        if (ps4_downmix) {
            convert = is_float ? &DownmixF32_8CHToStereoPS4 : &DownmixS16_8CHToStereoPS4;
            return true;
        }

        if (is_float) {
            switch (num_channels) {
            case 1:
                convert = &ConvertF32Mono;
                break;
            case 2:
                convert = &ConvertF32Stereo;
                break;
            case 8:
                convert = is_std ? &ConvertF32Std8CH : &ConvertF32_8CH;
                break;
            default:
                LOG_ERROR(Lib_AudioOut, "Unsupported float channel count: {}", num_channels);
                return false;
            }
        } else {
            switch (num_channels) {
            case 1:
                convert = &ConvertS16Mono;
                break;
            case 2:
#if defined(HAS_SSE2)
                convert = &ConvertS16StereoSIMD;
#else
                convert = &ConvertS16Stereo;
#endif
                break;
            case 8:
#if defined(HAS_SSE2)
                convert = &ConvertS16_8CH_SIMD;
#else
                convert = &ConvertS16_8CH;
#endif
                break;
            default:
                LOG_ERROR(Lib_AudioOut, "Unsupported S16 channel count: {}", num_channels);
                return false;
            }
        }

        return true;
    }

    using ConverterFunc = void (*)(const void* src, void* dst, u32 frames, const float* volumes);

    static void ConvertS16Mono(const void* src, void* dst, u32 frames, const float*) {
        const s16* s = static_cast<const s16*>(src);
        float* d = static_cast<float*>(dst);

        for (u32 i = 0; i < frames; i++) {
            d[i] = s[i] * INV_VOLUME_0DB;
        }
    }

    static void ConvertS16Stereo(const void* src, void* dst, u32 frames, const float*) {
        const s16* s = static_cast<const s16*>(src);
        float* d = static_cast<float*>(dst);

        const u32 num_samples = frames << 1;
        for (u32 i = 0; i < num_samples; i++) {
            d[i] = s[i] * INV_VOLUME_0DB;
        }
    }

#ifdef HAS_SSE2
    static void ConvertS16StereoSIMD(const void* src, void* dst, u32 frames, const float*) {
        const s16* s = static_cast<const s16*>(src);
        float* d = static_cast<float*>(dst);

        const __m128 scale = _mm_set1_ps(INV_VOLUME_0DB);
        const u32 num_samples = frames << 1;
        u32 i = 0;

        for (; i + 8 <= num_samples; i += 8) {
            __m128i s16_vals = _mm_loadu_si128(reinterpret_cast<const __m128i*>(&s[i]));

            __m128i s32_lo = _mm_cvtepi16_epi32(s16_vals);
            __m128i s32_hi = _mm_cvtepi16_epi32(_mm_srli_si128(s16_vals, 8));

            __m128 f_lo = _mm_mul_ps(_mm_cvtepi32_ps(s32_lo), scale);
            __m128 f_hi = _mm_mul_ps(_mm_cvtepi32_ps(s32_hi), scale);

            _mm_storeu_ps(&d[i], f_lo);
            _mm_storeu_ps(&d[i + 4], f_hi);
        }

        for (; i < num_samples; i++) {
            d[i] = s[i] * INV_VOLUME_0DB;
        }
    }
#endif

    static void ConvertS16_8CH(const void* src, void* dst, u32 frames, const float*) {
        const s16* s = static_cast<const s16*>(src);
        float* d = static_cast<float*>(dst);

        const u32 num_samples = frames << 3;
        for (u32 i = 0; i < num_samples; i++) {
            d[i] = s[i] * INV_VOLUME_0DB;
        }
    }

#ifdef HAS_SSE2
    static void ConvertS16_8CH_SIMD(const void* src, void* dst, u32 frames, const float*) {
        const s16* s = static_cast<const s16*>(src);
        float* d = static_cast<float*>(dst);

        const __m128 scale = _mm_set1_ps(INV_VOLUME_0DB);
        const u32 num_samples = frames << 3;
        u32 i = 0;

        for (; i + 8 <= num_samples; i += 8) {
            __m128i s16_vals = _mm_loadu_si128(reinterpret_cast<const __m128i*>(&s[i]));
            __m128i s32_lo = _mm_cvtepi16_epi32(s16_vals);
            __m128i s32_hi = _mm_cvtepi16_epi32(_mm_srli_si128(s16_vals, 8));
            __m128 f_lo = _mm_mul_ps(_mm_cvtepi32_ps(s32_lo), scale);
            __m128 f_hi = _mm_mul_ps(_mm_cvtepi32_ps(s32_hi), scale);
            _mm_storeu_ps(&d[i], f_lo);
            _mm_storeu_ps(&d[i + 4], f_hi);
        }

        for (; i < num_samples; i++) {
            d[i] = s[i] * INV_VOLUME_0DB;
        }
    }
#endif

    static void ConvertF32Mono(const void* src, void* dst, u32 frames, const float*) {
        std::memcpy(dst, src, frames * sizeof(float));
    }

    static void ConvertF32Stereo(const void* src, void* dst, u32 frames, const float*) {
        std::memcpy(dst, src, frames * 2 * sizeof(float));
    }

    static void ConvertF32_8CH(const void* src, void* dst, u32 frames, const float*) {
        std::memcpy(dst, src, frames * 8 * sizeof(float));
    }

    static void ConvertF32Std8CH(const void* src, void* dst, u32 frames, const float*) {
        const float* s = static_cast<const float*>(src);
        float* d = static_cast<float*>(dst);

        for (u32 i = 0; i < frames; i++) {
            const u32 offset = i << 3;

            d[offset + FL] = s[offset + FL];
            d[offset + FR] = s[offset + FR];
            d[offset + FC] = s[offset + FC];
            d[offset + LF] = s[offset + LF];
            d[offset + SL] = s[offset + STD_SL];
            d[offset + SR] = s[offset + STD_SR];
            d[offset + BL] = s[offset + STD_BL];
            d[offset + BR] = s[offset + STD_BR];
        }
    }

    const u32 buffer_frames;
    const u32 sample_rate;
    const u32 num_channels;
    const bool is_float;
    const bool is_std;
    bool ps4_downmix{false};
    u32 mixed_channels{2};

    u64 period_us{0};
    u64 next_output_time{0};

    std::vector<float> internal;
    std::vector<s16> stereo;
    ConverterFunc convert{nullptr};
    std::atomic<float> game_gain{1.0f};
    PortRing ring;
};

std::unique_ptr<PortBackend> FrontendAudioOut::Open(PortOut& port) {
    return std::make_unique<FrontendPortBackend>(port);
}

}
