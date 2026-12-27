// The save state of the Xbox 360 core: the audio and GPU threads held, and what the GPU keeps outside guest memory.
//
// Not here: EDRAM, which a title draws again each frame, and the shaders bound by the last packets, which it binds
// again before it draws.
#include <atomic>
#include <memory>

#include "xenia/apu/audio_system.h"
#include "xenia/base/threading.h"
#include "xenia/emulator.h"
#include "xenia/gpu/command_processor.h"
#include "xenia/gpu/graphics_system.h"
#include "xenia/gpu/register_file.h"
#include "xenia_core/state.h"

namespace xe {
namespace {

std::atomic<bool> gpu_hold{false};
std::atomic<bool> gpu_held{false};

// Shader, fetch, bool and loop constants: the backends notice a change only through WriteRegister.
constexpr uint32_t kConstantsFirst = 0x4000;
constexpr uint32_t kConstantsEnd = 0x4928;

}  // namespace

class StateGpu {
 public:
  static void Hold(gpu::CommandProcessor* processor, bool hold) {
    gpu_hold.store(hold);
    if (!hold) {
      return;
    }
    gpu_held.store(false);
    processor->CallInThread([] {
      gpu_held.store(true);
      while (gpu_hold.load()) {
        xe::threading::Sleep(std::chrono::milliseconds(1));
      }
    });
    for (int i = 0; !gpu_held.load() && i < 2000; ++i) {
      xe::threading::Sleep(std::chrono::milliseconds(1));
    }
  }

  static void Save(gpu::GraphicsSystem* graphics, StateWriter& state) {
    auto* processor = graphics->command_processor();
    state.Bytes(graphics->register_file()->values, sizeof(graphics->register_file()->values));
    state.Value(processor->primary_buffer_ptr_);
    state.Value(processor->primary_buffer_size_);
    state.Value(processor->read_ptr_index_);
    state.Value(processor->read_ptr_update_freq_);
    state.Value(processor->read_ptr_writeback_ptr_);
    state.Value(processor->write_ptr_index_.load());
    state.Value(processor->counter_);
    state.Bytes(processor->gamma_ramp_256_entry_table_, sizeof(processor->gamma_ramp_256_entry_table_));
    state.Bytes(processor->gamma_ramp_pwl_rgb_, sizeof(processor->gamma_ramp_pwl_rgb_));
    state.Value(processor->gamma_ramp_rw_component_);
    state.Value(graphics->interrupt_callback_);
    state.Value(graphics->interrupt_callback_data_);
  }

  // Runs while the command thread is held.
  static bool Load(gpu::GraphicsSystem* graphics, StateReader& state) {
    auto* processor = graphics->command_processor();
    auto registers = std::make_unique<uint32_t[]>(gpu::RegisterFile::kRegisterCount);
    state.Bytes(registers.get(), gpu::RegisterFile::kRegisterCount * 4);
    const auto buffer = state.Value<uint32_t>();
    const auto buffer_size = state.Value<uint32_t>();
    const auto read_index = state.Value<uint32_t>();
    const auto read_frequency = state.Value<uint32_t>();
    const auto read_writeback = state.Value<uint32_t>();
    const auto write_index = state.Value<uint32_t>();
    const auto counter = state.Value<uint32_t>();
    state.Bytes(processor->gamma_ramp_256_entry_table_, sizeof(processor->gamma_ramp_256_entry_table_));
    state.Bytes(processor->gamma_ramp_pwl_rgb_, sizeof(processor->gamma_ramp_pwl_rgb_));
    processor->gamma_ramp_rw_component_ = state.Value<uint32_t>();
    const auto callback = state.Value<uint32_t>();
    const auto callback_data = state.Value<uint32_t>();
    if (!state.ok()) {
      return false;
    }
    std::memcpy(graphics->register_file()->values, registers.get(), gpu::RegisterFile::kRegisterCount * 4);
    processor->primary_buffer_ptr_ = buffer;
    processor->primary_buffer_size_ = buffer_size;
    processor->read_ptr_index_ = read_index;
    processor->read_ptr_update_freq_ = read_frequency;
    processor->read_ptr_writeback_ptr_ = read_writeback;
    processor->write_ptr_index_.store(write_index);
    processor->counter_ = counter;
    graphics->interrupt_callback_ = callback;
    graphics->interrupt_callback_data_ = callback_data;
    processor->CallInThread([processor, registers = std::shared_ptr<uint32_t[]>(std::move(registers))] {
      for (uint32_t i = kConstantsFirst; i < kConstantsEnd; ++i) {
        processor->WriteRegister(i, registers[i]);
      }
    });
    return true;
  }
};

void HoldDevices(Emulator* emulator, bool hold) {
  if (hold) {
    emulator->audio_system()->Hold(true);
  }
  StateGpu::Hold(emulator->graphics_system()->command_processor(), hold);
  if (!hold) {
    emulator->audio_system()->Hold(false);
  }
}

void SaveGpuState(Emulator* emulator, StateWriter& state) { StateGpu::Save(emulator->graphics_system(), state); }
bool LoadGpuState(Emulator* emulator, StateReader& state) { return StateGpu::Load(emulator->graphics_system(), state); }

}  // namespace xe
