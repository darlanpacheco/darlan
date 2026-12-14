
#pragma once

#include <filesystem>

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::UsbStorage {
std::filesystem::path GetUsbMountPath(u32 device_id = 0);
void RegisterLib(HleModuleDefinition& module);
}
