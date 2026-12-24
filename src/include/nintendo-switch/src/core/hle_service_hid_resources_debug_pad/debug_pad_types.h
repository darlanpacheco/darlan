

#pragma once

#include "common/bit_field.h"
#include "common/common_types.h"
#include "hid_core/hid_types.h"

namespace Service::HID {

struct DebugPadAttribute {
    union {
        u32 raw{};
        BitField<0, 1, u32> connected;
    };
};
static_assert(sizeof(DebugPadAttribute) == 0x4, "DebugPadAttribute is an invalid size");

struct DebugPadState {
    s64 sampling_number{};
    DebugPadAttribute attribute{};
    Core::HID::DebugPadButton pad_state{};
    Core::HID::AnalogStickState r_stick{};
    Core::HID::AnalogStickState l_stick{};
};
static_assert(sizeof(DebugPadState) == 0x20, "DebugPadState is an invalid state");

}
