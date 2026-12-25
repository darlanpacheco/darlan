

#pragma once

#include <atomic>
#include <memory>
#include <mutex>

#include "common/common_funcs.h"
#include "hid_core/hid_types.h"

namespace Kernel {
class KernelCore;
}

namespace Core::HID {
class EmulatedConsole;
class EmulatedController;
class EmulatedDevices;
}

namespace Core::HID {

class HIDCore : Common::NonCopyable, Common::NonMoveable {
public:
    explicit HIDCore(Kernel::KernelCore& kernel);
    ~HIDCore();

    EmulatedController* GetEmulatedController(NpadIdType npad_id_type);
    const EmulatedController* GetEmulatedController(NpadIdType npad_id_type) const;

    EmulatedController* GetEmulatedControllerByIndex(std::size_t index);
    const EmulatedController* GetEmulatedControllerByIndex(std::size_t index) const;

    EmulatedConsole* GetEmulatedConsole();
    const EmulatedConsole* GetEmulatedConsole() const;

    EmulatedDevices* GetEmulatedDevices();
    const EmulatedDevices* GetEmulatedDevices() const;

    void SetSupportedStyleTag(NpadStyleTag style_tag);
    NpadStyleTag GetSupportedStyleTag() const;

    void SetJoyHoldHorizontal(bool horizontal);
    bool IsJoyHoldHorizontal() const;

    s8 GetPlayerCount() const;

    NpadIdType GetFirstNpadId() const;

    NpadIdType GetFirstDisconnectedNpadId() const;

    void SetLastActiveController(NpadIdType npad_id);

    NpadIdType GetLastActiveController() const;

    void EnableAllControllerConfiguration();

    void DisableAllControllerConfiguration();

    void ReloadInputDevices();

    void UnloadInputDevices();

    static constexpr std::size_t available_controllers{10};

    std::mutex reload_mutex;
    std::unique_ptr<EmulatedController> player_1;
    std::unique_ptr<EmulatedController> player_2;
    std::unique_ptr<EmulatedController> player_3;
    std::unique_ptr<EmulatedController> player_4;
    std::unique_ptr<EmulatedController> player_5;
    std::unique_ptr<EmulatedController> player_6;
    std::unique_ptr<EmulatedController> player_7;
    std::unique_ptr<EmulatedController> player_8;
    std::unique_ptr<EmulatedController> other;
    std::unique_ptr<EmulatedController> handheld;
    std::unique_ptr<EmulatedConsole> console;
    std::unique_ptr<EmulatedDevices> devices;
    Kernel::KernelCore& kernel;
    NpadStyleTag supported_style_tag{NpadStyleSet::All};
    std::atomic<bool> joy_hold_horizontal{false};
    NpadIdType last_active_controller{NpadIdType::Handheld};
};

}
