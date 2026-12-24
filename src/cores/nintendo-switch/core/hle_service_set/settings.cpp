

#include "core/hle_service/server_manager.h"
#include "core/hle_service_set/factory_settings_server.h"
#include "core/hle_service_set/firmware_debug_settings_server.h"
#include "core/hle_service_set/settings.h"
#include "core/hle_service_set/settings_server.h"
#include "core/hle_service_set/system_settings_server.h"

namespace Service::Set {

void LoopProcess(Core::System& system) {
    auto server_manager = std::make_unique<ServerManager>(system);

    server_manager->RegisterNamedService("set", std::make_shared<ISettingsServer>(system), 60);
    server_manager->RegisterNamedService("set:cal", std::make_shared<IFactorySettingsServer>(system), 60);
    server_manager->RegisterNamedService("set:fd", std::make_shared<IFirmwareDebugSettingsServer>(system), 60);
    server_manager->RegisterNamedService("set:sys", std::make_shared<ISystemSettingsServer>(system), 60);
    ServerManager::RunServer(std::move(server_manager));
}

}
