

#pragma once

#include "core/hle_service_hid_resources/controller_base.h"
#include "core/hle_service_hid_resources_system_buttons/system_button_types.h"

namespace Service::HID {

class HomeButton final : public ControllerBase {
public:
    explicit HomeButton(Core::HID::HIDCore& hid_core_);
    ~HomeButton() override;

    void OnInit() override;

    void OnRelease() override;

    void OnUpdate(const Core::Timing::CoreTiming& core_timing) override;

private:
    HomeButtonState next_state{};
};
}
