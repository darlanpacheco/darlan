
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::CompanionUtil {

constexpr u32 ORBIS_COMPANION_UTIL_OK = 0;

struct sceCompanionUtilEvent {
    std::uint8_t blob[0x104]{};
};

struct sceCompanionUtilContext {
    std::uint8_t blob[0x27B]{};
};

u32 PS4_SYSV_ABI getEvent(sceCompanionUtilContext* ctx, sceCompanionUtilEvent* outEvent,
                          s32 param_3);
s32 PS4_SYSV_ABI sceCompanionUtilGetEvent(sceCompanionUtilEvent* outEvent);
s32 PS4_SYSV_ABI sceCompanionUtilGetRemoteOskEvent();
s32 PS4_SYSV_ABI sceCompanionUtilInitialize();
s32 PS4_SYSV_ABI sceCompanionUtilOptParamInitialize();
s32 PS4_SYSV_ABI sceCompanionUtilTerminate();

void RegisterLib(HleModuleDefinition& module);
}