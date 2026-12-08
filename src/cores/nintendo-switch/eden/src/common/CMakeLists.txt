# SPDX-FileCopyrightText: Copyright 2026 Eden Emulator Project
# SPDX-License-Identifier: GPL-3.0-or-later

# SPDX-FileCopyrightText: 2018 yuzu Emulator Project SPDX-License-Identifier:
# GPL-2.0-or-later

if(DEFINED ENV{AZURECIREPO})
    set(BUILD_REPOSITORY $ENV{AZURECIREPO})
endif()
if(DEFINED ENV{TITLEBARFORMATIDLE})
    set(TITLE_BAR_FORMAT_IDLE $ENV{TITLEBARFORMATIDLE})
endif()
if(DEFINED ENV{TITLEBARFORMATRUNNING})
    set(TITLE_BAR_FORMAT_RUNNING $ENV{TITLEBARFORMATRUNNING})
endif()
if(DEFINED ENV{DISPLAYVERSION})
    set(DISPLAY_VERSION $ENV{DISPLAYVERSION})
endif()

include(GenerateSCMRev)

add_library(
    common STATIC
    address_space.cpp
    assert.cpp
    cityhash.cpp
    demangle.cpp
    device_power_state.cpp
    dynamic_library.cpp
    error.cpp
    fiber.cpp
    frontend/emu_window.cpp
    frontend/framebuffer_layout.cpp
    fs/file.cpp
    fs/fs.cpp
    fs/fs_util.cpp
    fs/path_util.cpp
    heap_tracker.cpp
    hex_util.cpp
    host_memory.cpp
    logging.cpp
    lz4_compression.cpp
    memory_detect.cpp
    multi_level_page_table.cpp
    page_table.cpp
    param_package.cpp
    ${CMAKE_CURRENT_BINARY_DIR}/scm_rev.cpp
    settings.cpp
    settings_common.cpp
    settings_input.cpp
    sparse_large_vector.cpp
    stb.cpp
    steady_clock.cpp
    stream.cpp
    string_util.cpp
    thread.cpp
    adpf.cpp
    time_zone.cpp
    random.cpp
    uuid.cpp
    zstd_compression.cpp
     fs/ryujinx_compat.cpp
     fs/symlink.cpp
    cpu_features.cpp
     net/net.cpp
     )

add_library(zbic_compression STATIC zbic_compression.cpp )
target_link_libraries(zbic_compression PRIVATE zbic::zbic)
target_compile_options(zbic_compression PRIVATE
    "$<$<CXX_COMPILER_ID:Clang,GNU>:-Wno-unused-function;-Wno-missing-declarations;-Wno-shadow>")

target_link_libraries(common PUBLIC zbic_compression)

if(WIN32)
    target_sources(common PRIVATE windows/timer_resolution.cpp
        )
    target_link_libraries(common PRIVATE ntdll)
endif()

if(NOT WIN32)
    target_sources(common PRIVATE signal_chain.cpp )
endif()

if(ANDROID)
    target_sources(
        common
        PUBLIC fs/fs_android.cpp
        android/android_common.cpp
        android/id_cache.cpp
        )
endif()

if(ARCHITECTURE_x86_64)
    target_sources(
        common
        PRIVATE
        x64/rdtsc.cpp
        )
    target_link_libraries(common PRIVATE xbyak::xbyak)
endif()

if(MSVC)
    target_compile_definitions(
        common
        PRIVATE # The standard library doesn't provide any replacement for codecvt
        # yet so we can disable this deprecation warning for the time being.
        _SILENCE_CXX17_CODECVT_HEADER_DEPRECATION_WARNING)
    target_compile_options(
        common
        PRIVATE /we4242 # 'identifier': conversion from 'type1' to 'type2', possible
        # loss of data
        /we4254 # 'operator': conversion from 'type1:field_bits' to
        # 'type2:field_bits', possible loss of data
        /we4800 # Implicit conversion from 'type' to bool. Possible
        # information loss
    )
else()
    set_source_files_properties(
        stb.cpp
        PROPERTIES
        COMPILE_OPTIONS
        "-Wno-implicit-fallthrough;-Wno-missing-declarations;-Wno-missing-field-initializers")

    # Get around GCC failing with intrinsics in Debug
    if(CXX_GCC AND CMAKE_BUILD_TYPE MATCHES "Debug")
        set_property(
            SOURCE stb.cpp
            APPEND
            PROPERTY COMPILE_OPTIONS ";-O2")
    endif()
endif()

if(CXX_CLANG AND NOT MSVC)
    target_compile_options(common PRIVATE
        $<$<COMPILE_LANGUAGE:C,CXX>:-fsized-deallocation>
        $<$<COMPILE_LANGUAGE:C,CXX>:-Wunreachable-code-aggressive>)
endif()

if (BOOST_NO_HEADERS)
    target_link_libraries(common PUBLIC Boost::algorithm Boost::heap Boost::icl Boost::pool Boost::asio)
else()
    target_link_libraries(common PUBLIC Boost::headers)
endif()
target_link_libraries(common PRIVATE OpenSSL::SSL)
target_link_libraries(common PUBLIC Boost::filesystem Boost::context)

if (lz4_ADDED)
    target_include_directories(common PRIVATE ${lz4_SOURCE_DIR}/lib)
endif()

target_link_libraries(common PUBLIC stb::headers Threads::Threads)
target_link_libraries(common PRIVATE lz4::lz4 zstd::zstd)

# Please refer to src/common/demangle.cpp
if (WIN32)
    target_link_libraries(common PRIVATE LLVM::Demangle)
endif()

if(ANDROID)
    # For ASharedMemory_create
    target_link_libraries(common PRIVATE android)
endif()

create_target_directory_groups(common)
