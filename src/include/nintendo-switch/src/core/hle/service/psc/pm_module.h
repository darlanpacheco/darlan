

#pragma once

#include "core/hle/service/service.h"

namespace Service::PSC {

class IPmModule final : public ServiceFramework<IPmModule> {
public:
    explicit IPmModule(Core::System& system_);
    ~IPmModule() override;
};

}
