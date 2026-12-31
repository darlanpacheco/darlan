

#pragma once

#include "core/hle_service_hid_resources/controller_base.h"
#include "core/hle_service_hid_resources_debug_pad/debug_pad_types.h"

namespace Core::HID {
class HIDCore;
class EmulatedController;
}

namespace Core::Timing {
class CoreTiming;
}

namespace Service::HID {
class DebugPad final : public ControllerBase {
public:
    explicit DebugPad(Core::HID::HIDCore& hid_core_);
    ~DebugPad() override;

    void OnInit() override;

    void OnRelease() override;

    void OnUpdate(const Core::Timing::CoreTiming& core_timing) override;

private:
    DebugPadState next_state{};
    Core::HID::EmulatedController* controller = nullptr;
};
}
