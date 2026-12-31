

#include "core/hle_service/cmif_serialization.h"
#include "core/hle_service_psc_ovln/receiver.h"
#include "core/hle_service_psc_ovln/receiver_service.h"

namespace Service::PSC {

IReceiverService::IReceiverService(Core::System& system_) : ServiceFramework{system_, "ovln:rcv"} {
    static const FunctionInfo functions[] = {
        {0, D<&IReceiverService::OpenReceiver>, "OpenReceiver"},
    };

    RegisterHandlers(functions);
}

IReceiverService::~IReceiverService() = default;

Result IReceiverService::OpenReceiver(Out<SharedPointer<IReceiver>> out_receiver) {
    LOG_DEBUG(Service_PSC, "called");
    *out_receiver = std::make_shared<IReceiver>(system);
    R_SUCCEED();
}

}
