

#pragma once

#include "core/hle_service/service.h"

namespace Service::NS {

class IECommerceInterface final : public ServiceFramework<IECommerceInterface> {
public:
    explicit IECommerceInterface(Core::System& system_);
    ~IECommerceInterface() override;
};

}
