

#pragma once

#include "core/hle/service/hid/resources/controller_base.h"
#include "core/hle/service/hid/resources/system_buttons/system_button_types.h"

namespace Service::HID {

class CaptureButton final : public ControllerBase {
public:
    explicit CaptureButton(Core::HID::HIDCore& hid_core_);
    ~CaptureButton() override;

    void OnInit() override;

    void OnRelease() override;

    void OnUpdate(const Core::Timing::CoreTiming& core_timing) override;

private:
    CaptureButtonState next_state{};
};
}
