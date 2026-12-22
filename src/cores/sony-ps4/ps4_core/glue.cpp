// Glue between the frontend's Core API (core.zig) and shadPS4.
// The game runs on its own threads; the frontend only receives the newest finished frame.

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <memory>
#include <thread>
#include <vector>

#include "common/key_manager.h"
#include "common/logging/log.h"
#include "common/singleton.h"
#include "core/emulator_settings.h"
#include "core/file_format/psf.h"
#include "save_tar.h"
#include "core/file_sys/backends/tar_fs.h"
#include "core/libraries/audio/audioout_backend.h"
#include "core/user_settings.h"
#include "core/libraries/pad/pad.h"
#include "emulator.h"
#include "input/controller.h"
#include "video_core/renderer_vulkan/vk_instance.h"
#include "video_core/renderer_vulkan/vk_presenter.h"

std::unique_ptr<Vulkan::Instance> g_instance;
std::atomic<uint32_t> g_anisotropy_option{0};
extern std::unique_ptr<Vulkan::Presenter> presenter;

namespace {

struct Needs {
    const char* const* extensions;
    uint32_t extensions_count;
    const void* features;
};

struct Context {
    void* instance;
    void* physical_device;
    void* device;
    void* queue;
    uint32_t queue_family;
    uint32_t features;
    void* get_instance_proc_addr;
    void* queue_secondary;
};

struct VulkanFrame {
    void* image;
    void* view;
    uint32_t format;
    uint32_t width;
    uint32_t height;
};

std::thread g_emulator_thread;

} // namespace

extern "C" {

void ps4_get_vulkan_needs(void* instance, void* physical_device, void* get_instance_proc_addr,
                          Needs* needs) {
    g_instance = std::make_unique<Vulkan::Instance>(
        vk::Instance{static_cast<VkInstance>(instance)},
        vk::PhysicalDevice{static_cast<VkPhysicalDevice>(physical_device)},
        reinterpret_cast<PFN_vkGetInstanceProcAddr>(get_instance_proc_addr));
    needs->extensions = g_instance->GetNeededExtensions().data();
    needs->extensions_count = static_cast<uint32_t>(g_instance->GetNeededExtensions().size());
    needs->features = g_instance->GetNeededFeatures();
}

void ps4_set_vulkan(const Context* context) {
    // The core's own threads use the second queue, the first is the frontend's
    g_instance->SetDevice(vk::Device{static_cast<VkDevice>(context->device)},
                          vk::Queue{static_cast<VkQueue>(context->queue_secondary)},
                          context->queue_family);
}

static std::string g_serial;
static std::vector<u8> g_save;
static u64 g_save_hash = 0;

static u64 Hash(const std::vector<u8>& data) {
    u64 hash = 1469598103934665603ULL;
    for (const u8 byte : data) {
        hash = (hash ^ byte) * 1099511628211ULL;
    }
    return hash;
}

bool ps4_load(const uint8_t* content, size_t size, const uint8_t* save, size_t save_size) {
    // The game is the .tar the frontend mapped: /app0 reads it from memory
    Core::FileSys::SetMemoryGame(content, size);
    // The save is the saved folders of this game: its title id comes from the game's param.sfo
    Core::FileSys::TarBackend game(content, size);
    PSF psf;
    if (const auto sfo = game.ReadFile("sce_sys/param.sfo"); sfo && psf.Open(*sfo)) {
        if (const auto id = psf.GetString("TITLE_ID")) {
            g_serial = std::string(*id);
        }
    }
    Common::Log::Setup("shadps4.log");
    KeyManager::GetInstance()->LoadFromFile();
    EmulatorSettings.Load();
    UserSettings.Load();
    if (!g_serial.empty()) {
        if (save != nullptr && save_size > 0) {
            Ps4SaveRestore(save, save_size, g_serial);
        }
        g_save_hash = Hash(Ps4SavePack(g_serial));
    }

    auto* emulator = Common::Singleton<Core::Emulator>::Instance();
    emulator->executableName = "frontend";
    g_emulator_thread = std::thread([emulator, path = std::filesystem::path{Core::FileSys::MemoryGameName} / "eboot.bin"] {
        emulator->Run(path, {}, std::nullopt, {}, {}, false);
    });
    return true;
}

// The resolution scale is ignored: the guest renders at the size it chooses and the upstream has no upscaling
void ps4_set_options(uint32_t, uint32_t anisotropy) {
    g_anisotropy_option.store(anisotropy, std::memory_order_relaxed);
}
namespace {

using Libraries::Pad::OrbisPadButtonDataOffset;

constexpr uint32_t MAX_PORTS = 4;

// The frontend's button mask, bit by bit (see "Core API" of INFRASTRUCTURE.md)
constexpr OrbisPadButtonDataOffset BUTTONS[16] = {
    OrbisPadButtonDataOffset::Circle,  OrbisPadButtonDataOffset::Cross,
    OrbisPadButtonDataOffset::TouchPad, OrbisPadButtonDataOffset::Options,
    OrbisPadButtonDataOffset::Right,   OrbisPadButtonDataOffset::Left,
    OrbisPadButtonDataOffset::Up,      OrbisPadButtonDataOffset::Down,
    OrbisPadButtonDataOffset::R1,      OrbisPadButtonDataOffset::L1,
    OrbisPadButtonDataOffset::Triangle, OrbisPadButtonDataOffset::Square,
    OrbisPadButtonDataOffset::L2,      OrbisPadButtonDataOffset::R2,
    OrbisPadButtonDataOffset::L3,      OrbisPadButtonDataOffset::R3,
};

uint32_t g_buttons[MAX_PORTS];
bool g_connected[MAX_PORTS];

Input::GameController* Controller(uint32_t port) {
    auto* controller = (*Common::Singleton<Input::GameControllers>::Instance())[port];
    if (!g_connected[port]) {
        controller->ConnectController();
        g_connected[port] = true;
    }
    return controller;
}

// Signed 8-bit, right and up positive, to the pad's 0 to 255 with 128 at the center
int StickX(uint32_t value) {
    return std::clamp(128 + static_cast<int8_t>(value & 0xff), 0, 255);
}

int StickY(uint32_t value) {
    return std::clamp(128 - static_cast<int8_t>(value & 0xff), 0, 255);
}

} // namespace

uint32_t g_players = 1;

void ConnectPlayers() {
    auto& controllers = *Common::Singleton<Input::GameControllers>::Instance();
    for (uint32_t port = 1; port < MAX_PORTS; port++) {
        auto* user = UserManagement.GetUserByPlayerIndex(port + 1);
        if (user == nullptr) {
            continue;
        }
        if (port < g_players && !g_connected[port]) {
            auto* controller = controllers[port];
            controller->user_id = user->user_id;
            controller->ConnectController();
            UserManagement.LoginUser(user, port + 1);
            g_connected[port] = true;
        } else if (port >= g_players && g_connected[port]) {
            controllers[port]->DisconnectController();
            UserManagement.LogoutUser(user);
            g_connected[port] = false;
            g_buttons[port] = 0;
        }
    }
}

// The frontend sends input from the first frame, before the emulator has started its clock and
// its controllers: the guest loading its libraries (the presenter exists) is the sign it is ready
void ps4_set_input(uint32_t port, uint32_t buttons) {
    if (port >= MAX_PORTS || port >= g_players || !presenter) {
        return;
    }
    ConnectPlayers();
    auto* controller = Controller(port);
    const uint32_t changed = (buttons ^ g_buttons[port]) & 0xffff;
    for (uint32_t bit = 0; bit < 16; bit++) {
        if (changed & (1u << bit)) {
            controller->Button(BUTTONS[bit], (buttons >> bit) & 1);
        }
    }
    if (changed & (1u << 12)) {
        controller->Axis(Input::Axis::TriggerLeft, (buttons & (1u << 12)) ? 255 : 0, false);
    }
    if (changed & (1u << 13)) {
        controller->Axis(Input::Axis::TriggerRight, (buttons & (1u << 13)) ? 255 : 0, false);
    }
    if ((buttons ^ g_buttons[port]) >> 16) {
        controller->Axis(Input::Axis::LeftX, StickX(buttons >> 16), false);
        controller->Axis(Input::Axis::LeftY, StickY(buttons >> 24), false);
    }
    g_buttons[port] = buttons;
}

void ps4_set_players(uint32_t count) {
    g_players = std::clamp(count, 1u, MAX_PORTS);
    if (presenter) {
        ConnectPlayers();
    }
}

void ps4_set_stick_right(uint32_t port, uint32_t stick) {
    if (port >= MAX_PORTS || port >= g_players || !presenter) {
        return;
    }
    auto* controller = Controller(port);
    controller->Axis(Input::Axis::RightX, StickX(stick), false);
    controller->Axis(Input::Axis::RightY, StickY(stick >> 8), false);
}
void ps4_run_frame() {}

void ps4_get_vulkan_frame(VulkanFrame* frame) {
    Vulkan::Frame* published = presenter ? presenter->GetPublishedFrame() : nullptr;
    if (published == nullptr) {
        *frame = {};
        return;
    }
    frame->image = reinterpret_cast<void*>(static_cast<VkImage>(published->image));
    frame->view = reinterpret_cast<void*>(static_cast<VkImageView>(published->image_view));
    frame->format = static_cast<uint32_t>(vk::Format::eR8G8B8A8Unorm);
    frame->width = published->width;
    frame->height = published->height;
}

const int16_t* ps4_get_audio(uint32_t* frames) {
    static std::vector<int16_t> samples(4800 * 2);
    *frames = static_cast<uint32_t>(Libraries::AudioOut::ReadFrontendAudio(samples.data(), 4800));
    return samples.data();
}

const uint8_t* ps4_get_save(size_t* size, bool* changed) {
    *size = 0;
    *changed = false;
    if (g_serial.empty()) {
        return nullptr;
    }
    // the frontend asks every frame: look at the folders every 2 seconds
    static auto last = std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    if (now - last < std::chrono::seconds(2)) {
        if (g_save.size() <= 1024) {
            return nullptr;
        }
        *size = g_save.size();
        return g_save.data();
    }
    last = now;
    g_save = Ps4SavePack(g_serial);
    if (g_save.size() <= 1024) {
        return nullptr;
    }
    const u64 hash = Hash(g_save);
    *changed = hash != g_save_hash;
    g_save_hash = hash;
    *size = g_save.size();
    return g_save.data();
}

// The guest runs native threads on the game's bytes and the frontend's device: the frontend unmaps both right after this
// call, so the process ends here like the upstream's quit (Emulator::Shutdown runs from at_quick_exit)
void ps4_unload() {
    std::quick_exit(0);
}
}
