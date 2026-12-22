#include <zlib.h>

#include <algorithm>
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
#include "audio_core/sink/frontend_sink.h"
#include "core/hle/service/filesystem/filesystem.h"
#include "common/nvnflinger/hwc_layer.h"
#include "hid_core/frontend/emulated_controller.h"
#include "hid_core/hid_core.h"
#include "input_common/drivers/virtual_gamepad.h"
#include "input_common/main.h"
#include "video_core/gpu.h"
#include "video_core/renderer_vulkan/renderer_vulkan.h"
#include "video_core/vulkan_common/vulkan_external.h"
#include "video_core/renderer_base.h"
#include "video_core/rasterizer_interface.h"

#undef Success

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

constexpr u32 BaseWidth = 1920;
constexpr u32 BaseHeight = 1080;

u32 option_scale = 1;
u32 option_anisotropy = 1;
u32 FrameWidth = BaseWidth;
u32 FrameHeight = BaseHeight;

class HeadlessWindow final : public Core::Frontend::EmuWindow {
public:
    HeadlessWindow() {
        window_info.type = Core::Frontend::WindowSystemType::Headless;
        UpdateCurrentFramebufferLayout(FrameWidth, FrameHeight);
    }

    bool IsShown() const override {
        return true;
    }

    std::unique_ptr<Core::Frontend::GraphicsContext> CreateSharedContext() const override {
        return std::make_unique<Core::Frontend::GraphicsContext>();
    }
};

struct Session {
    Core::System system;
    InputCommon::InputSubsystem input;
    std::unique_ptr<HeadlessWindow> window;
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


const char* const SaveRoots[] = {"user/save", "system/save"};

fs::path nand_directory() {
    return frontend_directory() / "cache" / "nintendo-switch" / "nand";
}

std::vector<uint8_t> save_packed;
uint64_t save_signature = 0;
bool save_signature_known = false;
std::chrono::steady_clock::time_point save_checked{};

uint64_t save_scan(std::vector<std::pair<fs::path, fs::path>>* files) {
    uint64_t signature = 1469598103934665603ull;
    const auto mix = [&](uint64_t value) {
        signature = (signature ^ value) * 1099511628211ull;
    };
    std::error_code error;
    for (const char* root : SaveRoots) {
        const fs::path base = nand_directory() / root;
        if (!fs::exists(base, error)) {
            continue;
        }
        for (fs::recursive_directory_iterator it(base, error), end; !error && it != end;
             it.increment(error)) {
            if (!it->is_regular_file(error)) {
                continue;
            }
            const fs::path relative = fs::relative(it->path(), nand_directory(), error);
            mix(std::hash<std::string>{}(relative.string()));
            mix(static_cast<uint64_t>(it->file_size(error)));
            mix(static_cast<uint64_t>(it->last_write_time(error).time_since_epoch().count()));
            if (files != nullptr) {
                files->emplace_back(it->path(), relative);
            }
        }
    }
    return signature;
}

template <typename T>
void put(std::vector<uint8_t>& out, T value) {
    const auto* bytes = reinterpret_cast<const uint8_t*>(&value);
    out.insert(out.end(), bytes, bytes + sizeof(T));
}

void save_pack() {
    std::vector<std::pair<fs::path, fs::path>> files;
    save_signature = save_scan(&files);
    save_packed.clear();
    for (const auto& [full, relative] : files) {
        std::ifstream input(full, std::ios::binary);
        const std::string name = relative.string();
        const std::vector<char> data((std::istreambuf_iterator<char>(input)),
                                     std::istreambuf_iterator<char>());
        put<uint32_t>(save_packed, static_cast<uint32_t>(name.size()));
        save_packed.insert(save_packed.end(), name.begin(), name.end());
        put<uint64_t>(save_packed, static_cast<uint64_t>(data.size()));
        save_packed.insert(save_packed.end(), data.begin(), data.end());
    }
}

void save_unpack(const uint8_t* data, size_t size) {
    std::error_code error;
    for (const char* root : SaveRoots) {
        fs::remove_all(nand_directory() / root, error);
    }
    size_t at = 0;
    while (at + sizeof(uint32_t) <= size) {
        uint32_t name_size = 0;
        std::memcpy(&name_size, data + at, sizeof(name_size));
        at += sizeof(name_size);
        if (at + name_size + sizeof(uint64_t) > size) {
            break;
        }
        const std::string name(reinterpret_cast<const char*>(data + at), name_size);
        at += name_size;
        uint64_t file_size = 0;
        std::memcpy(&file_size, data + at, sizeof(file_size));
        at += sizeof(file_size);
        if (at + file_size > size || name.find("..") != std::string::npos) {
            break;
        }
        const fs::path target = nand_directory() / name;
        fs::create_directories(target.parent_path(), error);
        std::ofstream output(target, std::ios::binary);
        output.write(reinterpret_cast<const char*>(data + at), static_cast<std::streamsize>(file_size));
        at += file_size;
    }
    save_pack();
    save_signature_known = true;
}

std::vector<uint8_t> system_keys;

fs::path prepare_files() {
    const fs::path base = frontend_directory();
    const fs::path system_directory = base / "system" / "nintendo-switch";
    const fs::path application = base / "cache" / "nintendo-switch";
    fs::create_directories(application / "keys");
    std::error_code error;
    if (!system_keys.empty()) {
        std::ofstream keys(application / "keys" / "prod.keys", std::ios::binary);
        keys.write(reinterpret_cast<const char*>(system_keys.data()),
                   static_cast<std::streamsize>(system_keys.size()));
    }
    for (const char* name : {"title.keys"}) {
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

constexpr std::size_t kPlayers = 8;
std::size_t player_count = 1;

void configure_player(std::size_t index) {
    using Virtual = InputCommon::VirtualGamepad::VirtualButton;
    auto& player = Settings::values.players.GetValue()[index];
    player.connected = index < player_count;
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
        player.buttons[native] = "engine:virtual_gamepad,port:" + std::to_string(index) +
                                 ",button:" + std::to_string(static_cast<int>(virtual_button));
    }
    const std::string pad = "engine:virtual_gamepad,port:" + std::to_string(index);
    player.analogs[Settings::NativeAnalog::LStick] = pad + ",axis_x:0,axis_y:1";
    player.analogs[Settings::NativeAnalog::RStick] = pad + ",axis_x:2,axis_y:3";
}


const uint8_t* memory_content = nullptr;
size_t memory_size = 0;

class MemoryFile final : public FileSys::VfsFile {
public:
    std::string GetName() const override {
        return "game.nsp";
    }
    std::size_t GetSize() const override {
        return memory_size;
    }
    bool Resize(std::size_t) override {
        return false;
    }
    FileSys::VirtualDir GetContainingDirectory() const override {
        return nullptr;
    }
    bool IsWritable() const override {
        return false;
    }
    bool IsReadable() const override {
        return true;
    }
    std::size_t Read(u8* data, std::size_t length, std::size_t offset) const override {
        if (offset >= memory_size) {
            return 0;
        }
        const std::size_t count = std::min(length, memory_size - offset);
        std::memcpy(data, memory_content + offset, count);
        return count;
    }
    std::size_t Write(const u8*, std::size_t, std::size_t) override {
        return 0;
    }
    bool Rename(std::string_view) override {
        return false;
    }
};

class MemoryFilesystem final : public FileSys::RealVfsFilesystem {
public:
    FileSys::VirtualFile OpenFile(std::string_view path, FileSys::OpenMode perms) override {
        if (path == "memory:game.nsp") {
            return std::make_shared<MemoryFile>();
        }
        return RealVfsFilesystem::OpenFile(path, perms);
    }
};

void apply_raw_settings() {
    static constexpr Settings::ResolutionSetup scales[] = {
        Settings::ResolutionSetup::Res1X, Settings::ResolutionSetup::Res1X,
        Settings::ResolutionSetup::Res2X, Settings::ResolutionSetup::Res3X,
        Settings::ResolutionSetup::Res4X, Settings::ResolutionSetup::Res5X,
        Settings::ResolutionSetup::Res6X, Settings::ResolutionSetup::Res7X,
        Settings::ResolutionSetup::Res8X,
    };
    const u32 scale = option_scale < 1 ? 1 : (option_scale > 8 ? 8 : option_scale);
    FrameWidth = BaseWidth * scale;
    FrameHeight = BaseHeight * scale;
    Settings::values.resolution_setup = scales[scale];
    Settings::values.scaling_filter = Settings::ScalingFilter::NearestNeighbor;
    Settings::values.anti_aliasing = Settings::AntiAliasing::None;
    Settings::values.aspect_ratio = Settings::AspectRatio::R16_9;
    Settings::values.use_docked_mode = Settings::ConsoleMode::Docked;
    Settings::values.post_shader_chain = std::string();
    Settings::AnisotropyMode anisotropy = Settings::AnisotropyMode::Default;
    if (option_anisotropy >= 16) {
        anisotropy = Settings::AnisotropyMode::X16;
    } else if (option_anisotropy >= 8) {
        anisotropy = Settings::AnisotropyMode::X8;
    } else if (option_anisotropy >= 4) {
        anisotropy = Settings::AnisotropyMode::X4;
    } else if (option_anisotropy >= 2) {
        anisotropy = Settings::AnisotropyMode::X2;
    }
    Settings::values.max_anisotropy = anisotropy;
}

void set_button(std::size_t port, InputCommon::VirtualGamepad::VirtualButton button, bool value) {
    session->input.GetVirtualGamepad()->SetButtonState(port, button, value);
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
    for (std::size_t index = 0; index < kPlayers; index++) {
        configure_player(index);
    }

    apply_raw_settings();
    Settings::values.renderer_backend = Settings::RendererBackend::Vulkan;
    Settings::values.use_disk_shader_cache = false;
    Settings::values.sink_id = Settings::AudioEngine::Null;

    session->system.Initialize();
    session->system.ApplySettings();
    session->window = std::make_unique<HeadlessWindow>();

    session->system.SetContentProvider(std::make_unique<FileSys::ContentProviderUnion>());
    session->system.SetFilesystem(std::make_shared<MemoryFilesystem>());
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
    memory_content = content;
    memory_size = size;
    return eden_load("memory:game.nsp");
}

void eden_set_options(uint32_t scale, uint32_t anisotropy) {
    option_scale = scale;
    option_anisotropy = anisotropy;
}

void eden_set_input(uint32_t port, uint32_t mask) {
    if (port >= kPlayers || session == nullptr || !session->loaded) {
        return;
    }
    using Button = InputCommon::VirtualGamepad::VirtualButton;
    static constexpr Button table[16] = {
        Button::ButtonA,   Button::ButtonB,    Button::ButtonMinus,  Button::ButtonPlus,
        Button::ButtonRight, Button::ButtonLeft, Button::ButtonUp,   Button::ButtonDown,
        Button::TriggerR,  Button::TriggerL,   Button::ButtonX,      Button::ButtonY,
        Button::TriggerZL, Button::TriggerZR,  Button::StickL,       Button::StickR,
    };
    const int8_t stick_x = static_cast<int8_t>((mask >> 16) & 0xFF);
    const int8_t stick_y = static_cast<int8_t>((mask >> 24) & 0xFF);
    // The frontend also turns the left stick into D-pad bits past 50%. The game would read both
    // (a menu moves two steps), so those bits are dropped while the stick itself is pushed that way.
    if (stick_x > 63) mask &= ~(1u << 4);
    if (stick_x < -63) mask &= ~(1u << 5);
    if (stick_y > 63) mask &= ~(1u << 6);
    if (stick_y < -63) mask &= ~(1u << 7);
    for (uint32_t i = 0; i < 16; i++) {
        set_button(port, table[i], ((mask >> i) & 1) != 0);
    }
    const float x = stick_x / 127.0f;
    const float y = stick_y / 127.0f;
    session->input.GetVirtualGamepad()->SetStickPosition(
        port, InputCommon::VirtualGamepad::VirtualStick::Left, x, y);
}

void eden_set_players(uint32_t count) {
    player_count = std::clamp<std::size_t>(count, 1, kPlayers);
    if (session == nullptr || !session->loaded) {
        return;
    }
    for (std::size_t index = 0; index < kPlayers; index++) {
        const bool connected = index < player_count;
        Settings::values.players.GetValue()[index].connected = connected;
        auto* controller = session->system.HIDCore().GetEmulatedControllerByIndex(index);
        if (connected) {
            controller->Connect();
        } else {
            controller->Disconnect();
        }
    }
}

void eden_set_stick_right(uint32_t port, uint32_t stick) {
    if (port >= kPlayers || session == nullptr || !session->loaded) {
        return;
    }
    const float x = static_cast<int8_t>(stick & 0xFF) / 127.0f;
    const float y = static_cast<int8_t>((stick >> 8) & 0xFF) / 127.0f;
    session->input.GetVirtualGamepad()->SetStickPosition(
        port, InputCommon::VirtualGamepad::VirtualStick::Right, x, y);
}

// The guest and the GPU run on their own threads: nothing to do per frame
void eden_run_frame() {}

void eden_get_vulkan_needs(void* instance, void* physical_device, void* get_instance_proc_addr, Needs* needs) {
    static std::vector<const char*> extensions;
    const void* features = nullptr;
    Vulkan::PrepareNeeds(static_cast<VkInstance>(instance), static_cast<VkPhysicalDevice>(physical_device),
                         reinterpret_cast<PFN_vkGetInstanceProcAddr>(get_instance_proc_addr), extensions, features);
    needs->extensions = extensions.data();
    needs->extensions_count = static_cast<uint32_t>(extensions.size());
    needs->features = features;
}

void eden_set_vulkan(const Context* context) {
    Vulkan::ReleaseNeeds();
    Vulkan::External& external = Vulkan::GetExternal();
    external.device = static_cast<VkDevice>(context->device);
    external.queue = static_cast<VkQueue>(context->queue_secondary);
    external.family = context->queue_family;
}

void eden_get_vulkan_frame(VulkanFrame* frame) {
    *frame = {};
    if (session == nullptr || !session->loaded) {
        return;
    }
    Vulkan::PublishedFrame published;
    auto& renderer = static_cast<Vulkan::RendererVulkan&>(session->system.Renderer());
    if (!renderer.GetPublishedFrame(published)) {
        return;
    }
    frame->image = reinterpret_cast<void*>(published.image);
    frame->view = reinterpret_cast<void*>(published.view);
    frame->format = static_cast<uint32_t>(published.format);
    frame->width = published.width;
    frame->height = published.height;
}

const int16_t* eden_get_audio(uint32_t* frames) {
    static std::vector<int16_t> samples;
    static double debt = 0.0;
    *frames = 0;
    if (session == nullptr || !session->loaded) {
        return nullptr;
    }
    debt += 48000.0 / 60.0;
    const uint32_t want = static_cast<uint32_t>(debt);
    debt -= want;
    samples.resize(static_cast<size_t>(want) * 2);
    AudioCore::Sink::FrontendSinkPull(samples.data(), want);
    *frames = want;
    return samples.data();
}

void eden_set_system(const uint8_t* data, size_t size) {
    system_keys.assign(data, data + size);
}

void eden_set_save(const uint8_t* data, size_t size) {
    save_unpack(data, size);
}

const uint8_t* eden_get_save(size_t* size, bool* changed) {
    *size = 0;
    *changed = false;
    const auto now = std::chrono::steady_clock::now();
    if (save_signature_known && now - save_checked < std::chrono::seconds(1)) {
        *size = save_packed.size();
        return save_packed.empty() ? nullptr : save_packed.data();
    }
    save_checked = now;
    const uint64_t current = save_scan(nullptr);
    if (!save_signature_known) {
        save_pack();
        save_signature_known = true;
    } else if (current != save_signature) {
        save_pack();
        *changed = true;
    }
    *size = save_packed.size();
    return save_packed.empty() ? nullptr : save_packed.data();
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
