# SPDX-FileCopyrightText: Copyright 2026 Eden Emulator Project
# SPDX-License-Identifier: GPL-3.0-or-later

# SPDX-FileCopyrightText: 2018 yuzu Emulator Project
# SPDX-License-Identifier: GPL-2.0-or-later

add_subdirectory(host_shaders)
add_subdirectory(gpu_logging)

if(LIBVA_FOUND)
    set_source_files_properties(host1x/ffmpeg.cpp
        PROPERTIES COMPILE_DEFINITIONS LIBVA_FOUND=1)
    list(APPEND FFmpeg_LIBRARIES ${LIBVA_LIBRARIES})
endif()

add_library(video_core STATIC
    buffer_cache/buffer_cache.cpp
    cdma_pusher.cpp
    compatible_formats.cpp
    control/channel_state.cpp
    control/channel_state_cache.cpp
    control/scheduler.cpp
    dirty_flags.cpp
    dma_pusher.cpp
    engines/sw_blitter/blitter.cpp
    engines/sw_blitter/converter.cpp
    engines/draw_manager.cpp
    engines/engine_upload.cpp
    engines/fermi_2d.cpp
    engines/kepler_compute.cpp
    engines/kepler_memory.cpp
    engines/maxwell_3d.cpp
    engines/maxwell_dma.cpp
    engines/puller.cpp
    framebuffer_config.cpp
    fsr.cpp
    host1x/codecs/decoder.cpp
    host1x/codecs/h264.cpp
    host1x/codecs/vp8.cpp
    host1x/codecs/vp9.cpp
    host1x/ffmpeg.cpp
    host1x/control.cpp
    host1x/gpu_device_memory_manager.cpp
    host1x/host1x.cpp
    host1x/nvdec.cpp
    host1x/syncpoint_manager.cpp
    host1x/vic.cpp
    macro.cpp
    gpu.cpp
    gpu_thread.cpp
    memory_manager.cpp
    renderer_base.cpp

    # Null
    renderer_null/null_rasterizer.cpp
    renderer_null/renderer_null.cpp

    # Vulkan
    renderer_vulkan/present/filters.cpp
    renderer_vulkan/present/fsr.cpp
    renderer_vulkan/present/fxaa.cpp
    renderer_vulkan/present/layer.cpp
    renderer_vulkan/present/smaa.cpp
    renderer_vulkan/present/sgsr.cpp
    renderer_vulkan/present/util.cpp
    renderer_vulkan/present/window_adapt_pass.cpp
    renderer_vulkan/blit_image.cpp
    renderer_vulkan/fixed_pipeline_state.cpp
    renderer_vulkan/maxwell_to_vk.cpp
    renderer_vulkan/pipeline_statistics.cpp
    renderer_vulkan/renderer_vulkan.cpp
    renderer_vulkan/vk_blit_screen.cpp
    renderer_vulkan/vk_buffer_cache_base.cpp
    renderer_vulkan/vk_buffer_cache.cpp
    renderer_vulkan/vk_command_pool.cpp
    renderer_vulkan/vk_compute_pass.cpp
    renderer_vulkan/vk_compute_pipeline.cpp
    renderer_vulkan/vk_descriptor_buffer.cpp
    renderer_vulkan/vk_descriptor_pool.cpp
    renderer_vulkan/vk_fence_manager.cpp
    renderer_vulkan/vk_graphics_pipeline.cpp
    renderer_vulkan/vk_multi_range_buffer.cpp
    renderer_vulkan/vk_master_semaphore.cpp
    renderer_vulkan/vk_pipeline_cache.cpp
    renderer_vulkan/vk_present_manager.cpp
    renderer_vulkan/vk_query_cache.cpp
    renderer_vulkan/vk_rasterizer.cpp
    renderer_vulkan/vk_render_pass_cache.cpp
    renderer_vulkan/vk_resource_pool.cpp
    renderer_vulkan/vk_scheduler.cpp
    renderer_vulkan/vk_shader_util.cpp
    renderer_vulkan/vk_staging_buffer_pool.cpp
    renderer_vulkan/vk_state_tracker.cpp
    renderer_vulkan/vk_swapchain.cpp
    renderer_vulkan/vk_texture_cache.cpp
    renderer_vulkan/vk_texture_cache_base.cpp
    renderer_vulkan/vk_turbo_mode.cpp
    renderer_vulkan/vk_update_descriptor.cpp
    vulkan_common/vulkan_debug_callback.cpp
    vulkan_common/vulkan_device.cpp
    vulkan_common/vulkan_instance.cpp
    vulkan_common/vulkan_library.cpp
    vulkan_common/vulkan_memory_allocator.cpp
    vulkan_common/vulkan_surface.cpp
    vulkan_common/vulkan_wrapper.cpp
    vulkan_common/nsight_aftermath_tracker.cpp

    shader_cache.cpp
    shader_environment.cpp
    shader_notify.cpp
    surface.cpp
    texture_cache/accelerated_swizzle.cpp
    texture_cache/decode_bc.cpp
    texture_cache/formatter.cpp
    texture_cache/format_lookup_table.cpp
    texture_cache/image_base.cpp
    texture_cache/image_info.cpp
    texture_cache/image_view_base.cpp
    texture_cache/image_view_info.cpp
    texture_cache/texture_cache.cpp
    texture_cache/util.cpp
    textures/astc.cpp
    textures/bcn.cpp
    textures/decoders.cpp
    textures/texture.cpp
    textures/workers.cpp
    transform_feedback.cpp
    video_core.cpp
)

if (ENABLE_LSFG)
    target_sources(video_core PRIVATE
        frame_gen/lossless_dll.cpp
        frame_gen/lsfg_translate.cpp
        renderer_vulkan/present/frame_gen.cpp
        renderer_vulkan/present/frame_gen_pacer.cpp
        renderer_vulkan/present/lsfg_alpha.cpp
        renderer_vulkan/present/lsfg_beta.cpp
        renderer_vulkan/present/lsfg_chain.cpp
        renderer_vulkan/present/lsfg_common.cpp
        renderer_vulkan/present/lsfg_delta.cpp
        renderer_vulkan/present/lsfg_gamma.cpp
        renderer_vulkan/present/lsfg_generate.cpp
        renderer_vulkan/present/lsfg_mipmaps.cpp
        renderer_vulkan/present/lsfg_shaders.cpp
    )
    target_compile_definitions(video_core PUBLIC HAS_LSFG)
endif()

if (ENABLE_RESHADE)
    set(BUNDLED_FX_DIR ${CMAKE_SOURCE_DIR}/dist/post_shaders)
    set(BUNDLED_FX_HEADER ${CMAKE_CURRENT_BINARY_DIR}/bundled_fx_effects.h)
    file(GLOB BUNDLED_FX_FILES ${BUNDLED_FX_DIR}/*.fx)

    add_custom_command(
        OUTPUT ${BUNDLED_FX_HEADER}
        COMMAND ${CMAKE_COMMAND} -P
            ${CMAKE_CURRENT_SOURCE_DIR}/post_processing/GenerateBundledEffects.cmake
            ${BUNDLED_FX_DIR} ${BUNDLED_FX_HEADER}
        DEPENDS ${BUNDLED_FX_FILES}
    )

    set(BUNDLED_PRESET_DIR ${CMAKE_SOURCE_DIR}/dist/post_presets)
    set(BUNDLED_PRESET_HEADER ${CMAKE_CURRENT_BINARY_DIR}/bundled_fx_presets.h)
    file(GLOB BUNDLED_PRESET_FILES ${BUNDLED_PRESET_DIR}/*.fxp)

    add_custom_command(
        OUTPUT ${BUNDLED_PRESET_HEADER}
        COMMAND ${CMAKE_COMMAND} -P
            ${CMAKE_CURRENT_SOURCE_DIR}/post_processing/GenerateBundledPresets.cmake
            ${BUNDLED_PRESET_DIR} ${BUNDLED_PRESET_HEADER}
        DEPENDS ${BUNDLED_PRESET_FILES}
    )

    target_sources(video_core PRIVATE
        post_processing/fx_chain.cpp
        post_processing/fx_compile.cpp
        post_processing/fx_effect.cpp
        post_processing/fx_preset.cpp
        renderer_vulkan/present/post_process.cpp
        ${BUNDLED_FX_HEADER}
        ${BUNDLED_PRESET_HEADER}
    )
    target_include_directories(video_core PRIVATE ${CMAKE_CURRENT_BINARY_DIR})
    target_link_libraries(video_core PRIVATE reshadefx::reshadefx)
    target_compile_definitions(video_core PUBLIC HAS_RESHADE)
endif()

if (ENABLE_OPENGL)
    target_sources(video_core PRIVATE
        renderer_opengl/present/filters.cpp
        renderer_opengl/present/fsr.cpp
        renderer_opengl/present/fxaa.cpp
        renderer_opengl/present/layer.cpp
        renderer_opengl/present/smaa.cpp
        renderer_opengl/present/window_adapt_pass.cpp
        renderer_opengl/blit_image.cpp
        renderer_opengl/gl_blit_screen.cpp
        renderer_opengl/gl_buffer_cache_base.cpp
        renderer_opengl/gl_buffer_cache.cpp
        renderer_opengl/gl_compute_pipeline.cpp
        renderer_opengl/gl_device.cpp
        renderer_opengl/gl_fence_manager.cpp
        renderer_opengl/gl_graphics_pipeline.cpp
        renderer_opengl/gl_rasterizer.cpp
        renderer_opengl/gl_resource_manager.cpp
        renderer_opengl/gl_shader_cache.cpp
        renderer_opengl/gl_shader_manager.cpp
        renderer_opengl/gl_shader_util.cpp
        renderer_opengl/gl_state_tracker.cpp
        renderer_opengl/gl_staging_buffer_pool.cpp
        renderer_opengl/gl_texture_cache.cpp
        renderer_opengl/gl_texture_cache_base.cpp
        renderer_opengl/gl_query_cache.cpp
        renderer_opengl/renderer_opengl.cpp
        renderer_opengl/util_shaders.cpp
    )
endif()

target_link_libraries(video_core PUBLIC common)
target_link_libraries(video_core PUBLIC shader_recompiler stb bc_decoder gpu_logging)
if (ENABLE_OPENGL)
    target_link_libraries(video_core PUBLIC glad)
endif()

if (YUZU_USE_EXTERNAL_FFMPEG)
    add_dependencies(video_core ffmpeg-build)
endif()

target_include_directories(video_core PUBLIC ${FFmpeg_INCLUDE_DIR})

target_link_libraries(video_core PRIVATE ${FFmpeg_LIBRARIES})
target_link_options(video_core PRIVATE ${FFmpeg_LDFLAGS})

add_dependencies(video_core host_shaders)
target_include_directories(video_core PRIVATE ${HOST_SHADERS_INCLUDE})

target_link_libraries(video_core PRIVATE sirit::sirit)

# Header-only stuff needed by all dependent targets
target_link_libraries(video_core PUBLIC Vulkan::Headers Vulkan::UtilityHeaders GPUOpen::VulkanMemoryAllocator)

if (ENABLE_NSIGHT_AFTERMATH)
    if (NOT DEFINED ENV{NSIGHT_AFTERMATH_SDK})
        message(FATAL_ERROR "Environment variable NSIGHT_AFTERMATH_SDK has to be provided")
    endif()
    if (NOT WIN32)
        message(FATAL_ERROR "Nsight Aftermath doesn't support non-Windows platforms")
    endif()
    target_compile_definitions(video_core PRIVATE HAS_NSIGHT_AFTERMATH)
    target_include_directories(video_core PRIVATE "$ENV{NSIGHT_AFTERMATH_SDK}/include")
endif()

if (MSVC)
    target_compile_options(video_core PRIVATE
        /we4242 # 'identifier': conversion from 'type1' to 'type2', possible loss of data
        /we4244 # 'conversion': conversion from 'type1' to 'type2', possible loss of data
    )
else()
    if (APPLE)
        # error: declaration shadows a typedef in 'interval_base_set<SubType, DomainT, Compare, Interval, Alloc>'
        # error: implicit conversion loses integer precision: 'int' to 'boost::icl::bound_type' (aka 'unsigned char')
        target_compile_options(video_core PRIVATE
            $<$<COMPILE_LANGUAGE:C,CXX>:-Wno-shadow>
            $<$<COMPILE_LANGUAGE:C,CXX>:-Wno-unused-local-typedef>)
    else()
        target_compile_options(video_core PRIVATE $<$<COMPILE_LANGUAGE:C,CXX>:-Wconversion>)
    endif()

    target_compile_options(video_core PRIVATE $<$<COMPILE_LANGUAGE:C,CXX>:-Wno-sign-conversion>)

    # xbyak
    set_source_files_properties(macro/macro_jit_x64.cpp PROPERTIES COMPILE_OPTIONS "-Wno-conversion;-Wno-shadow")

    # Get around GCC failing with intrinsics in Debug
    if (CXX_GCC AND CMAKE_BUILD_TYPE MATCHES "Debug")
        set_source_files_properties(host1x/vic.cpp PROPERTIES COMPILE_OPTIONS "-O2")
    endif()
endif()

if (ENABLE_OPENGL)
    target_compile_definitions(video_core PUBLIC HAS_OPENGL)
endif()

if (ARCHITECTURE_x86_64)
    target_link_libraries(video_core PUBLIC xbyak::xbyak)
endif()

if (ARCHITECTURE_x86_64 OR ARCHITECTURE_arm64)
    target_link_libraries(video_core PRIVATE dynarmic::dynarmic)
endif()

if (ANDROID AND ARCHITECTURE_arm64)
    target_link_libraries(video_core PRIVATE adrenotools)
endif()

create_target_directory_groups(video_core)
