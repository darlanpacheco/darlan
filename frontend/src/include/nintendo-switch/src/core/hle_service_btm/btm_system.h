

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::BTM {
class IBtmSystemCore;

class IBtmSystem final : public ServiceFramework<IBtmSystem> {
public:
    explicit IBtmSystem(Core::System& system_);
    ~IBtmSystem() override;

private:
    Result GetCore(OutInterface<IBtmSystemCore> out_interface);
};

}
