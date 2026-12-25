#include "core/libraries_system/notification_ui.h"

namespace Libraries::SystemNotification {

bool IsNotificationShowing() {
    return false;
}

void ShowNextQueuedNotification() {}

void AddNotificationToQueue(const std::string&, const std::string&, const std::filesystem::path&,
                            std::vector<u8>, NotificationIcon, NotificationSound, s32,
                            const std::string&, BatteryStatus, const std::string&) {}

void AddDeviceHandoverNotification(s32, const std::string&, BatteryStatus) {}

void UpdateDeviceBatteryStatus(s32, BatteryStatus) {}

}
