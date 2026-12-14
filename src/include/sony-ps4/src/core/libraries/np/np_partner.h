
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::Np::NpPartner {

void RegisterLib(HleModuleDefinition& module);
}