
#pragma once

#include <array>
#include <filesystem>
#include <memory>
#include <span>
#include <string>
#include <vector>

#include "common/types.h"


namespace Libraries::SystemNotification {

enum class NotificationIcon : u8 {
    System,
    Error,
    Capture,
    Download,
    Upload,
    Party,
    User,
    Device,
    App,
};

enum class NotificationSound : u8 {
    System,
    Notification,
    PsButton,
    PartyEnter,
    PartyQuit,
    Capture,
};

enum class BatteryStatus : u8 {
    None,
    Level0,
    Level1,
    Level2,
    Level3,
    Charging,
    LowBlinking,
    NoCharge,
};

struct NotificationInfo {
    std::filesystem::path icon_path;
    std::vector<u8> icon_data;
    std::string title;
    std::string message;
    NotificationIcon icon_type = NotificationIcon::System;
    NotificationSound sound_type = NotificationSound::System;
    s32 user_id = -1;
    std::string user_name;
    BatteryStatus battery_status = BatteryStatus::None;
    std::string target_user;
};

bool IsNotificationShowing();
void ShowNextQueuedNotification();

void AddNotificationToQueue(const std::string& message, const std::string& title = "",
                            const std::filesystem::path& iconPath = {},
                            std::vector<u8> iconData = {},
                            NotificationIcon iconType = NotificationIcon::System,
                            NotificationSound soundType = NotificationSound::System,
                            s32 userId = -1, const std::string& userName = "",
                            BatteryStatus batteryStatus = BatteryStatus::None,
                            const std::string& targetUser = "");

void AddDeviceHandoverNotification(s32 userId, const std::string& userName,
                                   BatteryStatus batteryStatus);

void UpdateDeviceBatteryStatus(s32 userId, BatteryStatus batteryStatus);

}
