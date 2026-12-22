
#pragma once

#include <atomic>
#include <thread>

#include "common/types.h"
#include "input/controller.h"

namespace Frontend {

enum class WindowSystemType : u8 {
    Headless,
    Windows,
    X11,
    Wayland,
    Metal,
};

struct WindowSystemInfo {
    void* display_connection = nullptr;
    void* render_surface = nullptr;
    float render_surface_scale = 1.0f;
    WindowSystemType type = WindowSystemType::Headless;
};

class Window {
public:
    Window(s32 width, s32 height, Input::GameControllers* controllers);
    ~Window();

    s32 GetWidth() const {
        return width;
    }

    s32 GetHeight() const {
        return height;
    }

    bool IsOpen() const {
        return is_open;
    }

    void Close() {
        is_open = false;
    }

    WindowSystemInfo GetWindowInfo() const {
        return {};
    }

    void WaitEvent();
    void InitTimers();

    void RequestKeyboard() {}
    void ReleaseKeyboard() {}

private:
    s32 width;
    s32 height;
    Input::GameControllers controllers{};
    std::atomic<bool> is_open{true};
    std::thread poll_thread;
};

}
