

#include "common/logging.h"
#include "core/hle_service/cmif_serialization.h"
#include "core/hle_service_hid/active_vibration_device_list.h"
#include "hid_core/hid_result.h"
#include "hid_core/hid_util.h"
#include "core/hle_service_hid/resource_manager.h"
#include "core/hle_service_hid_resources_vibration/vibration_device.h"

namespace Service::HID {

IActiveVibrationDeviceList::IActiveVibrationDeviceList(Core::System& system_,
                                                       std::shared_ptr<ResourceManager> resource)
    : ServiceFramework{system_, "IActiveVibrationDeviceList"}, resource_manager(resource) {
        static const FunctionInfo functions[] = {
            {0, C<&IActiveVibrationDeviceList::ActivateVibrationDevice>, "ActivateVibrationDevice"},
        };

    RegisterHandlers(functions);
}

IActiveVibrationDeviceList::~IActiveVibrationDeviceList() = default;

Result IActiveVibrationDeviceList::ActivateVibrationDevice(
    Core::HID::VibrationDeviceHandle vibration_device_handle) {
    LOG_DEBUG(Service_HID, "called, npad_type={}, npad_id={}, device_index={}",
              vibration_device_handle.npad_type, vibration_device_handle.npad_id,
              vibration_device_handle.device_index);

    std::scoped_lock lock{mutex};

    R_TRY(IsVibrationHandleValid(vibration_device_handle));

    for (std::size_t i = 0; i < list_size; i++) {
        if (vibration_device_handle.device_index == vibration_device_list[i].device_index &&
            vibration_device_handle.npad_id == vibration_device_list[i].npad_id &&
            vibration_device_handle.npad_type == vibration_device_list[i].npad_type) {
            R_SUCCEED();
        }
    }

    R_UNLESS(list_size < MaxVibrationDevicesHandles, ResultVibrationDeviceIndexOutOfRange);
    R_TRY(resource_manager->GetVibrationDevice(vibration_device_handle)->Activate());

    vibration_device_list[list_size++] = vibration_device_handle;
    R_SUCCEED();
}

}
