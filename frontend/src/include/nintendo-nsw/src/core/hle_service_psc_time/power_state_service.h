

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/ipc_helpers.h"
#include "core/hle_service_psc_time/power_state_request_manager.h"
#include "core/hle_service/server_manager.h"
#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::PSC::Time {

class IPowerStateRequestHandler final : public ServiceFramework<IPowerStateRequestHandler> {
public:
    explicit IPowerStateRequestHandler(Core::System& system, PowerStateRequestManager& power_state_request_manager);
    ~IPowerStateRequestHandler() override = default;

    Result GetPowerStateRequestEventReadableHandle(OutCopyHandle<Kernel::KReadableEvent> out_event);
    Result GetAndClearPowerStateRequest(Out<bool> out_cleared, Out<u32> out_priority);

private:
    PowerStateRequestManager& m_power_state_request_manager;
};

}
