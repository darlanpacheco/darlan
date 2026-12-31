

#pragma once

#include "core/hle_service/service.h"

namespace Service::NS {

class ISystemUpdateControl final : public ServiceFramework<ISystemUpdateControl> {
public:
    explicit ISystemUpdateControl(Core::System& system_);
    ~ISystemUpdateControl() override;
};

}
