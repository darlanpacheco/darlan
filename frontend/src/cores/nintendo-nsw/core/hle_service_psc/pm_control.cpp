

#include "core/hle_service_psc/pm_control.h"

namespace Service::PSC {

IPmControl::IPmControl(Core::System& system_) : ServiceFramework{system_, "psc:c"} {
    static const FunctionInfo functions[] = {
        {0, nullptr, "Initialize"},
        {1, nullptr, "DispatchRequest"},
        {2, nullptr, "GetResult"},
        {3, nullptr, "GetState"},
        {4, nullptr, "Cancel"},
        {5, nullptr, "PrintModuleInformation"},
        {6, nullptr, "GetModuleInformation"},
        {10, nullptr, "AcquireStateLock"},
        {11, nullptr, "HasStateLock"},
    };

    RegisterHandlers(functions);
}

IPmControl::~IPmControl() = default;

}
