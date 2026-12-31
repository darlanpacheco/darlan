

#pragma once

#include "core/hle_service_hid_resources/controller_base.h"

namespace Core::HID {
class EmulatedConsole;
}

namespace Service::HID {
class ConsoleSixAxis final : public ControllerBase {
public:
    explicit ConsoleSixAxis(Core::HID::HIDCore& hid_core_);
    ~ConsoleSixAxis() override;

    void OnInit() override;

    void OnRelease() override;

    void OnUpdate(const Core::Timing::CoreTiming& core_timing) override;

private:
    Core::HID::EmulatedConsole* console = nullptr;
};
}
