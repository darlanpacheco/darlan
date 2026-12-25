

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

class IOverwriteEventHolder final : public ServiceFramework<IOverwriteEventHolder> {
public:
    explicit IOverwriteEventHolder(Core::System& system_);
    ~IOverwriteEventHolder() override;

private:
    Result Get(OutCopyHandle<Kernel::KReadableEvent> out_event);

    Kernel::KEvent* overwrite_event;
    KernelHelpers::ServiceContext service_context;
};

}
