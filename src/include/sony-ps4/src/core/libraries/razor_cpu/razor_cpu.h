
#pragma once

#include "common/types.h"

#include <atomic>
#include <memory>

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::RazorCpu {
void RegisterLib(HleModuleDefinition& module);
}