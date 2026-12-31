

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/kernel_helpers.h"
#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Kernel {
class KEvent;
class KReadableEvent;
}

namespace Service::News {

class INewlyArrivedEventHolder final : public ServiceFramework<INewlyArrivedEventHolder> {
public:
    explicit INewlyArrivedEventHolder(Core::System& system_);
    ~INewlyArrivedEventHolder() override;

private:
    Result Get(OutCopyHandle<Kernel::KReadableEvent> out_event);

    Kernel::KEvent* arrived_event;
    KernelHelpers::ServiceContext service_context;
};

}
