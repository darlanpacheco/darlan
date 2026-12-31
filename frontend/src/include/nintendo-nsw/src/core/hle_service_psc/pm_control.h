

#pragma once

#include "core/hle_service/service.h"

namespace Service::PSC {

class IPmControl final : public ServiceFramework<IPmControl> {
public:
    explicit IPmControl(Core::System& system_);
    ~IPmControl() override;
};

}
