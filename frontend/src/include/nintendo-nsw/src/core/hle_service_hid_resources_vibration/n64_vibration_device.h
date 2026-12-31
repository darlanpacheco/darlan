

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
struct IAbstractedPad;

class NpadN64VibrationDevice final : public NpadVibrationBase {
public:
    explicit NpadN64VibrationDevice();

    Result Activate() override;
    Result Deactivate() override;

    Result Mount(IAbstractedPad& abstracted_pad, NpadVibration* handler);
    Result Unmount();

    Result SendValueInBool(bool is_vibrating);
    Result SendVibrationNotificationPattern(u32 pattern);
};
}
