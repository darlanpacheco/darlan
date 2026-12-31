

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::LDN {

class ISfService final : public ServiceFramework<ISfService> {
public:
    explicit ISfService(Core::System& system_);
    ~ISfService() override;
};

}
