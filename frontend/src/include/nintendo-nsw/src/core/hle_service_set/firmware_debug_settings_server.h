

#pragma once

#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::Set {

class IFirmwareDebugSettingsServer final : public ServiceFramework<IFirmwareDebugSettingsServer> {
public:
    explicit IFirmwareDebugSettingsServer(Core::System& system_);
    ~IFirmwareDebugSettingsServer() override;
};

}
