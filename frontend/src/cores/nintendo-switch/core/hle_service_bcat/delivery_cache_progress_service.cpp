

#include "core/hle_service_bcat/bcat_types.h"
#include "core/hle_service_bcat/delivery_cache_progress_service.h"
#include "core/hle_service/cmif_serialization.h"

namespace Service::BCAT {

IDeliveryCacheProgressService::IDeliveryCacheProgressService(Core::System& system_,
                                                             Kernel::KReadableEvent& event_,
                                                             const DeliveryCacheProgressImpl& impl_)
    : ServiceFramework{system_, "IDeliveryCacheProgressService"}, event{event_}, impl{impl_} {
    static const FunctionInfo functions[] = {
        {0, D<&IDeliveryCacheProgressService::GetEvent>, "Get"},
        {1, D<&IDeliveryCacheProgressService::GetImpl>, "Get"},
    };

    RegisterHandlers(functions);
}

IDeliveryCacheProgressService::~IDeliveryCacheProgressService() = default;

Result IDeliveryCacheProgressService::GetEvent(OutCopyHandle<Kernel::KReadableEvent> out_event) {
    LOG_DEBUG(Service_BCAT, "called");

    *out_event = &event;
    R_SUCCEED();
}

Result IDeliveryCacheProgressService::GetImpl(
    OutLargeData<DeliveryCacheProgressImpl, BufferAttr_HipcPointer> out_impl) {
    LOG_DEBUG(Service_BCAT, "called");

    *out_impl = impl;
    R_SUCCEED();
}

}
