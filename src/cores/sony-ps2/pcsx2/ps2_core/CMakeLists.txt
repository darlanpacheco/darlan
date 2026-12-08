add_library(ps2_core STATIC glue.cpp)
target_include_directories(ps2_core PRIVATE "${CMAKE_BINARY_DIR}/common/include" "${CMAKE_SOURCE_DIR}/pcsx2" "${CMAKE_SOURCE_DIR}")
target_compile_definitions(ps2_core PRIVATE PS2_RESOURCES_DIR="${CMAKE_SOURCE_DIR}/bin/resources")
target_link_libraries(ps2_core PUBLIC PCSX2_FLAGS PCSX2)

add_executable(ps2_test test.cpp)
target_link_libraries(ps2_test PRIVATE ps2_core)
