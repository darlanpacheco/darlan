

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service_ldn/ldn_types.h"
#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::LDN {

class IMonitorService final : public ServiceFramework<IMonitorService> {
public:
    explicit IMonitorService(Core::System& system_);
    ~IMonitorService() override;

private:
    Result GetStateForMonitor(Out<State> out_state);
    Result InitializeMonitor();
    Result FinalizeMonitor();

    State state{State::None};
};

}
