# Setting it to a range tells it that it supports the features on the newer
# versions as well, avoiding setting policies.
cmake_minimum_required(VERSION 3.16...3.25)

# Enabling this cmake policy gets rid of warnings regarding LTO.
cmake_policy(SET CMP0069 NEW)
set(CMAKE_POLICY_DEFAULT_CMP0069 NEW)

if(${CMAKE_SOURCE_DIR} STREQUAL ${CMAKE_BINARY_DIR})
	message(FATAL_ERROR "PCSX2 does not support in-tree builds.  Please make a build directory that is not the PCSX2 source directory and generate your CMake project there using either `cmake -B build_directory` or by running cmake from the build directory.")
endif()

# Project Name
project(Pcsx2 C CXX)

# Variable to check that people use the good file
set(TOP_CMAKE_WAS_SOURCED TRUE)

# set module path
set(CMAKE_MODULE_PATH ${CMAKE_SOURCE_DIR}/cmake)

# Write binaries to the bin directory under the build directory.
# This makes it simple to run development builds directly out of the build directory.
if (UNIX AND NOT APPLE)
	set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/bin")
	set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/bin")
endif()

# include some generic functions to ensure correctness of the env
include(Pcsx2Utils)

check_no_parenthesis_in_path()
detect_operating_system()
detect_compiler()

#-------------------------------------------------------------------------------
# Include specific module
set(PS2_3RD ${CMAKE_SOURCE_DIR}/../../../include/sony-ps2/3rdparty)
include_directories(${CMAKE_SOURCE_DIR}/../../../include/sony-ps2 ${PS2_3RD}/lzma/include ${PS2_3RD}/cpuinfo/src ${PS2_3RD}/cpuinfo/include ${PS2_3RD}/rapidjson/include ${PS2_3RD}/zydis/dependencies/zycore/include ${PS2_3RD}/zydis/include ${PS2_3RD}/fmt/include ${PS2_3RD}/include ${PS2_3RD}/rcheevos/include ${PS2_3RD}/imgui/include ${PS2_3RD}/demangler/include ${PS2_3RD}/soundtouch ${PS2_3RD}/cubeb/include ${PS2_3RD}/vixl/include ${PS2_3RD}/vulkan/include ${PS2_3RD}/glad/include ${PS2_3RD}/libchdr/include ${PS2_3RD}/discord-rpc/include ${PS2_3RD}/ccc/src ${PS2_3RD}/freesurround/include ${PS2_3RD}/rainterface ${PS2_3RD}/fast_float/include ${PS2_3RD}/soundtouch/soundtouch ${PS2_3RD}/vixl/include/vixl/aarch64 ${PS2_3RD}/vixl/include/vixl ${PS2_3RD}/zydis/src ${PS2_3RD}/cubeb/subprojects ${PS2_3RD}/cpuinfo/deps/clog/include ${PS2_3RD}/libzip/lib)
include(BuildParameters)
include(SearchForStuff)

# Must be done after SearchForStuff
get_git_version_info()
write_svnrev_h()

include_directories(${CMAKE_SOURCE_DIR}/../../../include/sony-ps2 ${CMAKE_SOURCE_DIR}/../../../include/sony-ps2/pcsx2)

# make common
add_subdirectory(common)

# make pcsx2
add_subdirectory(pcsx2)

if(NOT IS_SUPPORTED_COMPILER)
	message(WARNING "
*************** UNSUPPORTED CONFIGURATION ***************
You are not compiling PCSX2 with a supported compiler.
It may not even build successfully.
PCSX2 only supports the Clang and MSVC compilers.
No support will be provided, continue at your own risk.
*********************************************************")
endif()

if(ARCH_ARM64)
	message(WARNING "
*************** UNSUPPORTED CONFIGURATION ***************
Apple Silicon support in PCSX2 is INCOMPLETE. There are
currently no EE/VU/IOP recompilers, and games will run
VERY slow. There is no date for completion yet, you
should set -DCMAKE_OSX_ARCHITECTURES=x86_64 for now,
unless you want to work on the recompilers.
*********************************************************")
endif()

add_subdirectory(ps2_core)
