
#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/service.h"

namespace Service::OLSC {

class IStopperObject final : public ServiceFramework<IStopperObject> {
public:
    explicit IStopperObject(Core::System& system_);
    ~IStopperObject() override;
};

}
