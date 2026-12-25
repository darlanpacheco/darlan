

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service_psc_ovln/ovln_types.h"
#include "core/hle_service/service.h"

namespace Service::PSC {

class ISender final : public ServiceFramework<ISender> {
public:
    explicit ISender(Core::System& system_);
    ~ISender() override;

private:
    Result Send(const OverlayNotification& notification, MessageFlags flags);
};

}
