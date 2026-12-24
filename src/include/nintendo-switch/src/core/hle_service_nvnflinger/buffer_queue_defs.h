

#pragma once

#include <array>

#include "common/common_types.h"
#include "core/hle_service_nvnflinger/buffer_slot.h"

namespace Service::android::BufferQueueDefs {

constexpr s32 NUM_BUFFER_SLOTS = 64;

using SlotsType = std::array<BufferSlot, NUM_BUFFER_SLOTS>;

}
