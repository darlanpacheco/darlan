#include <sys/mman.h>
#include <unistd.h>

#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>

#include "xenia/apu/nop/nop_audio_system.h"
#include "xenia/emulator.h"
#include "xenia/xbox.h"
#include "xenia/gpu/vulkan/vulkan_graphics_system.h"
#include "xenia/hid/nop/nop_hid.h"
#include "xenia/ui/file_picker.h"
#include "xenia/ui/menu_item.h"
#include "xenia/ui/presenter.h"
#include "xenia/ui/window.h"

namespace {

std::unique_ptr<xe::Emulator> emulator;
std::vector<uint32_t> pixels;
uint32_t pixel_width = 0;
uint32_t pixel_height = 0;
int content_fd = -1;
uint32_t pad_buttons = 0;


std::string BackingPath(const uint8_t* address) {
  FILE* maps = fopen("/proc/self/maps", "r");
  if (!maps) {
    return {};
  }
  char line[4096];
  std::string found;
  uintptr_t target = reinterpret_cast<uintptr_t>(address);
  while (fgets(line, sizeof(line), maps)) {
    unsigned long low = 0;
    unsigned long high = 0;
    int offset = 0;
    if (sscanf(line, "%lx-%lx %*s %*s %*s %*s %n", &low, &high, &offset) < 2) {
      continue;
    }
    if (target >= low && target < high) {
      std::string name(line + offset);
      while (!name.empty() && (name.back() == '\n' || name.back() == ' ')) {
        name.pop_back();
      }
      if (!name.empty() && name[0] == '/') {
        found = name;
      }
      break;
    }
  }
  fclose(maps);
  return found;
}

}  // namespace

extern "C" bool xenia_load_memory(const uint8_t* content, size_t size) {
  std::string path = BackingPath(content);
  if (path.empty()) {
    content_fd = memfd_create("xenia-content", 0);
    if (content_fd < 0) {
      return false;
    }
    size_t done = 0;
    while (done < size) {
      ssize_t count = write(content_fd, content + done, size - done);
      if (count <= 0) {
        return false;
      }
      done += static_cast<size_t>(count);
    }
    path = "/proc/self/fd/" + std::to_string(content_fd);
  }

  const char* home = getenv("HOME");
  std::filesystem::path root =
      std::filesystem::path(home ? home : "/tmp") /
      ".config/frontend/cache/microsoft-360";
  std::filesystem::create_directories(root);

  emulator = std::make_unique<xe::Emulator>("", root, root / "content",
                                            root / "cache_host");
  xe::X_STATUS status = emulator->Setup(
      nullptr, nullptr, true,
      [](xe::cpu::Processor* processor) {
        return xe::apu::nop::NopAudioSystem::Create(processor);
      },
      []() -> std::unique_ptr<xe::gpu::GraphicsSystem> {
        return std::make_unique<xe::gpu::vulkan::VulkanGraphicsSystem>();
      },
      [](xe::ui::Window* window) {
        std::vector<std::unique_ptr<xe::hid::InputDriver>> drivers;
        drivers.emplace_back(xe::hid::nop::Create(window, 0));
        return drivers;
      });
  fprintf(stderr, "xenia: setup %08X\n", status);
  if (XFAILED(status)) {
    return false;
  }
  status = emulator->SetupSubsystems();
  fprintf(stderr, "xenia: subsystems %08X\n", status);
  if (XFAILED(status)) {
    return false;
  }
  emulator->MountStandardDrives();
  status = emulator->LaunchPath(path);
  fprintf(stderr, "xenia: launch %08X\n", status);
  return !XFAILED(status);
}

extern "C" void xenia_set_input(uint32_t buttons) { pad_buttons = buttons; }

extern "C" bool xenia_run_frame() {
  if (!emulator || !emulator->graphics_system()) {
    return false;
  }
  xe::ui::Presenter* presenter = emulator->graphics_system()->presenter();
  xe::ui::RawImage image;
  if (!presenter || !presenter->CaptureGuestOutput(image)) {
    return false;
  }
  pixel_width = image.width;
  pixel_height = image.height;
  pixels.resize(static_cast<size_t>(image.width) * image.height);
  for (uint32_t y = 0; y < image.height; y++) {
    const uint8_t* row = image.data.data() + y * image.stride;
    for (uint32_t x = 0; x < image.width; x++) {
      pixels[static_cast<size_t>(y) * image.width + x] =
          (uint32_t(row[x * 4]) << 16) | (uint32_t(row[x * 4 + 1]) << 8) |
          uint32_t(row[x * 4 + 2]);
    }
  }
  return true;
}

extern "C" const uint32_t* xenia_get_pixels(uint32_t* width, uint32_t* height) {
  if (pixels.empty()) {
    return nullptr;
  }
  *width = pixel_width;
  *height = pixel_height;
  return pixels.data();
}

extern "C" void xenia_unload() {
  emulator.reset();
  if (content_fd >= 0) {
    close(content_fd);
    content_fd = -1;
  }
}

namespace xe {
namespace ui {
std::unique_ptr<FilePicker> FilePicker::Create() { return nullptr; }
std::unique_ptr<Window> Window::Create(WindowedAppContext&,
                                       const std::string_view, uint32_t,
                                       uint32_t) {
  return nullptr;
}
std::unique_ptr<MenuItem> MenuItem::Create(Type, const std::string&,
                                           const std::string&,
                                           std::function<void()>) {
  return nullptr;
}
}  // namespace ui
}  // namespace xe
