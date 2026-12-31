

#pragma once

#include "core/hle_service_hid_resources/controller_base.h"

namespace Service::HID {

class UniquePad final : public ControllerBase {
public:
    explicit UniquePad(Core::HID::HIDCore& hid_core_);
    ~UniquePad() override;

    void OnInit() override;

    void OnRelease() override;

    void OnUpdate(const Core::Timing::CoreTiming& core_timing) override;
};
}
