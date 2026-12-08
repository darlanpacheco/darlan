# SPDX-FileCopyrightText: Copyright 2026 Eden Emulator Project
# SPDX-License-Identifier: GPL-3.0-or-later

# SPDX-FileCopyrightText: 2018 yuzu Emulator Project
# SPDX-License-Identifier: GPL-2.0-or-later

add_library(audio_core STATIC
    adsp/adsp.cpp
    adsp/apps/audio_renderer/audio_renderer.cpp
    adsp/apps/audio_renderer/command_list_processor.cpp
    adsp/apps/opus/opus_decoder.cpp
    adsp/apps/opus/opus_decode_object.cpp
    adsp/apps/opus/opus_multistream_decode_object.cpp
    audio_core.cpp
    audio_event.cpp
    audio_render_manager.cpp
    audio_in_manager.cpp
    audio_out_manager.cpp
    audio_manager.cpp
    device/device_session.cpp
    in/audio_in.cpp
    in/audio_in_system.cpp
    opus/hardware_opus.cpp
    opus/decoder_manager.cpp
    opus/decoder.cpp
    out/audio_out.cpp
    out/audio_out_system.cpp
    renderer/audio_device.cpp
    renderer/audio_renderer.cpp
    renderer/behavior/behavior_info.cpp
    renderer/behavior/info_updater.cpp
    renderer/command/data_source/adpcm.cpp
    renderer/command/data_source/decode.cpp
    renderer/command/data_source/pcm_float.cpp
    renderer/command/data_source/pcm_int16.cpp
    renderer/command/effect/aux_.cpp
    renderer/command/effect/biquad_filter.cpp
    renderer/command/effect/capture.cpp
    renderer/command/effect/compressor.cpp
    renderer/command/effect/delay.cpp
    renderer/command/effect/i3dl2_reverb.cpp
    renderer/command/effect/light_limiter.cpp
    renderer/command/effect/multi_tap_biquad_filter.cpp
    renderer/command/effect/reverb.cpp
    renderer/command/mix/clear_mix.cpp
    renderer/command/mix/copy_mix.cpp
    renderer/command/mix/depop_for_mix_buffers.cpp
    renderer/command/mix/depop_prepare.cpp
    renderer/command/mix/mix.cpp
    renderer/command/mix/mix_ramp.cpp
    renderer/command/mix/mix_ramp_grouped.cpp
    renderer/command/mix/volume.cpp
    renderer/command/mix/volume_ramp.cpp
    renderer/command/performance/performance.cpp
    renderer/command/resample/downmix_6ch_to_2ch.cpp
    renderer/command/resample/resample.cpp
    renderer/command/resample/upsample.cpp
    renderer/command/sink/device.cpp
    renderer/command/sink/circular_buffer.cpp
    renderer/command/command_buffer.cpp
    renderer/command/command_generator.cpp
    renderer/command/command_processing_time_estimator.cpp
    renderer/effect/aux_.cpp
    renderer/effect/biquad_filter.cpp
    renderer/effect/buffer_mixer.cpp
    renderer/effect/capture.cpp
    renderer/effect/compressor.cpp
    renderer/effect/delay.cpp
    renderer/effect/effect_context.cpp
    renderer/effect/i3dl2.cpp
    renderer/effect/light_limiter.cpp
    renderer/effect/reverb.cpp
    renderer/mix/mix_context.cpp
    renderer/mix/mix_info.cpp
    renderer/memory/memory_pool_info.cpp
    renderer/memory/pool_mapper.cpp
    renderer/nodes/edge_matrix.cpp
    renderer/nodes/node_states.cpp
    renderer/performance/detail_aspect.cpp
    renderer/performance/entry_aspect.cpp
    renderer/performance/performance_manager.cpp
    renderer/sink/circular_buffer_sink_info.cpp
    renderer/sink/device_sink_info.cpp
    renderer/sink/sink_context.cpp
    renderer/sink/sink_info_base.cpp
    renderer/splitter/splitter_context.cpp
    renderer/splitter/splitter_destinations_data.cpp
    renderer/splitter/splitter_info.cpp
    renderer/system.cpp
    renderer/system_manager.cpp
    renderer/upsampler/upsampler_manager.cpp
    renderer/voice/voice_context.cpp
    renderer/voice/voice_info.cpp
    sink/sink_details.cpp
    sink/sink_stream.cpp
)

if (MSVC)
    target_compile_options(audio_core PRIVATE
        /we4242 # 'identifier': conversion from 'type1' to 'type2', possible loss of data
        /we4244 # 'conversion': conversion from 'type1' to 'type2', possible loss of data
        /we4245 # 'conversion': conversion from 'type1' to 'type2', signed/unsigned mismatch
        /we4254 # 'operator': conversion from 'type1:field_bits' to 'type2:field_bits', possible loss of data
        /we4800 # Implicit conversion from 'type' to bool. Possible information loss
    )
else()
    target_compile_options(audio_core PRIVATE
        $<$<COMPILE_LANGUAGE:C,CXX>:-Wconversion>
        $<$<COMPILE_LANGUAGE:C,CXX>:-Wno-sign-conversion>)
endif()

target_include_directories(audio_core PRIVATE ${OPUS_INCLUDE_DIRS})
target_link_libraries(audio_core PUBLIC common Opus::opus)

if (ENABLE_CUBEB)
    target_sources(audio_core PRIVATE
        sink/cubeb_sink.cpp
        )

    target_link_libraries(audio_core PRIVATE cubeb::cubeb)
    target_compile_definitions(audio_core PRIVATE HAVE_CUBEB=1)
endif()


create_target_directory_groups(audio_core)
