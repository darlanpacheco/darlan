

#include "core/hle_service_am/am.h"
#include "core/hle_service_am/button_poller.h"
#include "core/hle_service_am/event_observer.h"
#include "core/hle_service_am_service/all_system_applet_proxies_service.h"
#include "core/hle_service_am_service/application_proxy_service.h"
#include "core/hle_service_am/window_system.h"
#include "core/hle_service/server_manager.h"

namespace Service::AM {

void LoopProcess(Core::System& system) {
    WindowSystem window_system(system);
    ButtonPoller button_poller(system, window_system);
    EventObserver event_observer(system, window_system);

    auto server_manager = std::make_unique<ServerManager>(system);

    server_manager->RegisterNamedService(
        "appletAE", std::make_shared<IAllSystemAppletProxiesService>(system, window_system));
    server_manager->RegisterNamedService(
        "appletOE", std::make_shared<IApplicationProxyService>(system, window_system));
    ServerManager::RunServer(std::move(server_manager));
}

}
