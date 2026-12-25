
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::LibcInternal {
void RegisterlibSceLibcInternalMath(HleModuleDefinition& module);
}