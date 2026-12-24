

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/kernel_helpers.h"
#include "core/hle_service_os/event.h"
#include "core/hle_service/service.h"

namespace Service::AM {

struct Applet;
class WindowSystem;
class IStorage;

class IHomeMenuFunctions final : public ServiceFramework<IHomeMenuFunctions> {
public:
    explicit IHomeMenuFunctions(Core::System& system_, std::shared_ptr<Applet> applet,
                                WindowSystem& window_system);
    ~IHomeMenuFunctions() override;

private:
    Result RequestToGetForeground();
    Result LockForeground();
    Result UnlockForeground();
    Result PopFromGeneralChannel(Out<SharedPointer<IStorage>> out_storage);
    Result GetPopFromGeneralChannelEvent(OutCopyHandle<Kernel::KReadableEvent> out_event);
    Result IsSleepEnabled(Out<bool> out_is_sleep_enbaled);
    Result IsRebootEnabled(Out<bool> out_is_reboot_enbaled);
    Result IsForceTerminateApplicationDisabledForDebug(
        Out<bool> out_is_force_terminate_application_disabled_for_debug);

    WindowSystem& m_window_system;
    const std::shared_ptr<Applet> m_applet;
    KernelHelpers::ServiceContext m_context;
};

}
