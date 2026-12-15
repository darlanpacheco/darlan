
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::Np::NpEntitlementAccess {

void RegisterLib(HleModuleDefinition& module);

}
