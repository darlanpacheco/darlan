
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::LibcInternal {
void RegisterlibSceLibcInternalMemory(HleModuleDefinition& module);
}