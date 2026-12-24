

#include "audio_core/adsp_apps_audio_renderer/command_list_processor.h"
#include "audio_core/renderer_command_effect/biquad_filter.h"
#include "audio_core/renderer_command_effect/multi_tap_biquad_filter.h"

namespace AudioCore::Renderer {

void MultiTapBiquadFilterCommand::Dump(
    [[maybe_unused]] const AudioRenderer::CommandListProcessor& processor, std::string& string) {
    string += std::format(
        "MultiTapBiquadFilterCommand\n\tinput {:02X}\n\toutput {:02X}\n\tneeds_init ({}, {})\n",
        input, output, needs_init[0], needs_init[1]);
}

void MultiTapBiquadFilterCommand::Process(const AudioRenderer::CommandListProcessor& processor) {
    if (filter_tap_count > MaxBiquadFilters) {
        LOG_ERROR(Service_Audio, "Too many filter taps! {}", filter_tap_count);
        filter_tap_count = MaxBiquadFilters;
    }

    auto input_buffer{
        processor.mix_buffers.subspan(input * processor.sample_count, processor.sample_count)};
    auto output_buffer{
        processor.mix_buffers.subspan(output * processor.sample_count, processor.sample_count)};

    for (u32 i = 0; i < filter_tap_count; i++) {
        auto state{reinterpret_cast<VoiceState::BiquadFilterState*>(states[i])};
        if (needs_init[i]) {
            *state = {};
        }

        if (use_float_coefficients) {
            ApplyBiquadFilterFloat2(output_buffer, input_buffer, biquads_float[i].numerator,
                                    biquads_float[i].denominator, *state, processor.sample_count);
        } else {
            ApplyBiquadFilterFloat(output_buffer, input_buffer, biquads[i].b, biquads[i].a, *state,
                                   processor.sample_count);
        }
    }
}

bool MultiTapBiquadFilterCommand::Verify(const AudioRenderer::CommandListProcessor& processor) {
    return true;
}

}
