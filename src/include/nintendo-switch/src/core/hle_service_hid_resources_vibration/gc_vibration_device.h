

#pragma once

#include <array>
#include <mutex>

#include "common/common_types.h"
#include "common/result.h"
#include "hid_core/hid_types.h"
#include "core/hle_service_hid_resources_npad/npad_types.h"
#include "core/hle_service_hid_resources_vibration/vibration_base.h"

namespace Service::HID {
class NpadVibration;

class NpadGcVibrationDevice final : public NpadVibrationBase {
public:
    explicit NpadGcVibrationDevice();

    Result Activate() override;
    Result Deactivate() override;

    Result Mount(IAbstractedPad& abstracted_pad, u32 slot, NpadVibration* handler);
    Result Unmount();

    Result SendVibrationGcErmCommand(Core::HID::VibrationGcErmCommand command);

    Result GetActualVibrationGcErmCommand(Core::HID::VibrationGcErmCommand& out_command);
    Result SendVibrationNotificationPattern(Core::HID::VibrationGcErmCommand command);

private:
    u32 adapter_slot;
};
}
