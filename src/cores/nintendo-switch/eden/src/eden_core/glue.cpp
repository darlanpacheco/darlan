#include <zlib.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include <SDL3/SDL.h>
#include <SDL3/SDL_properties.h>

#include "common/fs/path_util.h"
#include "common/frontend/emu_window.h"
#include "common/frontend/framebuffer_layout.h"
#include "common/logging.h"
#include "common/settings.h"
#include "core/core.h"
#include "core/cpu_manager.h"
#include "core/file_sys/content_archive.h"
#include "core/file_sys/registered_cache.h"
#include "core/file_sys/vfs/vfs_real.h"
#include "common/frontend/graphics_context.h"
#include "core/hle/service/am/applet_manager.h"
#include "core/hle/service/filesystem/filesystem.h"
#include "common/nvnflinger/hwc_layer.h"
#include "hid_core/frontend/emulated_controller.h"
#include "hid_core/hid_core.h"
#include "input_common/drivers/virtual_gamepad.h"
#include "input_common/main.h"
#include "video_core/gpu.h"
#include "video_core/renderer_base.h"
#include "video_core/rasterizer_interface.h"

namespace {

constexpr u32 FrameWidth = 1280;
constexpr u32 FrameHeight = 720;

class HeadlessWindow final : public Core::Frontend::EmuWindow {
public:
    HeadlessWindow() {
        SDL_Init(SDL_INIT_VIDEO);
        sdl_window = SDL_CreateWindow("eden", FrameWidth, FrameHeight, SDL_WINDOW_HIDDEN);
        const SDL_PropertiesID props = SDL_GetWindowProperties(sdl_window);
        if (void* wl_display =
                SDL_GetPointerProperty(props, SDL_PROP_WINDOW_WAYLAND_DISPLAY_POINTER, nullptr)) {
            window_info.type = Core::Frontend::WindowSystemType::Wayland;
            window_info.display_connection = wl_display;
            window_info.render_surface =
                SDL_GetPointerProperty(props, SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER, nullptr);
        } else if (void* x11_display = SDL_GetPointerProperty(
                       props, SDL_PROP_WINDOW_X11_DISPLAY_POINTER, nullptr)) {
            window_info.type = Core::Frontend::WindowSystemType::X11;
            window_info.display_connection = x11_display;
            window_info.render_surface = reinterpret_cast<void*>(
                static_cast<uintptr_t>(SDL_GetNumberProperty(props, SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0)));
        }
        UpdateCurrentFramebufferLayout(FrameWidth, FrameHeight);
    }

    ~HeadlessWindow() override = default;

    bool IsShown() const override {
        return true;
    }

    std::unique_ptr<Core::Frontend::GraphicsContext> CreateSharedContext() const override {
        return std::make_unique<Core::Frontend::GraphicsContext>();
    }

private:
    SDL_Window* sdl_window{};
};

struct Session {
    Core::System system;
    InputCommon::InputSubsystem input;
    std::unique_ptr<HeadlessWindow> window;
    std::vector<u32> frame_a;
    std::vector<u32> frame_b;
    std::vector<u32> shown;
    std::atomic<bool> pending{false};
    std::atomic<bool> ready{false};
    bool loaded{false};
    std::string game_path;
};

Session* session = nullptr;


namespace fs = std::filesystem;

fs::path frontend_directory() {
    const char* home = std::getenv("HOME");
    return fs::path(home != nullptr ? home : ".") / ".config" / "frontend";
}

u32 read_u16(const unsigned char* p) {
    return p[0] | (p[1] << 8);
}

u32 read_u32(const unsigned char* p) {
    return p[0] | (p[1] << 8) | (p[2] << 16) | (static_cast<u32>(p[3]) << 24);
}

bool extract_zip(const fs::path& zip, const fs::path& destination) {
    std::FILE* file = std::fopen(zip.string().c_str(), "rb");
    if (file == nullptr) {
        return false;
    }
    std::fseek(file, 0, SEEK_END);
    const long size = std::ftell(file);
    const long tail_size = size < 70000 ? size : 70000;
    std::vector<unsigned char> tail(static_cast<size_t>(tail_size));
    std::fseek(file, size - tail_size, SEEK_SET);
    if (std::fread(tail.data(), 1, tail.size(), file) != tail.size()) {
        std::fclose(file);
        return false;
    }
    long end = -1;
    for (long i = tail_size - 22; i >= 0; i--) {
        if (read_u32(&tail[static_cast<size_t>(i)]) == 0x06054b50) {
            end = i;
            break;
        }
    }
    if (end < 0) {
        std::fclose(file);
        return false;
    }
    const u32 count = read_u16(&tail[static_cast<size_t>(end) + 10]);
    const u32 directory_size = read_u32(&tail[static_cast<size_t>(end) + 12]);
    const u32 directory_offset = read_u32(&tail[static_cast<size_t>(end) + 16]);
    std::vector<unsigned char> directory(directory_size);
    std::fseek(file, directory_offset, SEEK_SET);
    if (std::fread(directory.data(), 1, directory.size(), file) != directory.size()) {
        std::fclose(file);
        return false;
    }
    fs::create_directories(destination);
    size_t position = 0;
    std::vector<unsigned char> input(1 << 20);
    std::vector<unsigned char> output(1 << 20);
    for (u32 entry = 0; entry < count; entry++) {
        const unsigned char* header = &directory[position];
        const u32 method = read_u16(header + 10);
        const u32 compressed = read_u32(header + 20);
        const u32 name_size = read_u16(header + 28);
        const u32 extra_size = read_u16(header + 30);
        const u32 comment_size = read_u16(header + 32);
        const u32 local = read_u32(header + 42);
        const std::string name(reinterpret_cast<const char*>(header + 46), name_size);
        position += 46 + name_size + extra_size + comment_size;
        if (name.empty() || name.back() == '/') {
            continue;
        }
        unsigned char local_header[30];
        std::fseek(file, local, SEEK_SET);
        if (std::fread(local_header, 1, 30, file) != 30) {
            std::fclose(file);
            return false;
        }
        const long data = static_cast<long>(local) + 30 + read_u16(local_header + 26) +
                          read_u16(local_header + 28);
        std::fseek(file, data, SEEK_SET);
        std::FILE* target = std::fopen((destination / fs::path(name).filename()).string().c_str(), "wb");
        if (target == nullptr) {
            std::fclose(file);
            return false;
        }
        z_stream stream{};
        if (method == 8) {
            inflateInit2(&stream, -MAX_WBITS);
        }
        u32 remaining = compressed;
        bool finished = false;
        while (remaining > 0 && !finished) {
            const u32 chunk = remaining < input.size() ? remaining : static_cast<u32>(input.size());
            if (std::fread(input.data(), 1, chunk, file) != chunk) {
                break;
            }
            remaining -= chunk;
            if (method == 0) {
                std::fwrite(input.data(), 1, chunk, target);
                continue;
            }
            stream.next_in = input.data();
            stream.avail_in = chunk;
            while (stream.avail_in > 0 && !finished) {
                stream.next_out = output.data();
                stream.avail_out = static_cast<uInt>(output.size());
                const int status = inflate(&stream, Z_NO_FLUSH);
                std::fwrite(output.data(), 1, output.size() - stream.avail_out, target);
                finished = status == Z_STREAM_END || status < 0;
            }
        }
        if (method == 8) {
            inflateEnd(&stream);
        }
        std::fclose(target);
    }
    std::fclose(file);
    return true;
}

fs::path prepare_files() {
    const fs::path base = frontend_directory();
    const fs::path system_directory = base / "system" / "nintendo-switch";
    const fs::path application = base / "cache" / "nintendo-switch";
    fs::create_directories(application / "keys");
    std::error_code error;
    for (const char* name : {"prod.keys", "title.keys"}) {
        if (fs::exists(system_directory / name)) {
            fs::copy_file(system_directory / name, application / "keys" / name,
                          fs::copy_options::overwrite_existing, error);
        }
    }
    fs::path firmware;
    if (fs::exists(system_directory)) {
        for (const auto& item : fs::directory_iterator(system_directory)) {
            const std::string name = item.path().filename().string();
            if (name.rfind("Firmware", 0) == 0 && item.path().extension() == ".zip") {
                firmware = item.path();
            }
        }
    }
    if (!firmware.empty()) {
        const fs::path registered = application / "nand" / "system" / "Contents" / "registered";
        const fs::path marker = application / "firmware.txt";
        const std::string stamp =
            firmware.filename().string() + " " + std::to_string(fs::file_size(firmware));
        std::string current;
        {
            std::ifstream stored(marker);
            std::getline(stored, current);
        }
        if (current != stamp) {
            fs::remove_all(registered, error);
            if (extract_zip(firmware, registered)) {
                std::ofstream(marker) << stamp;
            }
        }
    }
    return application;
}

void configure_controller() {
    using Virtual = InputCommon::VirtualGamepad::VirtualButton;
    auto& player = Settings::values.players.GetValue()[0];
    player.connected = true;
    player.controller_type = Settings::ControllerType::ProController;
    const std::pair<int, Virtual> buttons[] = {
        {Settings::NativeButton::A, Virtual::ButtonA},
        {Settings::NativeButton::B, Virtual::ButtonB},
        {Settings::NativeButton::X, Virtual::ButtonX},
        {Settings::NativeButton::Y, Virtual::ButtonY},
        {Settings::NativeButton::LStick, Virtual::StickL},
        {Settings::NativeButton::RStick, Virtual::StickR},
        {Settings::NativeButton::L, Virtual::TriggerL},
        {Settings::NativeButton::R, Virtual::TriggerR},
        {Settings::NativeButton::ZL, Virtual::TriggerZL},
        {Settings::NativeButton::ZR, Virtual::TriggerZR},
        {Settings::NativeButton::Plus, Virtual::ButtonPlus},
        {Settings::NativeButton::Minus, Virtual::ButtonMinus},
        {Settings::NativeButton::DLeft, Virtual::ButtonLeft},
        {Settings::NativeButton::DUp, Virtual::ButtonUp},
        {Settings::NativeButton::DRight, Virtual::ButtonRight},
        {Settings::NativeButton::DDown, Virtual::ButtonDown},
    };
    for (const auto& [native, virtual_button] : buttons) {
        player.buttons[native] = "engine:virtual_gamepad,port:0,button:" +
                                 std::to_string(static_cast<int>(virtual_button));
    }
    player.analogs[Settings::NativeAnalog::LStick] =
        "engine:virtual_gamepad,port:0,axis_x:0,axis_y:1";
    player.analogs[Settings::NativeAnalog::RStick] =
        "engine:virtual_gamepad,port:0,axis_x:2,axis_y:3";
}

void request_frame() {
    if (session->pending.exchange(true)) {
        return;
    }
    auto& target = session->frame_a;
    target.resize(FrameWidth * FrameHeight);
    session->ready = false;
    session->system.Renderer().RequestScreenshot(
        target.data(),
        [](bool) {
            session->ready = true;
            session->pending = false;
        },
        Layout::DefaultFrameLayout(FrameWidth, FrameHeight),
        Service::Nvnflinger::LayerStackId::Default);
}

void set_button(InputCommon::VirtualGamepad::VirtualButton button, bool value) {
    session->input.GetVirtualGamepad()->SetButtonState(0, button, value);
}

} // namespace

extern "C" {

bool eden_load(const char* game_path) {
    if (session != nullptr) {
        return false;
    }
    setenv("DISABLE_MANGOHUD", "1", 1);
    setenv("VK_LOADER_LAYERS_DISABLE", "~implicit~", 1);
    Common::FS::SetAppDirectory(prepare_files().string());
    session = new Session();
    Common::Log::Initialize();
    Common::Log::SetColorConsoleBackendEnabled(true);
    Common::Log::Start();
    session->input.Initialize();
    configure_controller();

    Settings::values.renderer_backend = Settings::RendererBackend::Vulkan;
    Settings::values.use_disk_shader_cache = false;
    Settings::values.sink_id = Settings::AudioEngine::Null;

    session->system.Initialize();
    session->system.ApplySettings();
    session->window = std::make_unique<HeadlessWindow>();

    session->system.SetContentProvider(std::make_unique<FileSys::ContentProviderUnion>());
    session->system.SetFilesystem(std::make_shared<FileSys::RealVfsFilesystem>());
    session->system.GetFileSystemController().CreateFactories(*session->system.GetFilesystem());
    session->system.GetUserChannel().clear();
    session->system.HIDCore().ReloadInputDevices();

    Service::AM::FrontendAppletParameters parameters{
        .applet_id = Service::AM::AppletId::Application,
    };
    const auto result = session->system.Load(*session->window, game_path, parameters);
    if (result != Core::SystemResultStatus::Success) {
        std::fprintf(stderr, "eden load result %u\n", static_cast<unsigned>(result));
        return false;
    }

    session->system.GPU().Start();
    session->system.GetCpuManager().OnGpuReady();
    session->system.RegisterExitCallback([] {});
    void(session->system.Run());
    session->loaded = true;
    return true;
}

bool eden_load_memory(const uint8_t* content, size_t size) {
    const fs::path path = frontend_directory() / "cache" / "nintendo-switch" / "game.nsp";
    fs::create_directories(path.parent_path());
    u64 stamp = size;
    const size_t step = size / 4096 + 1;
    for (size_t i = 0; i < size; i += step) {
        stamp = stamp * 1099511628211ULL + content[i];
    }
    const fs::path marker = path.parent_path() / "game.txt";
    std::string current;
    {
        std::ifstream stored(marker);
        std::getline(stored, current);
    }
    const std::string wanted = std::to_string(stamp);
    if (current != wanted || !fs::exists(path) || fs::file_size(path) != size) {
        std::FILE* file = std::fopen(path.string().c_str(), "wb");
        if (file == nullptr) {
            return false;
        }
        const bool written = std::fwrite(content, 1, size, file) == size;
        std::fclose(file);
        if (!written) {
            return false;
        }
        std::ofstream(marker) << wanted;
    }
    return eden_load(path.string().c_str());
}

void eden_set_input(uint32_t mask) {
    if (session == nullptr || !session->loaded) {
        return;
    }
    using Button = InputCommon::VirtualGamepad::VirtualButton;
    static constexpr Button table[16] = {
        Button::ButtonA,   Button::ButtonB,    Button::ButtonMinus,  Button::ButtonPlus,
        Button::ButtonRight, Button::ButtonLeft, Button::ButtonUp,   Button::ButtonDown,
        Button::TriggerR,  Button::TriggerL,   Button::ButtonX,      Button::ButtonY,
        Button::TriggerZL, Button::TriggerZR,  Button::StickL,       Button::StickR,
    };
    for (uint32_t i = 0; i < 16; i++) {
        set_button(table[i], ((mask >> i) & 1) != 0);
    }
    const float x = static_cast<int8_t>((mask >> 16) & 0xFF) / 127.0f;
    const float y = static_cast<int8_t>((mask >> 24) & 0xFF) / 127.0f;
    session->input.GetVirtualGamepad()->SetStickPosition(
        0, InputCommon::VirtualGamepad::VirtualStick::Left, x, y);
}

bool eden_run_frame() {
    if (session == nullptr || !session->loaded) {
        return false;
    }
    request_frame();
    for (int i = 0; i < 40 && !session->ready; i++) {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    if (session->ready.exchange(false)) {
        session->shown = session->frame_a;
        return true;
    }
    return false;
}

const uint32_t* eden_get_pixels(uint32_t* width, uint32_t* height) {
    *width = FrameWidth;
    *height = FrameHeight;
    return session != nullptr && !session->shown.empty() ? session->shown.data() : nullptr;
}

void eden_unload() {
    if (session == nullptr) {
        return;
    }
    session->loaded = false;
    session->system.Pause();
    session->system.ShutdownMainProcess();
    delete session;
    session = nullptr;
}

}

#define VMA_IMPLEMENTATION
#include "video_core/vulkan_common/vma.h"
