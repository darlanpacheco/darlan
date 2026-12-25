

#pragma once

#include "core/hle_service/service.h"

namespace Service::PSC {

class IPmModule final : public ServiceFramework<IPmModule> {
public:
    explicit IPmModule(Core::System& system_);
    ~IPmModule() override;
};

}
