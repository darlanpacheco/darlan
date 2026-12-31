

#include "core/hle_service/cmif_serialization.h"
#include "core/hle_service_psc/pm_module.h"
#include "core/hle_service_psc/pm_service.h"

namespace Service::PSC {

IPmService::IPmService(Core::System& system_) : ServiceFramework{system_, "psc:m"} {
    static const FunctionInfo functions[] = {
        {0, D<&IPmService::GetPmModule>, "GetPmModule"},
    };

    RegisterHandlers(functions);
}

IPmService::~IPmService() = default;

Result IPmService::GetPmModule(Out<SharedPointer<IPmModule>> out_module) {
    LOG_DEBUG(Service_PSC, "called");
    *out_module = std::make_shared<IPmModule>(system);
    R_SUCCEED();
}

}
