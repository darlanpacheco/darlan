

#pragma once

#include "core/hle/service/service.h"

namespace Service::NS {

class IDevelopInterface final : public ServiceFramework<IDevelopInterface> {
public:
    explicit IDevelopInterface(Core::System& system_);
    ~IDevelopInterface() override;
};

}
