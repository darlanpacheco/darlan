// SPDX-FileCopyrightText: Copyright 2026 shadPS4 Emulator Project
// SPDX-License-Identifier: GPL-2.0-or-later

#include <array>
#include <chrono>
#include <imgui.h>
#include "common/singleton.h"
#include "core/debug_state.h"
#include "core/emulator_settings.h"
#include "imgui_impl_frontend.h"
#include "input/controller.h"

namespace ImGui::Platform {

namespace {

using Clock = std::chrono::steady_clock;
using Buttons = Libraries::Pad::OrbisPadButtonDataOffset;

struct Data {
    Clock::time_point time{};
    Clock::time_point non_reused_time{};
    std::array<float, 60> seconds_per_frame{};
    int seconds_per_frame_index{};
    float seconds_per_frame_sum{};
};

Data* data = nullptr;

bool Held(Buttons state, Buttons button) {
    return (state & button) != Buttons::None;
}

void AnalogKey(ImGuiIO& io, ImGuiKey key, int axis, int center, int dead_zone, int sign) {
    // axes are 0-255 with 128 at rest
    const float value = static_cast<float>((axis - center) * sign - dead_zone);
    const float amount = value <= 0.0f ? 0.0f : value > 127.0f - dead_zone ? 1.0f : value / (127.0f - dead_zone);
    io.AddKeyAnalogEvent(key, amount > 0.1f, amount);
}

void UpdatePad() {
    ImGuiIO& io = ImGui::GetIO();
    if ((io.ConfigFlags & ImGuiConfigFlags_NavEnableGamepad) == 0) {
        return;
    }
    auto& controllers = *Common::Singleton<Input::GameControllers>::Instance();
    const auto state = controllers[0]->ReadState();
    io.BackendFlags |= ImGuiBackendFlags_HasGamepad;

    const bool circle_enter = EmulatorSettings.IsCircleEnter();
    const Buttons enter = circle_enter ? Buttons::Circle : Buttons::Cross;
    const Buttons back = circle_enter ? Buttons::Cross : Buttons::Circle;
    const Buttons b = state.buttonsState;

    io.AddKeyEvent(ImGuiKey_GamepadStart, Held(b, Buttons::Options));
    io.AddKeyEvent(ImGuiKey_GamepadBack, Held(b, Buttons::TouchPad));
    io.AddKeyEvent(ImGuiKey_GamepadFaceRight, Held(b, back));
    io.AddKeyEvent(ImGuiKey_GamepadFaceUp, Held(b, Buttons::Triangle));
    io.AddKeyEvent(ImGuiKey_GamepadFaceDown, Held(b, enter));
    io.AddKeyEvent(ImGuiKey_GamepadDpadLeft, Held(b, Buttons::Left));
    io.AddKeyEvent(ImGuiKey_GamepadDpadRight, Held(b, Buttons::Right));
    io.AddKeyEvent(ImGuiKey_GamepadDpadUp, Held(b, Buttons::Up));
    io.AddKeyEvent(ImGuiKey_GamepadDpadDown, Held(b, Buttons::Down));
    io.AddKeyEvent(ImGuiKey_GamepadL1, Held(b, Buttons::L1));
    io.AddKeyEvent(ImGuiKey_GamepadR1, Held(b, Buttons::R1));
    io.AddKeyAnalogEvent(ImGuiKey_GamepadL2, Held(b, Buttons::L2),
                         state.axes[static_cast<int>(Input::Axis::TriggerLeft)] / 255.0f);
    io.AddKeyAnalogEvent(ImGuiKey_GamepadR2, Held(b, Buttons::R2),
                         state.axes[static_cast<int>(Input::Axis::TriggerRight)] / 255.0f);
    io.AddKeyEvent(ImGuiKey_GamepadL3, Held(b, Buttons::L3));
    io.AddKeyEvent(ImGuiKey_GamepadR3, Held(b, Buttons::R3));

    constexpr int dead = 20;
    const auto& axes = state.axes;
    AnalogKey(io, ImGuiKey_GamepadLStickLeft, axes[0], 128, dead, -1);
    AnalogKey(io, ImGuiKey_GamepadLStickRight, axes[0], 128, dead, 1);
    AnalogKey(io, ImGuiKey_GamepadLStickUp, axes[1], 128, dead, -1);
    AnalogKey(io, ImGuiKey_GamepadLStickDown, axes[1], 128, dead, 1);
    AnalogKey(io, ImGuiKey_GamepadRStickLeft, axes[2], 128, dead, -1);
    AnalogKey(io, ImGuiKey_GamepadRStickRight, axes[2], 128, dead, 1);
    AnalogKey(io, ImGuiKey_GamepadRStickUp, axes[3], 128, dead, -1);
    AnalogKey(io, ImGuiKey_GamepadRStickDown, axes[3], 128, dead, 1);
}

} // namespace

void Init(int width, int height) {
    ImGuiIO& io = ImGui::GetIO();
    IM_ASSERT(io.BackendPlatformUserData == nullptr && "Already initialized a platform backend!");
    data = IM_NEW(Data)();
    io.BackendPlatformUserData = data;
    io.BackendPlatformName = "imgui_impl_frontend";
    io.DisplaySize = ImVec2(static_cast<float>(width), static_cast<float>(height));
}

void Shutdown() {
    ImGuiIO& io = ImGui::GetIO();
    io.BackendPlatformName = nullptr;
    io.BackendPlatformUserData = nullptr;
    io.BackendFlags &= ~ImGuiBackendFlags_HasGamepad;
    IM_DELETE(data);
    data = nullptr;
}

void NewFrame(bool is_reusing) {
    IM_ASSERT(data != nullptr && "No platform backend to shutdown, or already shutdown?");
    ImGuiIO& io = ImGui::GetIO();

    const auto now = Clock::now();
    io.DeltaTime = data->time.time_since_epoch().count() > 0
                       ? std::max(std::chrono::duration<float>(now - data->time).count(), 1e-6f)
                       : 1.0f / 60.0f;
    data->time = now;

    if (!is_reusing) {
        const float delta = data->non_reused_time.time_since_epoch().count() > 0
                                ? std::max(std::chrono::duration<float>(
                                               now - data->non_reused_time).count(), 1e-6f)
                                : 1.0f / 60.0f;
        data->non_reused_time = now;
        DebugState.FrameDeltaTime = delta;
        float& slot = data->seconds_per_frame[data->seconds_per_frame_index];
        data->seconds_per_frame_sum += delta - slot;
        slot = delta;
        data->seconds_per_frame_index =
            (data->seconds_per_frame_index + 1) % static_cast<int>(data->seconds_per_frame.size());
        DebugState.Framerate =
            data->seconds_per_frame_sum > 0.0f
                ? 1.0f / (data->seconds_per_frame_sum / data->seconds_per_frame.size())
                : FLT_MAX;
    }

    UpdatePad();
}

void OnResize(int width, int height) {
    ImGui::GetIO().DisplaySize = ImVec2(static_cast<float>(width), static_cast<float>(height));
}

} // namespace ImGui::Platform
