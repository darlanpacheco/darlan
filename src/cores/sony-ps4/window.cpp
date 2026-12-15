// SPDX-FileCopyrightText: Copyright 2026 shadPS4 Emulator Project
// SPDX-License-Identifier: GPL-2.0-or-later

#include <chrono>
#include "window.h"

namespace Frontend {

Window::Window(s32 width_, s32 height_, Input::GameControllers* controllers_)
    : width{width_}, height{height_}, controllers{*controllers_} {}

Window::~Window() {
    is_open = false;
    if (poll_thread.joinable()) {
        poll_thread.join();
    }
}

void Window::WaitEvent() {
    std::this_thread::sleep_for(std::chrono::milliseconds(16));
}

void Window::InitTimers() {
    poll_thread = std::thread([this] {
        while (is_open) {
            for (int i = 0; i < 4; ++i) {
                controllers[i]->PollState();
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(4));
        }
    });
}

} // namespace Frontend
