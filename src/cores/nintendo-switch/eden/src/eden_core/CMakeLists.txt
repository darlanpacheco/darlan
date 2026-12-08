add_library(eden_core STATIC glue.cpp x11_window.cpp)
target_link_libraries(eden_core PUBLIC common core input_common video_core audio_core hid_core Threads::Threads X11)

add_executable(eden_test test.cpp)
target_link_libraries(eden_test PRIVATE eden_core)
