# SPDX-FileCopyrightText: Copyright 2026 Eden Emulator Project
# SPDX-License-Identifier: GPL-3.0-or-later
add_library(dynarmic STATIC

    backend/block_range_information.cpp
    common/crypto/aes.cpp
    common/crypto/crc32.cpp
    common/fp/fused.cpp
    common/fp/op/FPCompare.cpp
    common/fp/op/FPConvert.cpp
    common/fp/op/FPMulAdd.cpp
    common/fp/op/FPRecipEstimate.cpp
    common/fp/op/FPRecipExponent.cpp
    common/fp/op/FPRecipStepFused.cpp
    common/fp/op/FPRoundInt.cpp
    common/fp/op/FPRSqrtEstimate.cpp
    common/fp/op/FPRSqrtStepFused.cpp
    common/fp/op/FPToFixed.cpp
    common/fp/process_exception.cpp
    common/fp/process_nan.cpp
    common/fp/unpacked.cpp
    common/llvm_disassemble.cpp
    common/math_util.cpp
    common/u128.cpp
    frontend/A32/a32_types.cpp
    frontend/A64/a64_types.cpp
    frontend/imm.cpp
    ir/basic_block.cpp
    ir/location_descriptor.cpp
    ir/microinstruction.cpp
    ir/opcodes.cpp
    ir/opt_passes.cpp
    ir/type.cpp
    ir/value.cpp
    # A32
    frontend/A32/a32_ir_emitter.cpp
    frontend/A32/a32_location_descriptor.cpp
    frontend/A32/translate/a32_translate.cpp
    frontend/A32/translate/conditional_state.cpp
    frontend/A32/translate/translate_arm.cpp
    frontend/A32/translate/translate_thumb.cpp
    # A64
    frontend/A64/a64_ir_emitter.cpp
    frontend/A64/a64_location_descriptor.cpp
    frontend/A64/translate/a64_translate.cpp
)

if (ARCHITECTURE_x86_64)
    # Newer versions of xbyak (>= 7.25.0) have stricter checks that currently
    # fail in dynarmic
    target_compile_definitions(dynarmic PRIVATE XBYAK_STRICT_CHECK_MEM_REG_SIZE=0)

    target_compile_definitions(dynarmic PRIVATE XBYAK_OLD_DISP_CHECK=1)
    target_link_libraries(dynarmic PRIVATE xbyak::xbyak)

    target_sources(dynarmic PRIVATE
        backend/x64/abi.cpp
        backend/x64/block_of_code.cpp
        backend/x64/callback.cpp
        backend/x64/constant_pool.cpp
        backend/x64/emit_x64.cpp
        backend/x64/emit_x64_aes.cpp
        backend/x64/emit_x64_crc32.cpp
        backend/x64/emit_x64_data_processing.cpp
        backend/x64/emit_x64_floating_point.cpp
        backend/x64/emit_x64_packed.cpp
        backend/x64/emit_x64_saturation.cpp
        backend/x64/emit_x64_sha.cpp
        backend/x64/emit_x64_sm4.cpp
        backend/x64/emit_x64_vector.cpp
        backend/x64/emit_x64_vector_floating_point.cpp
        backend/x64/emit_x64_vector_saturation.cpp
        backend/x64/exclusive_monitor.cpp
        backend/x64/perf_map.cpp
        backend/x64/reg_alloc.cpp
        backend/x64/verbose_debugging_output.cpp
        common/spin_lock_x64.cpp
        # A32
        backend/x64/a32_emit_x64.cpp
        backend/x64/a32_emit_x64_memory.cpp
        backend/x64/a32_interface.cpp
        backend/x64/a32_jitstate.cpp
        # A64
        backend/x64/a64_emit_x64.cpp
        backend/x64/a64_emit_x64_memory.cpp
        backend/x64/a64_interface.cpp
        backend/x64/a64_jitstate.cpp
    )
endif()

if (ARCHITECTURE_arm64)
    target_link_libraries(dynarmic PRIVATE merry::oaknut)

    target_sources(dynarmic PRIVATE
        backend/arm64/a32_jitstate.cpp
        backend/arm64/abi.cpp
        backend/arm64/address_space.cpp
        backend/arm64/emit_arm64.cpp
        backend/arm64/emit_arm64_a32.cpp
        backend/arm64/emit_arm64_a32_coprocessor.cpp
        backend/arm64/emit_arm64_a32_memory.cpp
        backend/arm64/emit_arm64_a64.cpp
        backend/arm64/emit_arm64_a64_memory.cpp
        backend/arm64/emit_arm64_cryptography.cpp
        backend/arm64/emit_arm64_data_processing.cpp
        backend/arm64/emit_arm64_floating_point.cpp
        backend/arm64/emit_arm64_memory.cpp
        backend/arm64/emit_arm64_packed.cpp
        backend/arm64/emit_arm64_saturation.cpp
        backend/arm64/emit_arm64_vector.cpp
        backend/arm64/emit_arm64_vector_floating_point.cpp
        backend/arm64/emit_arm64_vector_saturation.cpp
        backend/arm64/exclusive_monitor.cpp
        backend/arm64/fpsr_manager.cpp
        backend/arm64/reg_alloc.cpp
        backend/arm64/verbose_debugging_output.cpp
        common/spin_lock_arm64.cpp
        # A32
        backend/arm64/a32_address_space.cpp
        backend/arm64/a32_interface.cpp
        # A64
        backend/arm64/a64_address_space.cpp
        backend/arm64/a64_interface.cpp
    )
endif()

if (ARCHITECTURE_riscv64)
    target_link_libraries(dynarmic PRIVATE biscuit::biscuit)

    target_sources(dynarmic PRIVATE
        backend/riscv64/a32_jitstate.cpp
        backend/riscv64/emit_riscv64_a32.cpp
        backend/riscv64/emit_riscv64_a32_coprocessor.cpp
        backend/riscv64/emit_riscv64_a32_memory.cpp
        backend/riscv64/emit_riscv64_a64.cpp
        backend/riscv64/emit_riscv64_a64_memory.cpp
        backend/riscv64/emit_riscv64_cryptography.cpp
        backend/riscv64/emit_riscv64_data_processing.cpp
        backend/riscv64/emit_riscv64_floating_point.cpp
        backend/riscv64/emit_riscv64_packed.cpp
        backend/riscv64/emit_riscv64_saturation.cpp
        backend/riscv64/emit_riscv64_vector_floating_point.cpp
        backend/riscv64/emit_riscv64_vector_saturation.cpp
        backend/riscv64/emit_riscv64_vector.cpp
        backend/riscv64/emit_riscv64.cpp
        backend/riscv64/exclusive_monitor.cpp
        backend/riscv64/reg_alloc.cpp
        # A32
        backend/riscv64/a32_address_space.cpp
        backend/riscv64/a32_interface.cpp
        backend/riscv64/a64_interface.cpp

        common/spin_lock_riscv64.cpp
    )
    message(WARNING "TODO: Incomplete frontend for this host architecture")
endif()

if (ARCHITECTURE_loongarch64)
    target_link_libraries(dynarmic PRIVATE lagoon::lagoon)

    target_sources(dynarmic PRIVATE
        backend/loongarch64/a32_jitstate.cpp
        backend/loongarch64/emit_loongarch64.cpp
        backend/loongarch64/emit_loongarch64_a32.cpp
        backend/loongarch64/emit_loongarch64_data_processing.cpp
        backend/loongarch64/a32_address_space.cpp
        backend/loongarch64/a32_interface.cpp
        backend/loongarch64/a64_interface.cpp
        backend/loongarch64/exclusive_monitor.cpp
        backend/loongarch64/reg_alloc.cpp

        common/spin_lock_loongarch64.cpp
    )
    message(WARNING "TODO: Incomplete frontend for this host architecture")
endif()

if (WIN32)
    target_sources(dynarmic PRIVATE backend/exception_handler_windows.cpp)
elseif (APPLE)
    find_path(MACH_EXC_DEFS_DIR "mach/mach_exc.defs")
    if (NOT MACH_EXC_DEFS_DIR)
        message(WARNING "macOS fastmem disabled: unable to find mach/mach_exc.defs")
        target_sources(dynarmic PRIVATE backend/exception_handler_generic.cpp)
    else()
        message(STATUS "mach/mach_exc.defs location: ${MACH_EXC_DEFS_DIR}")
        execute_process(
            COMMAND
                mkdir -p "${CMAKE_CURRENT_SOURCE_DIR}/backend/x64/mig"
            COMMAND
                mig
                -arch x86_64
                -user "${CMAKE_CURRENT_SOURCE_DIR}/backend/x64/mig/mach_exc_user.c"
                -header "${CMAKE_CURRENT_SOURCE_DIR}/backend/x64/mig/mach_exc_user.h"
                -server "${CMAKE_CURRENT_SOURCE_DIR}/backend/x64/mig/mach_exc_server.c"
                -sheader "${CMAKE_CURRENT_SOURCE_DIR}/backend/x64/mig/mach_exc_server.h"
                -isysroot ${CMAKE_OSX_SYSROOT}
                "${MACH_EXC_DEFS_DIR}/mach/mach_exc.defs"
            COMMAND_ERROR_IS_FATAL ANY
        )
        execute_process(
            COMMAND
                mkdir -p "${CMAKE_CURRENT_SOURCE_DIR}/backend/arm64/mig"
            COMMAND
                mig
                -arch arm64
                -user "${CMAKE_CURRENT_SOURCE_DIR}/backend/arm64/mig/mach_exc_user.c"
                -header "${CMAKE_CURRENT_SOURCE_DIR}/backend/arm64/mig/mach_exc_user.h"
                -server "${CMAKE_CURRENT_SOURCE_DIR}/backend/arm64/mig/mach_exc_server.c"
                -sheader "${CMAKE_CURRENT_SOURCE_DIR}/backend/arm64/mig/mach_exc_server.h"
                -isysroot ${CMAKE_OSX_SYSROOT}
                "${MACH_EXC_DEFS_DIR}/mach/mach_exc.defs"
            COMMAND_ERROR_IS_FATAL ANY
        )
        target_sources(dynarmic PRIVATE
            backend/exception_handler_macos.cpp
            backend/exception_handler_macos_mig.c
        )
    endif()
elseif (UNIX AND NOT HAIKUOS)
    # Haiku lacks <ucontext.h>
    if (CMAKE_SYSTEM_NAME STREQUAL "Linux")
        target_link_libraries(dynarmic PRIVATE rt)
    endif()
    target_sources(dynarmic PRIVATE backend/exception_handler_posix.cpp)
else()
    target_sources(dynarmic PRIVATE backend/exception_handler_generic.cpp)
endif()

include(CreateDirectoryGroups)
create_target_directory_groups(dynarmic)

target_include_directories(dynarmic PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/..>
    $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>
)
set_target_properties(dynarmic PROPERTIES
    VERSION ${dynarmic_VERSION}
    SOVERSION ${dynarmic_VERSION_MAJOR}.${dynarmic_VERSION_MINOR}
)

target_compile_options(dynarmic PRIVATE ${DYNARMIC_CXX_FLAGS})

target_link_libraries(dynarmic PUBLIC common)

if (BOOST_NO_HEADERS)
    target_link_libraries(dynarmic PRIVATE Boost::variant Boost::icl Boost::pool)
else()
    target_link_libraries(dynarmic PRIVATE Boost::headers)
endif()

if (DYNARMIC_USE_LLVM)
    target_include_directories(dynarmic PRIVATE ${LLVM_INCLUDE_DIRS})
    target_compile_definitions(dynarmic PRIVATE DYNARMIC_USE_LLVM=1 ${LLVM_DEFINITIONS})
    llvm_config(dynarmic USE_SHARED armdesc armdisassembler aarch64desc aarch64disassembler x86desc x86disassembler)
endif()
if (DYNARMIC_HOST_FEATURE_OVERRIDE)
    target_compile_definitions(dynarmic PRIVATE DYNARMIC_HOST_FEATURE_OVERRIDE=1)
endif()
if (DYNARMIC_ENABLE_NO_EXECUTE_SUPPORT)
    target_compile_definitions(dynarmic PRIVATE DYNARMIC_ENABLE_NO_EXECUTE_SUPPORT=1)
endif()

# need to link to stdc++exp (on glibc++ only) for std::print on mingw
if (MINGW)
    include(CheckCXXSymbolExists)

    check_cxx_symbol_exists(__GLIBCXX__ "version" HAS_LIBSTDCXX)

    if(HAS_LIBSTDCXX)
        message(STATUS "[dynarmic] MinGW libstdc++ needs stdc++exp")
        target_link_libraries(dynarmic PUBLIC stdc++exp)
    endif()
endif()