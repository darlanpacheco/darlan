
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::LibcInternal {
void RegisterlibSceLibcInternalCtype(HleModuleDefinition& module);
}
