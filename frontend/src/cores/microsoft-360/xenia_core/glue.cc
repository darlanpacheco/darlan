#include <sys/mman.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <algorithm>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "xenia_core/save.h"
#include "xenia_core/state.h"
#include "xenia/apu/audio_driver.h"
#include "xenia/apu/audio_system.h"
#include "xenia/base/byte_order.h"
#include "xenia/base/clock.h"
#include "xenia/hid/input.h"
#include "xenia/hid/input_driver.h"
#include "xenia/base/cvar.h"
#include "xenia/base/logging.h"
#include "xenia/emulator.h"
#include "xenia/kernel/guest_scheduler.h"
#include "xenia/kernel/kernel_state.h"
#include "xenia/kernel/util/object_table.h"
#include "xenia/kernel/xthread.h"
#include "xenia/kernel/xam/profile_manager.h"
#include "xenia/kernel/xam/xam_state.h"
#include "xenia/xbox.h"
#include "xenia/gpu/vulkan/vulkan_graphics_system.h"
#include "xenia/ui/file_picker.h"
#include "xenia/ui/menu_item.h"
#include "xenia/ui/presenter.h"
#include "xenia/ui/virtual_key.h"
#include "xenia/ui/window.h"

DECLARE_path(log_file);
DECLARE_bool(log_to_stdout);
DECLARE_int32(log_level);
DECLARE_bool(log_safepoint_pc);
DECLARE_int32(draw_resolution_scale_x);
DECLARE_int32(draw_resolution_scale_y);

namespace {

using xe::X_RESULT;
using xe::X_STATUS;

std::unique_ptr<xe::Emulator> emulator;
std::vector<uint32_t> pixels;
uint32_t pixel_width = 0;
uint32_t pixel_height = 0;
int content_fd = -1;
std::filesystem::path content_root;
std::vector<uint8_t> save_bytes;
uint64_t save_hash = 0;
std::chrono::steady_clock::time_point save_time{};

uint64_t HashBytes(const std::vector<uint8_t>& data) {
  uint64_t hash = 1469598103934665603ULL;
  for (const uint8_t byte : data) {
    hash = (hash ^ byte) * 1099511628211ULL;
  }
  return hash;
}
constexpr uint32_t kPads = 4;
std::atomic<uint32_t> pad_buttons[kPads];
std::atomic<uint32_t> pad_stick_right[kPads];
std::atomic<uint32_t> pad_count{1};

std::mutex audio_mutex;
std::deque<float> audio_mix;
uint64_t audio_mix_start = 0;
std::map<const void*, uint64_t> audio_cursors;
std::vector<int16_t> audio_out;
constexpr size_t kAudioQueueMax = 48000 / 5 * 2;
constexpr size_t kAudioLagMax = 1024 * 2;

int16_t ToPcm(float value) {
  value = std::clamp(value, -1.0f, 1.0f);
  return static_cast<int16_t>(value * 32767.0f);
}

void PushAudio(const void* client, const std::vector<float>& stereo) {
  std::lock_guard<std::mutex> lock(audio_mutex);
  uint64_t& cursor = audio_cursors[client];
  cursor = std::max(cursor, audio_mix_start);
  const size_t offset = cursor - audio_mix_start;
  if (audio_mix.size() < offset + stereo.size()) {
    audio_mix.resize(offset + stereo.size(), 0.0f);
  }
  for (size_t i = 0; i < stereo.size(); i++) {
    audio_mix[offset + i] += stereo[i];
  }
  cursor += stereo.size();
  if (audio_mix.size() > kAudioQueueMax) {
    const size_t excess = audio_mix.size() - kAudioQueueMax;
    audio_mix.erase(audio_mix.begin(), audio_mix.begin() + excess);
    audio_mix_start += excess;
  }
}

class HostAudioDriver final : public xe::apu::AudioDriver {
 public:
  HostAudioDriver(xe::threading::Semaphore* semaphore, uint32_t frequency,
                  uint32_t channels, bool big_endian_sequential)
      : semaphore_(semaphore),
        frequency_(frequency ? frequency : 48000),
        channels_(channels),
        big_endian_sequential_(big_endian_sequential),
        channel_samples_(channels == 2 ? 768 : 256) {}
  ~HostAudioDriver() override {
    std::lock_guard<std::mutex> lock(audio_mutex);
    audio_cursors.erase(this);
  }

  bool Initialize() override { return true; }
  void Shutdown() override {}
  void SetVolume(float volume) override { volume_ = volume; }

  void SubmitFrame(float* samples) override {
    std::vector<float> stereo;
    stereo.reserve(channel_samples_ * 2);
    for (uint32_t i = 0; i < channel_samples_; i++) {
      float ch[6] = {};
      if (channels_ == 6 && big_endian_sequential_) {
        for (uint32_t c = 0; c < 6; c++) {
          ch[c] = xe::byte_swap(samples[c * channel_samples_ + i]);
        }
      } else if (channels_ == 6) {
        for (uint32_t c = 0; c < 6; c++) {
          ch[c] = samples[i * 6 + c];
        }
      } else {
        ch[0] = samples[i * 2];
        ch[1] = samples[i * 2 + 1];
      }
      // Front pair at unity, center and surround at -3 dB, LFE at -6 dB.
      float left = ch[0] + 0.707106781f * (ch[2] + ch[4]) + 0.5f * ch[3];
      float right = ch[1] + 0.707106781f * (ch[2] + ch[5]) + 0.5f * ch[3];
      stereo.push_back(left * volume_);
      stereo.push_back(right * volume_);
    }
    if (frequency_ != 48000) {
      // Linear resample to the rate of the Core API.
      size_t in_frames = stereo.size() / 2;
      size_t out_frames = in_frames * 48000 / frequency_;
      std::vector<float> resampled(out_frames * 2);
      for (size_t o = 0; o < out_frames; o++) {
        double position = double(o) * frequency_ / 48000.0;
        size_t a = std::min(size_t(position), in_frames - 1);
        size_t b = std::min(a + 1, in_frames - 1);
        double t = position - double(a);
        for (int c = 0; c < 2; c++) {
          resampled[o * 2 + c] = static_cast<float>(
              stereo[a * 2 + c] * (1.0 - t) + stereo[b * 2 + c] * t);
        }
      }
      stereo.swap(resampled);
    }
    PushAudio(this, stereo);
    if (semaphore_) {
      semaphore_->Release(1, nullptr);
    }
  }

 private:
  xe::threading::Semaphore* semaphore_;
  uint32_t frequency_;
  uint32_t channels_;
  bool big_endian_sequential_;
  uint32_t channel_samples_;
  float volume_ = 1.0f;
};

class HostAudioSystem final : public xe::apu::AudioSystem {
 public:
  explicit HostAudioSystem(xe::cpu::Processor* processor)
      : AudioSystem(processor) {}

  std::string name() const override { return "Host"; }

  xe::X_STATUS CreateDriver(size_t index, xe::threading::Semaphore* semaphore,
                            xe::apu::AudioDriver** out_driver) override {
    *out_driver = new HostAudioDriver(semaphore, 48000, 6, true);
    return X_STATUS_SUCCESS;
  }
  xe::apu::AudioDriver* CreateDriver(xe::threading::Semaphore* semaphore,
                                     uint32_t frequency, uint32_t channels,
                                     bool need_format_conversion) override {
    if (channels != 2 && channels != 6) {
      return nullptr;
    }
    return new HostAudioDriver(semaphore, frequency, channels,
                               need_format_conversion);
  }
};

constexpr uint64_t kKeyRepeatDelay = 400;
constexpr uint64_t kKeyRepeatRate = 100;
constexpr int kThumbThreshold = 0x4E00;
constexpr int kTriggerThreshold = 0x1F;

enum class RepeatState { Idle, Waiting, Repeating };

struct KeystrokeState {
  uint64_t buttons = 0;
  RepeatState repeat_state = RepeatState::Idle;
  uint8_t repeat_index = 0;
  uint64_t repeat_time = 0;
};

uint64_t AnalogToKeyfield(const xe::hid::X_INPUT_GAMEPAD& gamepad) {
  uint64_t f = 0;
  f |= uint64_t(uint8_t(gamepad.left_trigger) > kTriggerThreshold) << 16;
  f |= uint64_t(uint8_t(gamepad.right_trigger) > kTriggerThreshold) << 17;
  int thumb_x = int16_t(gamepad.thumb_lx);
  int thumb_y = int16_t(gamepad.thumb_ly);
  for (size_t i = 0; i <= 8; i += 8) {
    uint64_t u = thumb_y > kThumbThreshold;
    uint64_t d = thumb_y < ~kThumbThreshold;
    uint64_t r = thumb_x > kThumbThreshold;
    uint64_t l = thumb_x < ~kThumbThreshold;
    if (u && l) {
      u = l = 0;
      f |= uint64_t(1) << (22 + i);
    }
    if (u && r) {
      u = r = 0;
      f |= uint64_t(1) << (23 + i);
    }
    if (d && r) {
      d = r = 0;
      f |= uint64_t(1) << (24 + i);
    }
    if (d && l) {
      d = l = 0;
      f |= uint64_t(1) << (25 + i);
    }
    f |= u << (18 + i);
    f |= d << (19 + i);
    f |= r << (20 + i);
    f |= l << (21 + i);
    thumb_x = int16_t(gamepad.thumb_rx);
    thumb_y = int16_t(gamepad.thumb_ry);
  }
  return f;
}

class HostInputDriver final : public xe::hid::InputDriver {
 public:
  HostInputDriver(xe::ui::Window* window, size_t window_z_order)
      : InputDriver(window, window_z_order) {}

  xe::X_STATUS Setup() override { return X_STATUS_SUCCESS; }

  xe::X_RESULT GetCapabilities(uint32_t user_index, uint32_t flags,
                               xe::hid::X_INPUT_CAPABILITIES* caps) override {
    if (user_index >= pad_count.load()) {
      return X_ERROR_DEVICE_NOT_CONNECTED;
    }
    caps->type = xe::hid::XINPUT_DEVTYPE_GAMEPAD;
    caps->sub_type = xe::hid::XINPUT_DEVSUBTYPE_GAMEPAD;
    caps->flags = 0;
    caps->gamepad.buttons = 0xFFFF;
    caps->gamepad.left_trigger = 0xFF;
    caps->gamepad.right_trigger = 0xFF;
    caps->gamepad.thumb_lx = int16_t(0xFFFF);
    caps->gamepad.thumb_ly = int16_t(0xFFFF);
    caps->gamepad.thumb_rx = int16_t(0xFFFF);
    caps->gamepad.thumb_ry = int16_t(0xFFFF);
    caps->vibration.left_motor_speed = 0;
    caps->vibration.right_motor_speed = 0;
    return X_ERROR_SUCCESS;
  }

  xe::X_RESULT GetState(uint32_t user_index,
                        xe::hid::X_INPUT_STATE* state) override {
    if (user_index >= pad_count.load()) {
      return X_ERROR_DEVICE_NOT_CONNECTED;
    }
    uint32_t mask = pad_buttons[user_index].load();
    uint32_t right = pad_stick_right[user_index].load();
    uint16_t buttons = 0;
    auto bit = [&](int n, uint16_t xbox) {
      if (mask & (1u << n)) buttons |= xbox;
    };
    using namespace xe::hid;
    bit(0, X_INPUT_GAMEPAD_B);
    bit(1, X_INPUT_GAMEPAD_A);
    bit(10, X_INPUT_GAMEPAD_Y);
    bit(11, X_INPUT_GAMEPAD_X);
    bit(2, X_INPUT_GAMEPAD_BACK);
    bit(3, X_INPUT_GAMEPAD_START);
    bit(4, X_INPUT_GAMEPAD_DPAD_RIGHT);
    bit(5, X_INPUT_GAMEPAD_DPAD_LEFT);
    bit(6, X_INPUT_GAMEPAD_DPAD_UP);
    bit(7, X_INPUT_GAMEPAD_DPAD_DOWN);
    bit(8, X_INPUT_GAMEPAD_RIGHT_SHOULDER);
    bit(9, X_INPUT_GAMEPAD_LEFT_SHOULDER);
    bit(14, X_INPUT_GAMEPAD_LEFT_THUMB);
    bit(15, X_INPUT_GAMEPAD_RIGHT_THUMB);
    auto axis = [](uint32_t value, int shift) {
      int v = static_cast<int8_t>((value >> shift) & 0xFF);
      return static_cast<int16_t>(v * 258);
    };
    int16_t lx = axis(mask, 16), ly = axis(mask, 24);
    int16_t rx = axis(right, 0), ry = axis(right, 8);
    uint32_t signature = (uint32_t(buttons) << 16) ^ (mask >> 12 & 3) ^
                         (uint32_t(uint16_t(lx)) * 31) ^
                         (uint32_t(uint16_t(ly)) * 37) ^
                         (uint32_t(uint16_t(rx)) * 41) ^
                         (uint32_t(uint16_t(ry)) * 43);
    if (signature != last_signature_[user_index]) {
      last_signature_[user_index] = signature;
      packet_[user_index]++;
    }
    state->packet_number = packet_[user_index];
    state->gamepad.buttons = buttons;
    state->gamepad.left_trigger = (mask & (1u << 12)) ? 0xFF : 0;
    state->gamepad.right_trigger = (mask & (1u << 13)) ? 0xFF : 0;
    state->gamepad.thumb_lx = lx;
    state->gamepad.thumb_ly = ly;
    state->gamepad.thumb_rx = rx;
    state->gamepad.thumb_ry = ry;
    return X_ERROR_SUCCESS;
  }

  xe::X_RESULT SetState(uint32_t user_index,
                        xe::hid::X_INPUT_VIBRATION* vibration) override {
    return X_ERROR_SUCCESS;
  }
  xe::X_RESULT GetKeystroke(uint32_t users, uint32_t flags,
                            xe::hid::X_INPUT_KEYSTROKE* keystroke) override {
    using Key = xe::ui::VirtualKey;
    static constexpr Key keys[] = {
        Key::kXInputPadDpadUp,          Key::kXInputPadDpadDown,
        Key::kXInputPadDpadLeft,        Key::kXInputPadDpadRight,
        Key::kXInputPadStart,           Key::kXInputPadBack,
        Key::kXInputPadLThumbPress,     Key::kXInputPadRThumbPress,
        Key::kXInputPadLShoulder,       Key::kXInputPadRShoulder,
        Key::kXInputPadGuide,           Key::kNone,
        Key::kXInputPadA,               Key::kXInputPadB,
        Key::kXInputPadX,               Key::kXInputPadY,
        Key::kXInputPadLTrigger,        Key::kXInputPadRTrigger,
        Key::kXInputPadLThumbUp,        Key::kXInputPadLThumbDown,
        Key::kXInputPadLThumbRight,     Key::kXInputPadLThumbLeft,
        Key::kXInputPadLThumbUpLeft,    Key::kXInputPadLThumbUpRight,
        Key::kXInputPadLThumbDownRight, Key::kXInputPadLThumbDownLeft,
        Key::kXInputPadRThumbUp,        Key::kXInputPadRThumbDown,
        Key::kXInputPadRThumbRight,     Key::kXInputPadRThumbLeft,
        Key::kXInputPadRThumbUpLeft,    Key::kXInputPadRThumbUpRight,
        Key::kXInputPadRThumbDownRight, Key::kXInputPadRThumbDownLeft,
    };
    const bool user_any = users == xe::XUserIndexAny;
    if ((users >= kPads && !user_any) || !keystroke) {
      return X_ERROR_BAD_ARGUMENTS;
    }
    std::lock_guard<std::mutex> lock(keystroke_mutex_);
    for (uint32_t user = user_any ? 0 : users;
         user < (user_any ? kPads : users + 1); user++) {
      xe::hid::X_INPUT_STATE state = {};
      if (GetState(user, &state) != X_ERROR_SUCCESS) {
        if (user_any) {
          continue;
        }
        return X_ERROR_DEVICE_NOT_CONNECTED;
      }
      const uint64_t current =
          uint16_t(state.gamepad.buttons) | AnalogToKeyfield(state.gamepad);
      KeystrokeState& last = keystroke_states_[user];
      const uint64_t now = xe::Clock::QueryGuestUptimeMillis();
      auto emit = [&](Key key, uint16_t key_flags) {
        keystroke->virtual_key = uint16_t(key);
        keystroke->unicode = 0;
        keystroke->user_index = static_cast<uint8_t>(user);
        keystroke->hid_code = 0;
        keystroke->flags = key_flags;
        return X_ERROR_SUCCESS;
      };

      const bool repeat_held = (current >> last.repeat_index) & 1;
      if (repeat_held && last.repeat_state == RepeatState::Waiting &&
          last.repeat_time + kKeyRepeatDelay < now) {
        last.repeat_state = RepeatState::Repeating;
      }
      if (repeat_held && last.repeat_state == RepeatState::Repeating &&
          last.repeat_time + kKeyRepeatRate < now) {
        last.repeat_time = now;
        return emit(keys[last.repeat_index],
                    xe::hid::X_INPUT_KEYSTROKE_KEYDOWN |
                        xe::hid::X_INPUT_KEYSTROKE_REPEAT);
      }

      const uint64_t changed = current ^ last.buttons;
      if (!changed) {
        continue;
      }
      for (int pass = 0; pass < 2; pass++) {
        const bool release = pass == 0;
        for (uint8_t i = 0; i < std::size(keys); i++) {
          const uint64_t button = uint64_t(1) << i;
          const bool pressed = current & button;
          if (!(changed & button) || keys[i] == Key::kNone ||
              pressed == release) {
            continue;
          }
          if (release) {
            last.buttons &= ~button;
            last.repeat_state = RepeatState::Idle;
            return emit(keys[i], xe::hid::X_INPUT_KEYSTROKE_KEYUP);
          }
          last.buttons |= button;
          last.repeat_state = RepeatState::Waiting;
          last.repeat_index = i;
          last.repeat_time = now;
          return emit(keys[i], xe::hid::X_INPUT_KEYSTROKE_KEYDOWN);
        }
      }
    }
    return X_ERROR_EMPTY;
  }
  xe::hid::InputType GetInputType() const override {
    return xe::hid::InputType::Controller;
  }
  std::vector<xe::hid::InputDeviceInfo> EnumerateDevices() override {
    std::vector<xe::hid::InputDeviceInfo> devices;
    for (uint32_t slot = 0; slot < kPads; slot++) {
      xe::hid::InputDeviceInfo info{};
      info.driver_slot = static_cast<uint8_t>(slot);
      info.stable_id = "frontend-pad-" + std::to_string(slot);
      info.display_name = "Frontend pad " + std::to_string(slot + 1);
      info.preferred_slot = static_cast<int8_t>(slot);
      devices.push_back(info);
    }
    return devices;
  }

 private:
  uint32_t last_signature_[kPads] = {};
  uint32_t packet_[kPads] = {};
  std::mutex keystroke_mutex_;
  KeystrokeState keystroke_states_[kPads];
};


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

void SignInPlayers() {
  if (!emulator || !emulator->kernel_state()) {
    return;
  }
  auto* profiles = emulator->kernel_state()->xam_state()->profile_manager();
  for (uint32_t slot = 1; slot < kPads; slot++) {
    const bool signed_in =
        profiles->GetProfile(static_cast<uint8_t>(slot)) != nullptr;
    if (slot >= pad_count.load()) {
      if (signed_in) {
        profiles->Logout(static_cast<uint8_t>(slot));
      }
      continue;
    }
    if (signed_in) {
      continue;
    }
    const std::string gamertag = "Player " + std::to_string(slot + 1);
    auto find = [&]() -> uint64_t {
      for (const auto& [xuid, account] : *profiles->GetAccounts()) {
        if (account.GetGamertagString() == gamertag) {
          return xuid;
        }
      }
      return 0;
    };
    if (!find()) {
      profiles->CreateProfile(gamertag, false, false);
    }
    if (const uint64_t xuid = find()) {
      profiles->Login(xuid, static_cast<uint8_t>(slot));
    }
  }
}

}  // namespace

extern "C" bool xenia_load_memory(const uint8_t* content, size_t size,
                                  const uint8_t* save, size_t save_size) {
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
  content_root = root / "content";
  if (save != nullptr && save_size > 0) {
    XeniaSaveRestore(content_root, save, save_size);
  }

  cvars::log_file = root / "xenia.log";
  cvars::log_to_stdout = false;
  if (const char* level = getenv("XENIA_LOG_LEVEL")) {
    cvars::log_level = atoi(level);
  }
  // With it, the log ends with where every guest thread stood when the game was closed.
  if (getenv("XENIA_STATE_REPORT")) {
    cvars::log_safepoint_pc = true;
    cvars::log_level = 3;
  }
  xe::InitializeLogging("xenia");

  emulator = std::make_unique<xe::Emulator>("", root, root / "content",
                                            root / "cache_host");
  xe::X_STATUS status = emulator->Setup(
      nullptr, nullptr, true,
      [](xe::cpu::Processor* processor) {
        return std::unique_ptr<xe::apu::AudioSystem>(
            new HostAudioSystem(processor));
      },
      []() -> std::unique_ptr<xe::gpu::GraphicsSystem> {
        return std::make_unique<xe::gpu::vulkan::VulkanGraphicsSystem>();
      },
      [](xe::ui::Window* window) {
        std::vector<std::unique_ptr<xe::hid::InputDriver>> drivers;
        drivers.emplace_back(new HostInputDriver(window, 0));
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
  {
    auto* profiles = emulator->kernel_state()->xam_state()->profile_manager();
    if (profiles->GetAccountCount() == 0) {
      profiles->CreateProfile("Player", true, true);
    } else if (!profiles->GetProfile(static_cast<uint8_t>(0))) {
      uint64_t first = profiles->GetAccounts()->begin()->first;
      for (const auto& [xuid, account] : *profiles->GetAccounts()) {
        if (account.GetGamertagString() == "Player") {
          first = xuid;
        }
      }
      profiles->Login(first, 0);
    }
  }
  SignInPlayers();
  emulator->MountStandardDrives();
  status = emulator->LaunchPath(path);
  save_bytes = XeniaSavePack(content_root, emulator->title_id());
  save_hash = HashBytes(save_bytes);
  save_time = std::chrono::steady_clock::now();
  fprintf(stderr, "xenia: launch %08X\n", status);
  return !XFAILED(status);
}

extern "C" void xenia_set_options(uint32_t height) {
  const uint32_t scale = height == 0 ? 1 : (height + 719) / 720;
  cvars::draw_resolution_scale_x = static_cast<int32_t>(scale);
  cvars::draw_resolution_scale_y = static_cast<int32_t>(scale);
}

extern "C" void xenia_set_input(uint32_t port, uint32_t buttons) {
  if (port < kPads) {
    pad_buttons[port] = buttons;
  }
}

extern "C" void xenia_set_stick_right(uint32_t port, uint32_t stick) {
  if (port < kPads) {
    pad_stick_right[port] = stick;
  }
}

extern "C" void xenia_set_players(uint32_t count) {
  pad_count = std::min(std::max(count, 1u), kPads);
  SignInPlayers();
}

extern "C" const int16_t* xenia_get_audio(uint32_t* frames) {
  std::lock_guard<std::mutex> lock(audio_mutex);
  size_t ready = audio_mix.size();
  for (const auto& [client, cursor] : audio_cursors) {
    const size_t written =
        cursor > audio_mix_start ? cursor - audio_mix_start : 0;
    if (audio_mix.size() - written <= kAudioLagMax) {
      ready = std::min(ready, written);
    }
  }
  audio_out.resize(ready);
  for (size_t i = 0; i < ready; i++) {
    audio_out[i] = ToPcm(audio_mix[i]);
  }
  audio_mix.erase(audio_mix.begin(), audio_mix.begin() + ready);
  audio_mix_start += ready;
  *frames = static_cast<uint32_t>(audio_out.size() / 2);
  return audio_out.data();
}

// Writes the guest memory and reads it straight back with every guest thread stopped:
// the game going on afterwards is the check of what the save state has so far.
namespace xe {
bool SaveKernelState(Emulator* emulator, StateWriter& state);
bool LoadKernelState(Emulator* emulator, StateReader& state);
void HoldDevices(Emulator* emulator, bool hold);
void SaveGpuState(Emulator* emulator, StateWriter& state);
bool LoadGpuState(Emulator* emulator, StateReader& state);
}  // namespace xe

// XENIA_STATE_SAVE / XENIA_STATE_LOAD=<file>, at run call XENIA_STATE_AT: the state to a file and back, in another
// process. A save waits for a moment when every thread does.
static bool StateFile(const char* path, bool load) {
  auto* scheduler = emulator->kernel_state()->guest_scheduler();
  xe::HoldDevices(emulator.get(), true);
  if (!scheduler->Freeze()) {
    xe::HoldDevices(emulator.get(), false);
    return false;
  }
  bool done = false;
  if (load) {
    std::vector<uint8_t> data;
    if (FILE* file = std::fopen(path, "rb")) {
      std::fseek(file, 0, SEEK_END);
      data.resize(std::ftell(file));
      std::fseek(file, 0, SEEK_SET);
      data.resize(std::fread(data.data(), 1, data.size(), file));
      std::fclose(file);
    }
    StateReader reader(data.data(), data.size());
    done = !data.empty() && xe::LoadKernelState(emulator.get(), reader) && xe::LoadGpuState(emulator.get(), reader);
  } else {
    StateWriter writer;
    if (xe::SaveKernelState(emulator.get(), writer)) {
      xe::SaveGpuState(emulator.get(), writer);
      if (FILE* file = std::fopen(path, "wb")) {
        done = std::fwrite(writer.data().data(), 1, writer.data().size(), file) == writer.data().size();
        std::fclose(file);
      }
    }
  }
  scheduler->Thaw();
  xe::HoldDevices(emulator.get(), false);
  XELOGE("State file: {} {}", load ? "load" : "save", done ? "done" : "FAILED");
  return done;
}

static void TestMemoryState() {
  auto* scheduler = emulator->kernel_state()->guest_scheduler();
  const auto start = std::chrono::steady_clock::now();
  if (!scheduler->Freeze()) {
    XELOGE("State test: a guest thread would not stop");
    return;
  }
  // XENIA_STATE_PARTS: 0 only stops the threads, 1 also writes, 2 (default) also reads back.
  const char* parts_text = getenv("XENIA_STATE_PARTS");
  const int parts = parts_text ? atoi(parts_text) : 2;
  StateWriter writer;
  if (parts > 0) {
    emulator->memory()->SaveState(writer);
  }
  const auto saved = std::chrono::steady_clock::now();
  StateReader reader(writer.data().data(), writer.data().size());
  const bool loaded = parts < 2 || emulator->memory()->LoadState(reader);
  uint32_t objects = 0;
  uint32_t mismatched = 0;
  if (parts > 1) {
    for (const auto& object : emulator->kernel_state()->object_table()->GetAllObjects()) {
      objects++;
      mismatched += object->RebuildFromGuest() ? 0 : 1;
    }
  }
  if (parts > 2) {
    uint32_t threads = 0;
    uint32_t rebuilt = 0;
    for (const auto& thread : emulator->kernel_state()->object_table()->GetObjectsByType<xe::kernel::XThread>()) {
      threads++;
      rebuilt += thread->Reincarnate() ? 1 : 0;
    }
    XELOGE("State test: {} of {} threads rebuilt", rebuilt, threads);
  }
  const auto done = std::chrono::steady_clock::now();
  scheduler->Thaw();
  XELOGE("State test: {} objects rebuilt from guest memory, {} disagreed with it", objects, mismatched);
  XELOGE("State test: {} bytes, saved in {} ms, loaded in {} ms, {}", writer.data().size(),
         std::chrono::duration_cast<std::chrono::milliseconds>(saved - start).count(),
         std::chrono::duration_cast<std::chrono::milliseconds>(done - saved).count(), loaded ? "ok" : "FAILED");
}

extern "C" bool xenia_run_frame() {
  static uint64_t test_frame = 0;
  test_frame++;
  if (const char* press = getenv("XENIA_TEST_PRESS")) {
    uint64_t start = strtoull(press, nullptr, 10);
    uint64_t phase = test_frame > start ? (test_frame - start) % 240 : 1000;
    pad_buttons[0] = phase < 20 ? ((1u << 1) | (1u << 3)) : 0;
  }
  if (!emulator || !emulator->graphics_system()) {
    return false;
  }
  static const char* save_path = std::getenv("XENIA_STATE_SAVE");
  static const char* load_path = std::getenv("XENIA_STATE_LOAD");
  static const uint32_t state_at = [] {
    const char* value = std::getenv("XENIA_STATE_AT");
    return value ? static_cast<uint32_t>(std::atoi(value)) : 600u;
  }();
  static uint32_t state_calls = 0;
  static bool state_done = false;
  if ((save_path || load_path) && ++state_calls >= state_at && !state_done) {
    state_done = StateFile(load_path ? load_path : save_path, load_path != nullptr) || load_path;
  }
  if (const char* at = getenv("XENIA_STATE_TEST")) {
    if (test_frame % strtoull(at, nullptr, 10) == 0) {
      TestMemoryState();
    }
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
  if (const char* dump = getenv("XENIA_TEST_DUMP")) {
    if (test_frame % 300 == 0) {
      std::string name = std::string(dump) + std::to_string(test_frame) + ".ppm";
      FILE* file = fopen(name.c_str(), "wb");
      if (file) {
        fprintf(file, "P6\n%u %u\n255\n", pixel_width, pixel_height);
        for (uint32_t value : pixels) {
          uint8_t rgb[3] = {uint8_t(value >> 16), uint8_t(value >> 8), uint8_t(value)};
          fwrite(rgb, 1, 3, file);
        }
        fclose(file);
      }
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

extern "C" const uint8_t* xenia_get_save(size_t* size, bool* changed) {
  *size = 0;
  *changed = false;
  if (!emulator || emulator->title_id() == 0) {
    return nullptr;
  }
  const auto now = std::chrono::steady_clock::now();
  if (now - save_time >= std::chrono::seconds(2)) {
    save_time = now;
    save_bytes = XeniaSavePack(content_root, emulator->title_id());
    const uint64_t hash = HashBytes(save_bytes);
    *changed = hash != save_hash;
    save_hash = hash;
  }
  *size = save_bytes.size();
  return save_bytes.data();
}

// What the save state has to cover for the running title: its kernel objects by type.
static void ReportObjects() {
  static const char* names[] = {"undefined", "enumerator", "event",  "file",          "io completion",
                                "module",    "mutant",     "notify listener", "semaphore", "session",
                                "socket",    "symbolic link", "thread", "timer",       "device"};
  uint32_t counts[std::size(names)] = {};
  for (const auto& object : emulator->kernel_state()->object_table()->GetAllObjects()) {
    counts[static_cast<uint32_t>(object->type())]++;
  }
  for (size_t type = 0; type < std::size(names); type++) {
    if (counts[type]) {
      XELOGI("State report: {} objects of type {}", counts[type], names[type]);
    }
  }
}

extern "C" void xenia_unload() {
  if (getenv("XENIA_STATE_REPORT") && emulator && emulator->kernel_state()) {
    emulator->kernel_state()->guest_scheduler()->ReportStateOnStop();
    ReportObjects();
  }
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
