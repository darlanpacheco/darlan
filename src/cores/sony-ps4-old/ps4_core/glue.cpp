#include <array>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <memory>

#include "common/singleton.h"
#include "core/libraries/audio/audioout_backend.h"
#include "core/libraries/pad/pad.h"
#include "common/logging/log.h"
#include "core/emulator_settings.h"
#include "core/user_settings.h"
#include "common/key_manager.h"
#include "emulator.h"
#include "input/controller.h"
#include "video_core/renderer_vulkan/vk_instance.h"
#include "video_core/renderer_vulkan/vk_presenter.h"

extern std::unique_ptr<Vulkan::Presenter> presenter;

namespace {

using Libraries::Pad::OrbisPadButtonDataOffset;

struct VulkanFrame {
    void* image;
    void* view;
    uint32_t format;
    uint32_t width;
    uint32_t height;
};

constexpr uint32_t kPorts = 4;
constexpr uint32_t kAudioFrames = 800;

struct ButtonMap {
    uint32_t bit;
    OrbisPadButtonDataOffset button;
};

constexpr std::array<ButtonMap, 16> kButtons{{
    {0, OrbisPadButtonDataOffset::Circle},
    {1, OrbisPadButtonDataOffset::Cross},
    {2, OrbisPadButtonDataOffset::TouchPad},
    {3, OrbisPadButtonDataOffset::Options},
    {4, OrbisPadButtonDataOffset::Right},
    {5, OrbisPadButtonDataOffset::Left},
    {6, OrbisPadButtonDataOffset::Up},
    {7, OrbisPadButtonDataOffset::Down},
    {8, OrbisPadButtonDataOffset::R1},
    {9, OrbisPadButtonDataOffset::L1},
    {10, OrbisPadButtonDataOffset::Triangle},
    {11, OrbisPadButtonDataOffset::Square},
    {12, OrbisPadButtonDataOffset::L2},
    {13, OrbisPadButtonDataOffset::R2},
    {14, OrbisPadButtonDataOffset::L3},
    {15, OrbisPadButtonDataOffset::R3},
}};

std::array<uint32_t, kPorts> previous_buttons{};
std::array<uint32_t, kPorts> previous_left{};
std::array<uint32_t, kPorts> previous_right{};
std::array<int16_t, kAudioFrames * 2> audio_buffer{};

int AxisValue(uint32_t byte) {
    return static_cast<int>(static_cast<int8_t>(byte & 0xFF)) + 128;
}

Input::GameController& Controller(uint32_t port) {
    auto& controllers = *Common::Singleton<Input::GameControllers>::Instance();
    controllers.ConnectPort(static_cast<int>(port));
    return *controllers[port];
}

}

extern "C" {

void ps4_get_vulkan_needs(void* instance, void* physical_device, const void* get_instance_proc_addr,
                          Vulkan::DeviceNeeds* needs) {
    Vulkan::FrontendContext context{};
    context.instance = static_cast<VkInstance>(instance);
    context.physical_device = static_cast<VkPhysicalDevice>(physical_device);
    context.get_instance_proc_addr =
        reinterpret_cast<PFN_vkGetInstanceProcAddr>(const_cast<void*>(get_instance_proc_addr));
    *needs = Vulkan::GetDeviceNeeds(context);
}

void ps4_set_vulkan(const Vulkan::FrontendContext* context) {
    Vulkan::g_frontend_context = *context;
}

bool ps4_load(const uint8_t*, size_t, const uint8_t*, size_t) {
    const char* dir = std::getenv("PS4_GAME_DIR");
    if (dir == nullptr) {
        return false;
    }
    Common::Log::Setup("shadps4.log");
    KeyManager::GetInstance()->LoadFromFile();
    EmulatorSettings.Load();
    UserSettings.Load();
    Common::Singleton<Core::Emulator>::Instance()->Run(std::filesystem::path(dir));
    return true;
}

void ps4_set_options(uint32_t, uint32_t) {}

void ps4_set_input(uint32_t port, uint32_t buttons) {
    if (port >= kPorts) {
        return;
    }
    auto& controller = Controller(port);

    const uint32_t changed = (buttons ^ previous_buttons[port]) & 0xFFFF;
    for (const ButtonMap& map : kButtons) {
        if (changed & (1u << map.bit)) {
            const bool pressed = (buttons >> map.bit) & 1u;
            controller.Button(map.button, pressed);
            if (map.button == OrbisPadButtonDataOffset::L2) {
                controller.Axis(Input::Axis::TriggerLeft, pressed ? 255 : 0, false);
            } else if (map.button == OrbisPadButtonDataOffset::R2) {
                controller.Axis(Input::Axis::TriggerRight, pressed ? 255 : 0, false);
            }
        }
    }
    previous_buttons[port] = buttons;

    const uint32_t left = buttons >> 16;
    if (left != previous_left[port]) {
        controller.Axis(Input::Axis::LeftX, AxisValue(left));
        controller.Axis(Input::Axis::LeftY, AxisValue(left >> 8));
        previous_left[port] = left;
    }
}

void ps4_set_stick_right(uint32_t port, uint32_t stick) {
    if (port >= kPorts || stick == previous_right[port]) {
        return;
    }
    auto& controller = Controller(port);
    controller.Axis(Input::Axis::RightX, AxisValue(stick));
    controller.Axis(Input::Axis::RightY, AxisValue(stick >> 8));
    previous_right[port] = stick;
}

void ps4_run_frame() {
    if (presenter) {
        presenter->ReleasePublishedFrame();
    }
}

void ps4_get_vulkan_frame(VulkanFrame* frame) {
    *frame = VulkanFrame{};
    if (!presenter) {
        return;
    }
    const Vulkan::Frame* published = presenter->GetPublishedFrame();
    if (!published) {
        return;
    }
    frame->image = reinterpret_cast<void*>(static_cast<VkImage>(published->image));
    frame->view = reinterpret_cast<void*>(static_cast<VkImageView>(published->image_view));
    frame->format = static_cast<uint32_t>(VK_FORMAT_B8G8R8A8_UNORM);
    frame->width = published->width;
    frame->height = published->height;
}

const int16_t* ps4_get_audio(uint32_t* frames) {
    *frames = Libraries::AudioOut::PullFrontendAudio(audio_buffer.data(), kAudioFrames);
    return audio_buffer.data();
}

const uint8_t* ps4_get_save(size_t* size, bool* changed) {
    *size = 0;
    *changed = false;
    return nullptr;
}

void ps4_unload() {}

}
