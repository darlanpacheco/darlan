

#include "core/hle_service_ns/account_proxy_interface.h"

namespace Service::NS {

IAccountProxyInterface::IAccountProxyInterface(Core::System& system_)
    : ServiceFramework{system_, "IAccountProxyInterface"} {
    static const FunctionInfo functions[] = {
        {0, nullptr, "CreateUserAccount"},
    };

    RegisterHandlers(functions);
}

IAccountProxyInterface::~IAccountProxyInterface() = default;

}
