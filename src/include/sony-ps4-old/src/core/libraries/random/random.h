
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::Random {

constexpr s32 SCE_RANDOM_MAX_SIZE = 64;

s32 PS4_SYSV_ABI sceRandomGetRandomNumber(u8* buf, std::size_t size);

void RegisterLib(HleModuleDefinition& module);

}
