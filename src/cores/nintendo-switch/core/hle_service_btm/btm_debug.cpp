

#include "core/hle_service_btm/btm_debug.h"

namespace Service::BTM {

IBtmDebug::IBtmDebug(Core::System& system_) : ServiceFramework{system_, "btm:dbg"} {
    static const FunctionInfo functions[] = {
        {0, nullptr, "AcquireDiscoveryEvent"},
        {1, nullptr, "StartDiscovery"},
        {2, nullptr, "CancelDiscovery"},
        {3, nullptr, "GetDeviceProperty"},
        {4, nullptr, "CreateBond"},
        {5, nullptr, "CancelBond"},
        {6, nullptr, "SetTsiMode"},
        {7, nullptr, "GeneralTest"},
        {8, nullptr, "HidConnect"},
        {9, nullptr, "GeneralGet"},
        {10, nullptr, "GetGattClientDisconnectionReason"},
        {11, nullptr, "GetBleConnectionParameter"},
        {12, nullptr, "GetBleConnectionParameterRequest"},
        {13, nullptr, "GetDiscoveredDevice"},
        {14, nullptr, "SleepAwakeLoopTest"},
        {15, nullptr, "SleepTest"},
        {16, nullptr, "MinimumAwakeTest"},
        {17, nullptr, "ForceEnableBtm"},
    };

    RegisterHandlers(functions);
}

IBtmDebug::~IBtmDebug() = default;

}
