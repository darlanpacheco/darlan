

#pragma once

#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::Capture {

class IScreenShotControlService final : public ServiceFramework<IScreenShotControlService> {
public:
    explicit IScreenShotControlService(Core::System& system_);
    ~IScreenShotControlService() override;
};

}
