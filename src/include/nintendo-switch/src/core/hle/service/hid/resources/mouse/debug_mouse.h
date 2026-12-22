

#pragma once

#include "hid_core/hid_types.h"
#include "core/hle/service/hid/resources/controller_base.h"

namespace Core::HID {
class HIDCore;
class EmulatedDevices;
}

namespace Service::HID {
class DebugMouse final : public ControllerBase {
public:
    explicit DebugMouse(Core::HID::HIDCore& hid_core_);
    ~DebugMouse() override;

    void OnInit() override;

    void OnRelease() override;

    void OnUpdate(const Core::Timing::CoreTiming& core_timing) override;

private:
    Core::HID::MouseState next_state{};
    Core::HID::AnalogStickState last_mouse_wheel_state{};
    Core::HID::EmulatedDevices* emulated_devices = nullptr;
};
}
