

#pragma once

#include "core/hle_service_hid_resources/controller_base.h"
#include "core/hle_service_hid_resources_keyboard/keyboard_types.h"

namespace Core::HID {
class HIDCore;
class EmulatedDevices;
}

namespace Service::HID {
class Keyboard final : public ControllerBase {
public:
    explicit Keyboard(Core::HID::HIDCore& hid_core_);
    ~Keyboard() override;

    void OnInit() override;

    void OnRelease() override;

    void OnUpdate(const Core::Timing::CoreTiming& core_timing) override;

private:
    KeyboardState next_state{};
    Core::HID::EmulatedDevices* emulated_devices = nullptr;
};
}
