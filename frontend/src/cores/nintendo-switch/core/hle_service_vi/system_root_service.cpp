

#include "core/hle_service/cmif_serialization.h"
#include "core/hle_service_vi/application_display_service.h"
#include "core/hle_service_vi/container.h"
#include "core/hle_service_vi/service_creator.h"
#include "core/hle_service_vi/system_root_service.h"
#include "core/hle_service_vi/vi.h"
#include "core/hle_service_vi/vi_types.h"

namespace Service::VI {

ISystemRootService::ISystemRootService(Core::System& system_, std::shared_ptr<Container> container)
    : ServiceFramework{system_, "vi:s"}, m_container{std::move(container)} {
    static const FunctionInfo functions[] = {
        {1, C<&ISystemRootService::GetDisplayService>, "GetDisplayService"},
        {3, nullptr, "GetDisplayServiceWithProxyNameExchange"},
    };
    RegisterHandlers(functions);
}

ISystemRootService::~ISystemRootService() = default;

Result ISystemRootService::GetDisplayService(
    Out<SharedPointer<IApplicationDisplayService>> out_application_display_service, Policy policy) {
    LOG_DEBUG(Service_VI, "called");
    R_RETURN(GetApplicationDisplayService(out_application_display_service, system, m_container,
                                          Permission::System, policy));
}

}
