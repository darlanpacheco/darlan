

#pragma once

#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::Set {

class IFactorySettingsServer final : public ServiceFramework<IFactorySettingsServer> {
public:
    explicit IFactorySettingsServer(Core::System& system_);
    ~IFactorySettingsServer() override;
};

}
