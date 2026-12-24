

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/kernel_helpers.h"
#include "core/hle_service_os/event.h"
#include "core/hle_service/service.h"

namespace Service::AOC {

class IPurchaseEventManager final : public ServiceFramework<IPurchaseEventManager> {
public:
    explicit IPurchaseEventManager(Core::System& system_);
    ~IPurchaseEventManager() override;

    Result SetDefaultDeliveryTarget(ClientProcessId process_id,
                                    InBuffer<BufferAttr_HipcMapAlias> in_buffer);
    Result SetDeliveryTarget(u64 unknown, InBuffer<BufferAttr_HipcMapAlias> in_buffer);
    Result GetPurchasedEvent(OutCopyHandle<Kernel::KReadableEvent> out_event);
    Result PopPurchasedProductInfo();
    Result PopPurchasedProductInfoWithUid();

private:
    KernelHelpers::ServiceContext service_context;
    Kernel::KEvent* purchased_event;
};

}
