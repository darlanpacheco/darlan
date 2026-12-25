

#include "core/hle_kernel/k_process.h"
#include "core/hle_kernel/kernel.h"
#include "core/hle_service_hid/hid.h"
#include "core/hle_service_hid/hid_debug_server.h"
#include "core/hle_service_hid/hid_server.h"
#include "core/hle_service_hid/hid_system_server.h"
#include "core/hle_service_hid/hidbus.h"
#include "core/hle_service_hid/irs.h"
#include "core/hle_service_hid/xcd.h"
#include "core/hle_service/server_manager.h"
#include "core/hle_service_hid/resource_manager.h"
#include "core/hle_service_hid_resources/hid_firmware_settings.h"

namespace Service::HID {

class IHidTemporaryServer final : public ServiceFramework<IHidTemporaryServer> {
public:
    explicit IHidTemporaryServer(Core::System& system_)
    : ServiceFramework{system_, "hid:tmp"} {
        static const FunctionInfo functions[] = {
            {0, nullptr, "GetConsoleSixAxisSensorCalibrationValues"},
        };
        RegisterHandlers(functions);
    }
    ~IHidTemporaryServer() override = default;
};

class AHID_CD final : public ServiceFramework<AHID_CD> {
public:
    explicit AHID_CD(Core::System& system_)
    : ServiceFramework{system_, "ahid:cd"} {
        static const FunctionInfo functions[] = {
            {0, nullptr, "AcquireDevice"},
            {1, nullptr, "ReleaseDevice"},
            {2, nullptr, "GetCtrlSession"},
            {3, nullptr, "GetReadSession"},
            {4, nullptr, "GetWriteSession"},
        };
        RegisterHandlers(functions);
    }
    ~AHID_CD() override = default;
};

class AHID_HDR final : public ServiceFramework<AHID_HDR> {
public:
    explicit AHID_HDR(Core::System& system_)
    : ServiceFramework{system_, "ahid:hdr"} {
        static const FunctionInfo functions[] = {
            {0, nullptr, "GetDeviceEntries"},
            {1, nullptr, "GetDeviceList"},
            {2, nullptr, "GetDeviceParameters"},
            {3, nullptr, "AttachDevice"},
            {4, nullptr, "DetachDevice"},
            {5, nullptr, "SetDeviceFilter"},
        };
        RegisterHandlers(functions);
    }
    ~AHID_HDR() override = default;
};

void LoopProcess(Core::System& system) {
    auto server_manager = std::make_unique<ServerManager>(system);
    auto firmware_settings = std::make_shared<HidFirmwareSettings>(system);
    auto resource_manager = std::make_shared<ResourceManager>(system, firmware_settings);

    resource_manager->Initialize();

    server_manager->RegisterNamedService("hid", std::make_shared<IHidServer>(system, resource_manager, firmware_settings));
    server_manager->RegisterNamedService("hid:dbg", std::make_shared<IHidDebugServer>(system, resource_manager, firmware_settings));
    server_manager->RegisterNamedService("hid:sys", std::make_shared<IHidSystemServer>(system, resource_manager, firmware_settings));
    server_manager->RegisterNamedService("hid:tmp", std::make_shared<IHidTemporaryServer>(system));

    server_manager->RegisterNamedService("hidbus", std::make_shared<Hidbus>(system));

    server_manager->RegisterNamedService("irs", std::make_shared<IRS::IRS>(system));
    server_manager->RegisterNamedService("irs:sys", std::make_shared<IRS::IRS_SYS>(system));

    server_manager->RegisterNamedService("ahid:cd", std::make_shared<AHID_CD>(system));
    server_manager->RegisterNamedService("ahid:hdr", std::make_shared<AHID_HDR>(system));

    server_manager->RegisterNamedService("xcd:sys", std::make_shared<XCD_SYS>(system));

    system.RunServer(std::move(server_manager));
}

}
