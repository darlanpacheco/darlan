
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::Ulobjmgr {
void RegisterLib(HleModuleDefinition& module);
}