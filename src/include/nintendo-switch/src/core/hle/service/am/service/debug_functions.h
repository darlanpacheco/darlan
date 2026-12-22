

#pragma once

#include "core/hle/service/service.h"

namespace Service::AM {

class IDebugFunctions final : public ServiceFramework<IDebugFunctions> {
public:
    explicit IDebugFunctions(Core::System& system_);
    ~IDebugFunctions() override;
};

}
