add_library(vixl
	src/aarch64/assembler-aarch64.cc
	src/aarch64/assembler-sve-aarch64.cc
	src/aarch64/cpu-aarch64.cc
	src/aarch64/cpu-features-auditor-aarch64.cc
	src/aarch64/decoder-aarch64.cc
	src/aarch64/debugger-aarch64.cc
	src/aarch64/disasm-aarch64.cc
	src/aarch64/instructions-aarch64.cc
	src/aarch64/logic-aarch64.cc
	src/aarch64/macro-assembler-aarch64.cc
	src/aarch64/macro-assembler-sve-aarch64.cc
	src/aarch64/operands-aarch64.cc
	src/aarch64/pointer-auth-aarch64.cc
	src/aarch64/registers-aarch64.cc
	src/aarch64/simulator-aarch64.cc
	src/code-buffer-vixl.cc
	src/compiler-intrinsics-vixl.cc
	src/cpu-features.cc
	src/utils-vixl.cc
)

target_include_directories(vixl PUBLIC
	${CMAKE_CURRENT_SOURCE_DIR}/include
)
target_include_directories(vixl PRIVATE
	${CMAKE_CURRENT_SOURCE_DIR}/include/vixl
	${CMAKE_CURRENT_SOURCE_DIR}/include/vixl/aarch64
)
target_compile_definitions(vixl PUBLIC
	VIXL_INCLUDE_TARGET_A64
)

target_compile_definitions(vixl PRIVATE VIXL_CODE_BUFFER_MALLOC)

if("${CMAKE_BUILD_TYPE}" STREQUAL "Debug")
	message("Enabling vixl debug assertions")
	target_compile_definitions(vixl PUBLIC VIXL_DEBUG)
endif()

